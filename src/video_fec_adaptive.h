/**
 * @file src/video_fec_adaptive.h
 * @brief Parity percentage for ordinary video that follows client-reported loss.
 *
 * A fixed percentage spends the same parity on a clean link as on a lossy one.
 * This controller starts at the configured percentage, drifts down to a floor
 * while the client reports no loss, and rises as soon as it does. The
 * percentage travels in every video packet, so the client needs no notice.
 *
 * Moonlight reports only the blocks that needed recovery or were abandoned
 * (SS_FRAME_FEC_STATUS), which makes silence the evidence of a clean link.
 *
 * With loss protection (video_loss_protection) it also keeps what a lossy link
 * has shown it needs: a block the client had to give up for want of a few
 * packets raises the parity packets every block gets, and a link that loses a
 * packet again soon after its protection was relaxed waits longer before the
 * next relaxation.
 */
#pragma once

#include "video_fec_status.h"

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <utility>

namespace stream::pacing {
  class adaptive_fec_t {
  public:
    using clock = std::chrono::steady_clock;

    /// Range the controller moves in when the configured value lies inside it.
    /// A configured value outside it stretches the range to include it.
    static constexpr int low_percentage = 10;
    static constexpr int high_percentage = 50;

    /// Parity is sized at this multiple of the measured loss (in percent of it)
    /// plus a constant margin in percentage points.
    static constexpr int headroom_percent = 150;
    static constexpr int margin_points = 5;

    /// A single block says something about the link only when it is this large;
    /// smaller ones count towards the windowed loss ratio alone, so one unlucky
    /// datagram of a three-packet frame is not read as a third of the link.
    static constexpr int large_block_packets = 16;
    /// Fewest packets sent in a window for its loss ratio to be meaningful.
    static constexpr std::uint64_t window_min_packets = 30;
    static constexpr auto window = std::chrono::seconds(1);

    /// How long a measurement keeps the percentage from decaying below it.
    static constexpr auto hold = std::chrono::seconds(20);
    /// How fast the percentage returns once nothing justifies it any more.
    static constexpr auto decay_interval = std::chrono::seconds(4);
    static constexpr int decay_points = 2;

    /// Loss protection: most parity packets per block a lost or nearly lost
    /// block can ask for. The sender also bounds it by a share of each block's
    /// data packets (video_pacing_policy.h, block_min_parity).
    static constexpr int wanted_parity_cap = 6;
    /// How long such a request stands after the last block that needed it, and
    /// how fast it is withdrawn afterwards, one packet at a time.
    static constexpr auto wanted_hold = std::chrono::seconds(60);
    static constexpr auto wanted_decay_interval = std::chrono::seconds(20);
    /// The wait before relaxing doubles each time loss returns within
    /// `settled_after` of a relaxation, up to `longest_quiet_wait`.
    static constexpr auto settled_after = std::chrono::minutes(5);
    static constexpr auto longest_quiet_wait = std::chrono::minutes(10);
    /// Key frame requests this soon after the start belong to the connection,
    /// not to the link.
    static constexpr auto startup_grace = std::chrono::seconds(5);

    /// What the client reported since the last take_counts(), for the log.
    struct counts_t {
      std::uint32_t repaired {};  ///< Blocks rebuilt from parity.
      std::uint32_t abandoned {};  ///< Blocks too incomplete to rebuild.
      std::uint32_t undecodable {};  ///< Reference invalidations and key frame requests.
      std::uint32_t longest_run {};  ///< Most frames invalidated by one request.

      bool any() const {
        return repaired || abandoned || undecodable;
      }
    };

    /// Placeholder until a session configures its controller.
    adaptive_fec_t() = default;

    adaptive_fec_t(bool enabled, int configured, bool loss_protection = false):
        enabled_ {enabled},
        protect_ {enabled && loss_protection},
        floor_ {enabled ? std::min(configured, low_percentage) : configured},
        ceiling_ {enabled ? std::max(configured, high_percentage) : configured},
        current_ {configured},
        needed_ {floor_} {
    }

