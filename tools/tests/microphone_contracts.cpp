// SPDX-License-Identifier: GPL-3.0-or-later
#include "../../src/microphone.h"
#include "../../src/microphone_wire.h"
#include "../../src/microphone_opus.h"

#include <cmath>


#include <iostream>
#include <random>
#include <stdexcept>
#include <vector>
#include <thread>
#include <chrono>

static int assertions = 0;
static void require(bool condition, const char *message) {
  ++assertions;
  if (!condition) { throw std::runtime_error(message); }
}
static std::array<uint8_t, microphone::packet_size> packet(uint32_t sequence) {
  std::array<uint8_t, microphone::packet_size> p{};
  std::memcpy(p.data(), "AMIC", 4); p[4] = 1; p[5] = 2; p[7] = 40;
  microphone::write32(p.data()+24,1); microphone::write32(p.data()+28,sequence);
  for (size_t i = 0; i < microphone::frame_samples; ++i) {
    const int16_t sample = int16_t((i % 80) * 100 - 4000);
    p[40+2*i] = uint8_t(sample); p[41+2*i] = uint8_t(uint16_t(sample) >> 8);
  }
  return p;
}
static void wire_contract() {
  auto p = packet(0);
  microphone::frame frame{};
  require(microphone::parse(p.data(),p.size(),frame),"valid packet");
  for (size_t size = 0; size < p.size(); ++size) {
    require(!microphone::parse(p.data(),size,frame),"truncated PCM rejected");
  }
  p[4] = 99; require(!microphone::parse(p.data(),p.size(),frame),"version gate"); p[4] = 1;
  p[7] = 39; require(!microphone::parse(p.data(),p.size(),frame),"header gate"); p[7] = 40;
  p[36] = 1; require(!microphone::parse(p.data(),p.size(),frame),"reserved bits gate"); p[36] = 0;
  p[24] = p[25] = p[26] = p[27] = 0;
  require(!microphone::parse(p.data(),p.size(),frame),"generation zero rejected");
  require(microphone::newer(1,UINT32_MAX),"sequence wrap");
  require(!microphone::newer(UINT32_MAX,1),"old generation rejected");
  std::mt19937 random(41);
  std::array<uint8_t,2048> fuzz{};
  for (int n = 0; n < 100000; ++n) {
    for (auto &byte : fuzz) { byte = uint8_t(random()); }
    size_t size = random() % fuzz.size();
    microphone::parse(fuzz.data(),size,frame);
  }
}
static void timeline_contract() {
  microphone::timeline audio;
  auto p = packet(0);
  microphone::frame frame{}; microphone::parse(p.data(),p.size(),frame);
  std::array<int16_t,480> output{};
  require(!audio.render(output,100),"idle timeline");
  require(audio.push(frame,100),"first packet");
  require(!audio.push(frame,101),"duplicate rejected");
  require(!audio.render(output,101),"prebuffer");
  for (uint32_t n = 1; n < 8; ++n) {
    p = packet(n); microphone::parse(p.data(),p.size(),frame); audio.push(frame,100+n*10);
  }
  require(audio.render(output,171),"prebuffer ready");
  require(output[0] != 0,"audio rendered");
  audio.render(output,1000);
  require(output[0] == 0 && audio.buffered() == 0,"network gap flushes voice");
  for (int ppm : {-1500,-500,0,500,1500}) {
    audio.reset();
    double next = 10;
    uint32_t sequence = UINT32_MAX - 300;
    size_t max_buffered = 0, rendered = 0;
    for (uint64_t now = 10; now < 600000; now += 10) {
      while (next <= double(now)) {
        p = packet(sequence++); microphone::parse(p.data(),p.size(),frame);
        audio.push(frame,now);
        next += 10.0 / (1.0 + double(ppm)/1000000.0);
      }
      if (audio.render(output,now)) { ++rendered; }
      max_buffered = std::max(max_buffered,audio.buffered());
    }
    require(max_buffered < 5040,"clock drift stays below 105 ms");
    require(rendered > 59990,"clock drift retains continuous playback");
    std::cout << "drift " << ppm << " ppm: max " << max_buffered << " samples, rendered " << rendered << "\n";
  }
  // Loss-free packets can arrive in bursts after a short scheduling stall.
  // Every post-startup sample must survive; packet counts alone miss underruns.
  audio.reset();
  uint32_t delivered = 0;
  for (uint64_t now = 10; now < 60000; now += 10) {
    while (uint64_t(delivered + 1) * 10 <= now) {
      const auto due = uint64_t(delivered + 1) * 10;
      if (due % 1000 >= 200 && due % 1000 < 260 && now < due - due % 1000 + 260) { break; }
      p = packet(delivered++);
      for (size_t i = 0; i < microphone::frame_samples; ++i) { p[40+2*i] = 0xd0; p[41+2*i] = 0x07; }
      microphone::parse(p.data(),p.size(),frame); audio.push(frame,now);
    }
    audio.render(output,now);
    if (now >= 200) {
      for (auto sample : output) { require(sample == 2000,"70 ms arrival gap preserves every voice sample"); }
    }
  }
  audio.reset();
  std::mt19937 random(13);
  for (uint32_t n = 0; n < 100000; ++n) {
    // Deterministic losses, duplicate packets, reordering and two-second outages.
    const auto now = uint64_t(n)*10+1;
    if ((n % 5000) < 4800 && random()%20 != 0) {
      p = packet(n); microphone::parse(p.data(),p.size(),frame);
      audio.push(frame,now);
      if (n%17 == 0) { audio.push(frame,now); }
      if (n > 0 && n%7 == 0) {
        p = packet(n-1); microphone::parse(p.data(),p.size(),frame); audio.push(frame,now);
      }
    }
    audio.render(output,now);
    require(audio.buffered() < 8192,"loss test remains bounded");
  }
}
static void session_contract() {
  const auto token = microphone::token();
  require(token.size() == 32,"session token");
  require(token != microphone::token(),"tokens unique");
  require(!microphone::attach("bad","127.0.0.1"),"bad token");
  require(!microphone::attach(std::string(32,'z'),"127.0.0.1"),"bad hex");
  auto owner = microphone::attach(token,"127.0.0.1");
  auto p = packet(0);
  for (size_t i = 0; i < 16; ++i) {
    p[8+i] = uint8_t(std::stoul(token.substr(2*i,2),nullptr,16));
  }
  p[5] = 1;
  int replies = 0;
  auto reply = [&](const uint8_t *ack, size_t size) {
    require(size == 40 && ack[5] == 4,"host acknowledgement");
    ++replies;
  };
  require(microphone::receive(p.data(),40,"127.0.0.2",reply),"foreign peer handled");
  require(replies == 0,"foreign peer cannot inject");
  microphone::receive(p.data(),40,"127.0.0.1",reply);
  require(replies == 1,"valid hello");
  p[5] = 3; microphone::write32(p.data()+24,2);
  microphone::receive(p.data(),40,"127.0.0.1",reply);
  require(replies == 2,"mute acknowledgement");
  p[5] = 1; microphone::write32(p.data()+24,1);
  microphone::receive(p.data(),40,"127.0.0.1",reply);
  require(replies == 2,"late hello cannot unmute");
  microphone::write32(p.data()+24,3);
  microphone::receive(p.data(),40,"127.0.0.1",reply);
  require(replies == 3,"new activation accepted");
  microphone::stop(owner);
  microphone::receive(p.data(),40,"127.0.0.1",reply);
  require(replies == 3,"stopped session cannot receive");
  owner.reset();
}
// A compressed frame: the same header as PCM, then `size` bytes of voice.
static std::vector<uint8_t> voice_packet(uint32_t sequence, const uint8_t *payload, size_t size) {
  std::vector<uint8_t> p(microphone::header_size + size);
  std::memcpy(p.data(), "AMIC", 4); p[4] = 1; p[5] = 5; p[7] = 40;
  microphone::write32(p.data()+24,1); microphone::write32(p.data()+28,sequence);
  if (size) { std::memcpy(p.data()+40, payload, size); }
  return p;
}
// Stands in for the codec: remembers what the timeline asked of it.
struct recording_decoder: microphone::voice_decoder {
  std::vector<int> decoded, concealed_with_next, concealed_blind;
  int resets = 0;
  bool decode(const uint8_t *data, size_t, int16_t *pcm) override {
    decoded.push_back(data[0]);
    for (size_t i = 0; i < microphone::frame_samples; ++i) { pcm[i] = int16_t(1000 + data[0]); }
    return true;
  }
  bool conceal(const uint8_t *next, size_t, int16_t *pcm) override {
    if (next) { concealed_with_next.push_back(next[0]); } else { concealed_blind.push_back(1); }
    for (size_t i = 0; i < microphone::frame_samples; ++i) { pcm[i] = 500; }
    return true;
  }
  void reset() override { ++resets; }
};
static void compressed_wire_contract() {
  const std::array<uint8_t, microphone::max_voice_payload + 1> payload{};
  microphone::frame frame{};
  auto p = voice_packet(3, payload.data(), 1);
  require(microphone::parse(p.data(),p.size(),frame),"smallest compressed frame");
  require(frame.type == microphone::kind::opus && frame.size == 1 && frame.sequence == 3,"compressed frame fields");
  p = voice_packet(3, payload.data(), microphone::max_voice_payload);
  require(microphone::parse(p.data(),p.size(),frame) && frame.size == microphone::max_voice_payload,"largest compressed frame");
  p = voice_packet(3, payload.data(), 0);
  require(!microphone::parse(p.data(),p.size(),frame),"compressed frame without voice rejected");
  p = voice_packet(3, payload.data(), microphone::max_voice_payload + 1);
  require(!microphone::parse(p.data(),p.size(),frame),"oversized compressed frame rejected");
  // A hello or a mute never carries voice, whatever follows the header.
  p = voice_packet(3, payload.data(), 8); p[5] = 1;
  require(!microphone::parse(p.data(),p.size(),frame),"hello with a payload rejected");
}
static void compressed_timeline_contract() {
  recording_decoder codec;
  microphone::timeline audio;
  audio.use(&codec);
  microphone::frame frame{};
  std::array<int16_t,480> output{};
  // Frames 0..11 except 4 (lost, the next one is there) and 9, 10 (lost together).
  for (uint32_t n = 0; n < 12; ++n) {
    if (n == 4 || n == 9 || n == 10) { continue; }
    const uint8_t marker = uint8_t(n);
    auto p = voice_packet(n, &marker, 1);
    require(microphone::parse(p.data(),p.size(),frame) && audio.push(frame,100+n*10),"compressed frame accepted");
  }
  for (uint64_t now = 220; now < 400; now += 10) { audio.render(output,now); }
  require(codec.decoded == std::vector<int>({0,1,2,3,5,6,7,8,11}),"frames decoded once each, in order");
  require(codec.concealed_with_next == std::vector<int>({5,11}),"a lost frame is rebuilt from the frame after it");
  require(codec.concealed_blind.size() == 1,"a lost frame with nothing after it is extended");
  // Out-of-order arrival must still reach the decoder in sequence.
  codec.decoded.clear(); audio.reset();
  uint64_t arrival = 1000;
  for (uint32_t n : {20u,22u,21u,23u,25u,24u,26u,27u,28u,29u}) {
    const uint8_t marker = uint8_t(n);
    auto p = voice_packet(n, &marker, 1);
    microphone::parse(p.data(),p.size(),frame); audio.push(frame,arrival);
    arrival += 10;
  }
  for (uint64_t now = 1100; now < 1200; now += 10) { audio.render(output,now); }
  require(codec.decoded == std::vector<int>({20,21,22,23,24,25,26,27,28,29}),"reordered frames decoded in sequence");
  require(codec.resets >= 1,"a new activation resets the decoder");
  // Without a decoder, compressed frames are silence rather than noise.
  microphone::timeline deaf;
  for (uint32_t n = 0; n < 10; ++n) {
    const uint8_t marker = 7;
    auto p = voice_packet(n, &marker, 1);
    microphone::parse(p.data(),p.size(),frame); deaf.push(frame,100+n*10);
  }
  bool silent = true;
  for (uint64_t now = 200; now < 260; now += 10) {
    deaf.render(output,now);
    for (auto sample : output) { silent = silent && sample == 0; }
  }
  require(silent,"compressed voice without a decoder stays silent");
}
// The real codec, end to end: a tone encoded the way the client does it, sent
// through the timeline with one frame in twenty missing.
static void opus_contract() {
  microphone::opus_voice_decoder codec;
  require(codec.available(),"Opus decoder available");
  int error = 0;
  OpusEncoder *encoder = opus_encoder_create(48000, 1, OPUS_APPLICATION_VOIP, &error);
  require(error == OPUS_OK && encoder,"Opus encoder for the test");
  opus_encoder_ctl(encoder, OPUS_SET_BITRATE(32000));
  opus_encoder_ctl(encoder, OPUS_SET_INBAND_FEC(1));
  opus_encoder_ctl(encoder, OPUS_SET_PACKET_LOSS_PERC(10));
  microphone::timeline audio;
  audio.use(&codec);
  microphone::frame frame{};
  std::array<int16_t,480> output{};
  double energy = 0, bytes = 0;
  size_t rendered = 0, quiet_frames = 0;
  const double pi = 3.14159265358979323846;
  for (uint32_t n = 0; n < 1000; ++n) {
    std::array<int16_t,480> tone{};
    for (size_t i = 0; i < tone.size(); ++i) {
      const double t = double(n * 480 + i) / 48000.0;
      tone[i] = int16_t(6000 * std::sin(2 * pi * 220 * t) + 3000 * std::sin(2 * pi * 660 * t));
    }
    std::array<uint8_t, microphone::max_voice_payload> payload{};
    const int size = opus_encode(encoder, tone.data(), int(tone.size()), payload.data(), opus_int32(payload.size()));
    require(size > 0 && size <= int(microphone::max_voice_payload),"encoded frame fits the wire");
    bytes += size;
    const uint64_t now = 100 + uint64_t(n) * 10;
    if (n % 20 != 7) {
      auto p = voice_packet(n, payload.data(), size_t(size));
      require(microphone::parse(p.data(),p.size(),frame) && audio.push(frame,now),"Opus frame accepted");
    }
    if (audio.render(output,now) && n > 100) {
      double frame_energy = 0;
      for (auto sample : output) { frame_energy += double(sample) * sample; }
      frame_energy /= output.size();
      energy += frame_energy; ++rendered;
      if (frame_energy < 1e5) { ++quiet_frames; }
    }
  }
  opus_encoder_destroy(encoder);
  const double rms = std::sqrt(energy / double(rendered));
  // The tone's RMS is about 4740; a codec at 32 kbit/s keeps it within a few percent.
  require(rendered > 880,"compressed voice plays continuously");
  require(rms > 3800 && rms < 5700,"compressed voice keeps its level");
  require(quiet_frames == 0,"lost compressed frames are concealed, not silenced");
  std::cout << "opus: " << bytes / 1000.0 << " bytes per frame on average (PCM: 960), level " << rms << "\n";
}
int main() {
  try {
    wire_contract(); timeline_contract(); session_contract();
    compressed_wire_contract(); compressed_timeline_contract(); opus_contract();
    std::cout << "PASS: " << assertions << " assertions; malformed packets, session ownership, mute, resume, outages, drift, independent readers and compressed voice.\n";
    return 0;
  } catch (const std::exception &error) {
    std::cerr << "FAIL: " << error.what() << "\n"; return 1;
  }
}
