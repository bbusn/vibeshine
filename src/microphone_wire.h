// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <array>
#include <cstdint>
#include <cstring>
#include <algorithm>

namespace microphone {
  constexpr size_t header_size = 40;
  constexpr size_t frame_samples = 480;
  constexpr size_t packet_size = header_size + frame_samples * 2;
  // One compressed 10 ms frame. Opus needs about 40 bytes for speech at 32 kbit/s;
  // the bound only has to keep a datagram from claiming more than a frame could be.
  constexpr size_t max_voice_payload = 400;
  // opus carries the same 10 ms of voice as pcm, compressed: about a tenth of the
  // bytes on the uplink. A host that knows it says so in serverinfo.
  enum class kind : uint8_t { hello = 1, pcm = 2, mute = 3, ack = 4, opus = 5 };
  enum class state : uint32_t { recovering = 0, ready = 1, streaming = 2, unavailable = 3, busy = 4 };
  inline uint32_t read32(const uint8_t *p) {
    return uint32_t(p[0]) << 24 | uint32_t(p[1]) << 16 | uint32_t(p[2]) << 8 | p[3];
  }
  inline void write32(uint8_t *p, uint32_t v) {
    p[0] = uint8_t(v >> 24); p[1] = uint8_t(v >> 16); p[2] = uint8_t(v >> 8); p[3] = uint8_t(v);
  }
  inline bool newer(uint32_t a, uint32_t b) {
    return a != b && uint32_t(a - b) < 0x80000000u;
  }
  struct frame {
    kind type;
    uint32_t generation, sequence;
    const uint8_t *token;
    const uint8_t *pcm;
    size_t size = 0;  // bytes of voice after the header
  };
  inline bool carries_voice(kind type) {
    return type == kind::pcm || type == kind::opus;
  }
  inline bool parse(const uint8_t *p, size_t size, frame &out) {
    if (size < header_size || std::memcmp(p, "AMIC", 4) || p[4] != 1 ||
        p[6] != 0 || p[7] != header_size || read32(p + 36) != 0) {
      return false;
    }
    const auto type = static_cast<kind>(p[5]);
    if (type == kind::pcm) {
      if (size != packet_size) { return false; }
    } else if (type == kind::opus) {
      if (size <= header_size || size > header_size + max_voice_payload) { return false; }
    } else if ((type != kind::hello && type != kind::mute) || size != header_size) {
      return false;
    }
    out = {type, read32(p + 24), read32(p + 28), p + 8, p + header_size, size - header_size};
    return out.generation != 0;
  }
  inline std::array<uint8_t, header_size> response(const frame &request, state status) {
    std::array<uint8_t, header_size> result{};
    std::memcpy(result.data(), "AMIC", 4);
    result[4] = 1; result[5] = uint8_t(kind::ack); result[7] = header_size;
    std::memcpy(result.data() + 8, request.token, 16);
    write32(result.data() + 24, request.generation);
    write32(result.data() + 28, request.sequence);
    write32(result.data() + 32, uint32_t(status));
    return result;
  }

  // Turns compressed frames back into samples for the timeline. Frames are handed
  // over in sequence order, which is what a predictive codec needs.
  struct voice_decoder {
    virtual ~voice_decoder() = default;
    // One received frame.
    virtual bool decode(const uint8_t *data, size_t size, int16_t *pcm) = 0;
    // A frame that never arrived. `next` is the frame after it when that one is
    // already here: it may carry a coarse copy of the missing one. Otherwise the
    // decoder continues the voice it last heard.
    virtual bool conceal(const uint8_t *next, size_t next_size, int16_t *pcm) = 0;
    virtual void reset() = 0;
  };