    /// Percentage to apply to the next frame.
    int percentage() const {
      return current_;
    }

    bool enabled() const {
      return enabled_;
    }

    /**
     * @brief Fewest parity packets a block gets.
     * @param requested The minimum the client asked for at connection.
     *
     * The client's minimum of two triples the packets of a one-packet frame and
     * doubles those of a two-packet one, which is most of the traffic of light
     * desktop use at a high frame rate. Once the percentage has settled at its
     * floor and no block has needed recovery for long enough, one is enough;
     * the first report of a lost packet restores the client's minimum.
     */
    int min_parity(int requested) const {
      return quiet_ ? std::min(requested, 1) : requested;
    }

    /**
     * @brief Parity packets per block that recent losses showed were needed.
     *
     * Zero when nothing asks for more than min_parity(). The percentage sizes
     * parity for the average loss; a frame of a dozen packets with two parity
     * packets is still lost whenever three of them go missing together, which
     * a link losing a few percent does many times a minute.
     */
    int wanted_parity() const {
      return wanted_parity_;
    }

    /**
     * @brief Whether the link lost a packet recently (loss protection only).
     *
     * The sender then holds back the parity of small frames by a few
     * milliseconds, so that one short interruption cannot take a frame and
     * its parity together.
     */
    bool lossy() const {
      return lossy_;
    }

    /// How long the link must stay clean before protection is relaxed.
    std::chrono::seconds quiet_wait() const {
      return std::chrono::duration_cast<std::chrono::seconds>(quiet_wait_);
    }

    counts_t take_counts() {
      return std::exchange(counts_, counts_t {});
    }

    /**
     * @brief Account for one validated, de-duplicated block report.
     * @return true if anything the sender applies changed.
     */
    bool on_report(clock::time_point now, const fec_status_t &status) {
      if (!enabled_ || status.received_data >= status.data) {
        return false;
      }
      const int total = int(status.data) + status.parity;
      const int received = int(status.received_data) + status.received_parity;
      const bool recovered = received >= int(status.data);
      // A recovered block is reported the moment enough of it arrived, before
      // its remaining parity; only its data packets are known to be lost. An
      // abandoned block is reported after everything that would arrive did.
      const int lost = recovered ? int(status.data) - status.received_data : total - received;
      window_lost_ += std::uint64_t(std::max(lost, 0));
      ++(recovered ? counts_.repaired : counts_.abandoned);
      bool changed = note_loss(now);
      if (protect_) {
        // An abandoned block would have been rebuilt with as many parity
        // packets as it lost; one that used its last parity packet gets one to
        // spare.
        changed |= want_parity(now, recovered ? (lost >= int(status.parity) ? lost + 1 : 0) : lost);
      }

      if (status.data < large_block_packets) {
        return changed;
      }
      const int of = recovered ? int(status.data) : total;
      return need(now, (lost * 100 + of - 1) / of) || changed;
    }

    /**
     * @brief The client could not decode `frames` frames in a row.
     * @return true if anything the sender applies changed.
     *
     * It asks for a reference invalidation or a key frame. A frame none of
     * whose packets arrived has no block report, so this is the only trace of
     * it. Used with loss protection only.
     */
    bool on_frame_lost(clock::time_point now, std::uint32_t frames = 1) {
      if (!protect_ || !started_ || now - started_at_ < startup_grace) {
        return false;
      }
      ++counts_.undecodable;
      counts_.longest_run = std::max(counts_.longest_run, frames);
      return note_loss(now);
    }

