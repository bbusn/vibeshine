// SPDX-License-Identifier: GPL-3.0-or-later
#include "microphone.h"
#include "microphone_wire.h"
#include "microphone_opus.h"
#ifdef _WIN32
#include "microphone_audiorelay.h"
#include "microphone_default.h"
#endif
#include "microphone_timer.h"
#include <atomic>
#include <chrono>
#include <map>
#include <mutex>
#include <thread>
#ifdef _WIN32
#include <bcrypt.h>
#endif

namespace microphone {
  using clock = std::chrono::steady_clock;
  static uint64_t now_ms() {
    return uint64_t(std::chrono::duration_cast<std::chrono::milliseconds>(clock::now().time_since_epoch()).count());
  }
  static std::mutex registry_mutex;
  static std::map<std::string, std::weak_ptr<session>> registry;

  class session {
    std::mutex mutex;
    std::atomic<bool> stopping{false};
    std::thread worker;
    opus_voice_decoder codec;
    timeline audio;
    uint32_t generation = 0;
    bool enabled = false, dirty = false;
    uint64_t last_contact = 0;
    state status = state::recovering;
    std::string key;
#ifdef _WIN32
    audio_relay_sink sink;
#endif
    void run() {
      pacer timing;
#ifdef _WIN32
      const auto com=CoInitializeEx(nullptr,COINIT_MULTITHREADED);
#endif
      auto deadline = clock::now();
      uint64_t retry_at = 0;
      while (!stopping.load()) {
        deadline += std::chrono::milliseconds(10);
        bool active=false, reset=false;
        uint32_t epoch=0;
        {
          std::lock_guard<std::mutex> lock(mutex);
          const auto now = now_ms();
          if (enabled && now - last_contact > 1500) {
            enabled = false; dirty = true; audio.reset();
          }
          active=enabled; epoch=generation; reset=dirty; dirty=false;
        }
#ifdef _WIN32
        // Driver discovery/COM calls can block. Keep them off the UDP receiver's
        // lock so a recovering audio device cannot stall video/control packets.
        if(reset || !active) { sink.close(); retry_at=0; }
        state next=state::recovering;
        if(active) {
          if(!sink.is_open() && now_ms()>=retry_at) {
            if(FAILED(com) || !sink.open()) retry_at=now_ms()+1000;
            // Applications that name no microphone must get this one.
            else capture_preference::request();
          }
          if(!sink.is_open()) next=sink.busy()?state::busy:state::unavailable;
          else {
            next=state::ready;
            const int count=sink.needed_frames();
            if(count<0) { next=state::unavailable; retry_at=now_ms()+250; }
            for(int i=0;i<count;++i) {
              std::array<int16_t,frame_samples> pcm{};
              bool voice=false, current=false;
              {
                std::lock_guard<std::mutex> lock(mutex);
                current=enabled && generation==epoch && !dirty && !stopping.load();
                if(current) voice=audio.render(pcm,now_ms());
              }
              if(!current) { sink.close(); break; }
              if(!sink.write(pcm)) { next=state::unavailable; retry_at=now_ms()+250; break; }
              if(voice) next=state::streaming;
            }
          }
        }
        {
          std::lock_guard<std::mutex> lock(mutex);
          if(generation==epoch && enabled==active && !dirty) status=next;
        }
#else
        { std::lock_guard<std::mutex> lock(mutex); status=state::unavailable; }
#endif
        timing.wait_until(deadline);
        if (clock::now() - deadline > std::chrono::milliseconds(30)) { deadline = clock::now(); }
      }
#ifdef _WIN32
      sink.close();
      if(SUCCEEDED(com)) CoUninitialize();
#endif
    }
  public:
    const std::string address;
    session(std::string token, std::string peer): key(std::move(token)), address(std::move(peer)) {
      audio.use(&codec);
      worker = std::thread(&session::run, this);
    }
    ~session() {
      halt(); worker.join();
      std::lock_guard<std::mutex> lock(registry_mutex);
      const auto it = registry.find(key);
      if (it != registry.end() && it->second.expired()) { registry.erase(it); }
    }
    void halt() { stopping.store(true); }
    bool ingest(const frame &packet, std::array<uint8_t, header_size> &reply) {
      std::lock_guard<std::mutex> lock(mutex);
      if (stopping.load()) { return false; }
      if (generation && packet.generation != generation && !newer(packet.generation, generation)) { return false; }
      if (packet.generation != generation) {
        generation = packet.generation; audio.reset(); dirty = true;
        enabled = packet.type != kind::mute; status = state::recovering;
      }
      if (packet.type == kind::mute) {
        enabled = false; dirty = true; audio.reset(); status = state::recovering;
      }
      if (!enabled && packet.type != kind::mute) { return false; }
      last_contact = now_ms();
      if (enabled && carries_voice(packet.type)) { audio.push(packet, last_contact); }
      reply = response(packet, status);
      return true;
    }
  };

  std::string token() {
#ifdef _WIN32
    std::array<uint8_t,16> bytes{};
    if (BCryptGenRandom(nullptr, bytes.data(), ULONG(bytes.size()), BCRYPT_USE_SYSTEM_PREFERRED_RNG) != 0) { return {}; }
    const char hex[] = "0123456789abcdef";
    std::string result;
    for (auto byte : bytes) { result += hex[byte >> 4]; result += hex[byte & 15]; }
    return result;
#else
    return {};
#endif
  }
  std::shared_ptr<session> attach(const std::string &token, const std::string &address) {
    if (token.size() != 32) { return {}; }
    for (char c : token) {
      if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) { return {}; }
    }
    // Binary keys match the token bytes in UDP, rather than its XML hex representation.
    std::string key;
    for (size_t i = 0; i < token.size(); i += 2) {
      const auto digit = [](char c) { return c <= '9' ? c - '0' : c - 'a' + 10; };
      key += char((digit(token[i]) << 4) | digit(token[i+1]));
    }
    auto result = std::make_shared<session>(key, address);
    std::lock_guard<std::mutex> lock(registry_mutex);
    registry[key] = result;
    return result;
  }
  void stop(const std::shared_ptr<session> &session) {
    if (session) { session->halt(); }
  }
  bool receive(const uint8_t *data, size_t size, const std::string &address,
               const std::function<void(const uint8_t *, size_t)> &reply) {
    if (size < 4 || std::memcmp(data, "AMIC", 4)) { return false; }
    frame packet{};
    if (!parse(data, size, packet)) { return true; }
    std::shared_ptr<session> owner;
    {
      std::lock_guard<std::mutex> lock(registry_mutex);
      const auto found = registry.find(std::string(reinterpret_cast<const char *>(packet.token),16));
      if (found == registry.end()) { return true; }
      owner = found->second.lock();
    }
    if (!owner || owner->address != address) { return true; }
    std::array<uint8_t, header_size> ack{};
    if (owner->ingest(packet, ack)) { reply(ack.data(), ack.size()); }
    return true;
  }
}