  // Packet reordering and asynchronous sample-rate correction. No OS or network calls.
  // Single owner; the session mutex protects push/render/reset.
  class timeline {
    // Keep enough voice to absorb a ~70 ms scheduling/network stall. Longer
    // interruptions still expire quickly instead of replaying old speech.
    static constexpr uint64_t target_samples = 3840; // 80 ms at 48 kHz
    struct slot {
      uint32_t sequence = 0;
      bool used = false;
      bool compressed = false;
      uint16_t size = 0;
      std::array<uint8_t, frame_samples * 2> bytes{};
    };
    voice_decoder *decoder = nullptr;
    void unpack(const slot &from, std::array<int16_t, frame_samples> &pcm) {
      if (from.compressed) {
        if (!decoder || !decoder->decode(from.bytes.data(), from.size, pcm.data())) { pcm.fill(0); }
        return;
      }
      for (size_t i = 0; i < frame_samples; ++i) {
        pcm[i] = int16_t(uint16_t(from.bytes[2*i]) | uint16_t(from.bytes[2*i+1]) << 8);
      }
    }
    // Uncompressed voice has nothing to rebuild a missing frame from: silence, as before.
    void conceal(uint32_t missing, std::array<int16_t, frame_samples> &pcm) {
      pcm.fill(0);
      if (!decoder || !compressed_stream) { return; }
      const auto &next = slots[(missing + 1) % slots.size()];
      const bool has_next = next.used && next.sequence == missing + 1 && next.compressed;
      if (!decoder->conceal(has_next ? next.bytes.data() : nullptr, has_next ? next.size : 0, pcm.data())) { pcm.fill(0); }
    }
    bool compressed_stream = false;
    std::array<slot, 32> slots{};
    std::array<int16_t, 8192> samples{};
    uint64_t head = 0, tail = 0, last_packet = 0, gap_since = 0;
    uint32_t expected = 0, highest = 0;
    bool started = false, playing = false;
    double fraction = 0;
    void append(const int16_t *pcm) {
      if (head - tail + frame_samples >= samples.size()) {
        tail = head - target_samples;
        fraction = 0;
      }
      for (size_t i = 0; i < frame_samples; ++i) {
        samples[head++ % samples.size()] = pcm[i];
      }
    }
  public:
    // The decoder must outlive the timeline's use of it; nullptr plays compressed frames as silence.
    void use(voice_decoder *codec) { decoder = codec; }
    void reset() {
      for (auto &slot : slots) { slot.used = false; }
      head = tail = last_packet = gap_since = 0;
      expected = highest = 0;
      started = playing = false;
      fraction = 0;
      compressed_stream = false;
      if (decoder) { decoder->reset(); }
    }
    bool push(const frame &packet, uint64_t now) {
      if (!carries_voice(packet.type)) { return false; }
      if (packet.type == kind::pcm ? packet.size != frame_samples * 2 : (packet.size == 0 || packet.size > max_voice_payload)) { return false; }
      if (!started || (last_packet && now - last_packet > 150)) {
        reset(); started = true; expected = highest = packet.sequence;
      }
      if (packet.sequence != expected && !newer(packet.sequence, expected)) { return false; }
      if (uint32_t(packet.sequence - expected) >= slots.size()) {
        reset(); started = true; expected = highest = packet.sequence;
      }
      auto &slot = slots[packet.sequence % slots.size()];
      if (slot.used && slot.sequence == packet.sequence) { return false; }
      slot.sequence = packet.sequence; slot.used = true;
      slot.compressed = packet.type == kind::opus;
      slot.size = uint16_t(packet.size);
      std::memcpy(slot.bytes.data(), packet.pcm, packet.size);
      compressed_stream = slot.compressed;
      if (newer(packet.sequence, highest)) { highest = packet.sequence; }
      last_packet = now;
      return true;
    }
    bool render(std::array<int16_t, frame_samples> &output, uint64_t now) {
      output.fill(0);
      if (!started || now - last_packet > 150) { reset(); return false; }
      for (size_t n = 0; n < slots.size(); ++n) {
        auto &slot = slots[expected % slots.size()];
        if (slot.used && slot.sequence == expected) {
          std::array<int16_t, frame_samples> voice{};
          unpack(slot, voice);
          append(voice.data()); slot.used = false; ++expected; gap_since = 0;
        } else if (newer(highest, expected)) {
          if (!gap_since) { gap_since = now; }
          if (now - gap_since < 20) { break; }
          std::array<int16_t, frame_samples> filler{};
          conceal(expected, filler);
          append(filler.data()); ++expected; gap_since = 0;
        } else { break; }
      }
      if (!playing) {
        if (head - tail < target_samples) { return false; }
        playing = true;
      }
      // Limit rate correction to +/- 2000 ppm, without dropping whole voice frames.
      const double error = double(head - tail) - double(target_samples);
      const double step = 1.0 + std::max(-0.002, std::min(0.002, error * 0.000004));
      for (size_t i = 0; i < output.size(); ++i) {
        if (head - tail < 2) { playing = false; break; }
        const double a = samples[tail % samples.size()];
        const double b = samples[(tail + 1) % samples.size()];
        output[i] = int16_t(a + (b - a) * fraction);
        fraction += step;
        const auto consumed = uint64_t(fraction);
        tail += consumed; fraction -= double(consumed);
      }
      return true;
    }
    size_t buffered() const { return size_t(head - tail); }
  };
}
