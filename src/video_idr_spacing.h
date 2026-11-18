/**
 * @file src/video_idr_spacing.h
 * @brief Keeps key frames far enough apart to cross the link one at a time.
 *
 * A client that cannot use reference frame invalidation asks for a key frame
 * after every frame it loses, and asks again for each further loss while it
 * waits. On a narrow link a key frame takes longer to arrive than the next loss
 * takes to happen, so every request queues one more key frame behind the one
 * already on its way and none of them gets through.
 *
 * A request is never dropped. One that arrives before the previous key frame
 * can have been received and answered is held until it can, then honoured.
 */
#pragma once

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdint>

namespace stream::pacing {
  class idr_spacing_t {
  public:
    using clock = std::chrono::steady_clock;

    /// Two requests this close are one loss reported twice, whatever the link.
    static constexpr std::chrono::milliseconds shortest {50};
    /// A wrong estimate never delays recovery by more than this.
    static constexpr std::chrono::milliseconds longest {1000};
    /// Time the client needs to notice a key frame and stop asking.
    static constexpr std::chrono::milliseconds client_margin {30};

    /// Call before the session's threads start.
    void reset(bool enabled) {
      enabled_ = enabled;
      sent_ns_.store(0, std::memory_order_relaxed);
      transit_ms_.store(0, std::memory_order_relaxed);
      raised_ns_.store(0, std::memory_order_relaxed);
      held_rtt_ms_.store(0, std::memory_order_relaxed);
      held_.store(false, std::memory_order_relaxed);
    }

    /**
     * @brief Sender thread: a key frame has just left.
     * @param wire_bytes What it put on the wire, parity included.
     * @param stream_kbps The video bitrate, the best estimate of what the link carries.
     */
    void on_key_frame_sent(clock::time_point now, std::uint64_t wire_bytes, std::int64_t stream_kbps) {
      const auto kbps = std::max<std::int64_t>(stream_kbps, 1);
      const auto transit = std::min<std::uint64_t>(wire_bytes * 8 / std::uint64_t(kbps), std::uint64_t(longest.count()));
      transit_ms_.store(std::int64_t(transit), std::memory_order_relaxed);
      sent_ns_.store(ns(now), std::memory_order_relaxed);
    }

    /**
     * @brief Control thread: the client asked for a key frame.
     * @return true to encode one now, false when the request is held for take_due().
     */
    bool on_request(clock::time_point now, std::chrono::milliseconds rtt) {
      if (!enabled_) {
        return true;
      }
      const auto rtt_ms = std::clamp<std::int64_t>(rtt.count(), 0, longest.count());
      if (ns(now) >= earliest_ns(rtt_ms)) {
        raised_ns_.store(ns(now), std::memory_order_relaxed);
        held_.store(false, std::memory_order_relaxed);
        return true;
      }
      held_rtt_ms_.store(rtt_ms, std::memory_order_relaxed);
      held_.store(true, std::memory_order_relaxed);
      return false;
    }

    /// Either thread: true once, when a held request has become due.
    bool take_due(clock::time_point now) {
      if (!held_.load(std::memory_order_relaxed) || ns(now) < earliest_ns(held_rtt_ms_.load(std::memory_order_relaxed))) {
        return false;
      }
      bool held = true;
      if (!held_.compare_exchange_strong(held, false, std::memory_order_relaxed)) {
        return false;
      }
      raised_ns_.store(ns(now), std::memory_order_relaxed);
      return true;
    }

    /// How long after a key frame left a request may still predate its arrival.
    static constexpr std::chrono::milliseconds spacing(std::chrono::milliseconds transit, std::chrono::milliseconds rtt) {
      return std::clamp(transit + rtt + client_margin, shortest, longest);
    }

  private:
    static std::int64_t ns(clock::time_point t) {
      return std::chrono::duration_cast<std::chrono::nanoseconds>(t.time_since_epoch()).count();
    }

    static constexpr std::int64_t ns(std::chrono::milliseconds d) {
      return std::chrono::duration_cast<std::chrono::nanoseconds>(d).count();
    }

    /// The first moment a request can be about something the last key frame did not fix.
    std::int64_t earliest_ns(std::int64_t rtt_ms) const {
      // The encoder may not have delivered the key frame it was last asked for yet.
      std::int64_t earliest = 0;
      if (const auto raised = raised_ns_.load(std::memory_order_relaxed)) {
        earliest = raised + ns(shortest);
      }
      if (const auto sent = sent_ns_.load(std::memory_order_relaxed)) {
        const std::chrono::milliseconds transit {transit_ms_.load(std::memory_order_relaxed)};
        earliest = std::max(earliest, sent + ns(spacing(transit, std::chrono::milliseconds {rtt_ms})));
      }
      return earliest;
    }

    bool enabled_ {false};
    std::atomic<std::int64_t> sent_ns_ {0};
    std::atomic<std::int64_t> transit_ms_ {0};
    std::atomic<std::int64_t> raised_ns_ {0};
    std::atomic<std::int64_t> held_rtt_ms_ {0};
    std::atomic<bool> held_ {false};
  };
}  // namespace stream::pacing