    /**
     * @brief Close loss windows and let the percentage decay once loss has stopped.
     * @param packets_sent Video packets sent on this session so far.
     * @return true if anything the sender applies changed.
     */
    bool tick(clock::time_point now, std::uint64_t packets_sent) {
      if (!enabled_) {
        return false;
      }
      if (!started_) {
        // Nothing is known about the link yet: hold the configured value for the
        // first interval of the session.
        started_ = true;
        started_at_ = now;
        window_start_ = now;
        window_sent_base_ = packets_sent;
        needed_since_ = now;
        last_loss_ = now;
        next_decay_ = now + hold;
        return false;
      }

      bool changed = false;
      if (now - window_start_ >= window) {
        const auto sent = packets_sent - window_sent_base_;
        if (window_lost_ > 0 && sent >= window_min_packets) {
          changed = need(now, int(std::min<std::uint64_t>(window_lost_ * 100 / sent, 100)));
        }
        window_start_ = now;
        window_sent_base_ = packets_sent;
        window_lost_ = 0;
      }

      if (now - needed_since_ >= hold) {
        needed_ = floor_;
      }
      if (current_ > needed_ && now >= next_decay_) {
        current_ = std::max(current_ - decay_points, needed_);
        next_decay_ = now + decay_interval;
        changed = true;
      }
      if (wanted_parity_ > 0 && now >= next_wanted_decay_) {
        --wanted_parity_;
        next_wanted_decay_ = now + wanted_decay_interval;
        changed = true;
      }
      const bool clean = now - last_loss_ >= quiet_wait_;
      if (!quiet_ && current_ <= floor_ && wanted_parity_ == 0 && clean) {
        quiet_ = true;
        relaxed_since_ = now;
        changed = true;
      }
      if (lossy_ && clean) {
        lossy_ = false;
        changed = true;
      }
      return changed;
    }

  private:
    /// Record that `loss_percent` of the packets were lost; true if that raised the percentage.
    bool need(clock::time_point now, int loss_percent) {
      const int wanted = std::clamp(loss_percent * headroom_percent / 100 + margin_points, floor_, ceiling_);
      if (wanted >= needed_) {
        needed_ = wanted;
        needed_since_ = now;
      }
      if (wanted <= current_) {
        return false;
      }
      current_ = wanted;
      next_decay_ = now + hold;
      return true;
    }

    /// A packet was lost: restore the client's parity minimum. True if that changed anything.
    bool note_loss(clock::time_point now) {
      last_loss_ = now;
      bool changed = false;
      if (std::exchange(quiet_, false)) {
        changed = true;
        if (protect_) {
          // Loss this soon after relaxing says the relaxation was premature;
          // after a long clean stretch it is an isolated event.
          quiet_wait_ = now - relaxed_since_ < settled_after ?
                          std::min<clock::duration>(quiet_wait_ * 2, longest_quiet_wait) :
                          clock::duration {hold};
        }
      }
      if (protect_ && !std::exchange(lossy_, true)) {
        changed = true;
      }
      return changed;
    }

    /// A block needed `packets` parity packets; true if that raised the request.
    bool want_parity(clock::time_point now, int packets) {
      packets = std::min(packets, wanted_parity_cap);
      if (packets <= 0 || packets < wanted_parity_) {
        return false;
      }
      next_wanted_decay_ = now + wanted_hold;
      return std::exchange(wanted_parity_, packets) != packets;
    }

    bool enabled_ {false};
    bool protect_ {false};
    int floor_ {20};
    int ceiling_ {20};
    int current_ {20};
    /// Highest percentage a recent measurement asked for, and when it did.
    int needed_ {20};
    clock::time_point needed_since_ {};
    bool started_ {false};
    clock::time_point started_at_ {};
    clock::time_point window_start_ {};
    std::uint64_t window_sent_base_ {};
    std::uint64_t window_lost_ {};
    clock::time_point next_decay_ {};
    /// When a block last needed recovery, and whether that is long enough ago
    /// for min_parity() to go below what the client asked for.
    clock::time_point last_loss_ {};
    bool quiet_ {false};
    clock::time_point relaxed_since_ {};
    clock::duration quiet_wait_ {hold};
    bool lossy_ {false};
    int wanted_parity_ {0};
    clock::time_point next_wanted_decay_ {};
    counts_t counts_;
  };
}  // namespace stream::pacing
