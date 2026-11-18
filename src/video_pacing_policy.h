/**
 * @file src/video_pacing_policy.h
 * @brief Shared packet pacing math for video transports.
 */
#pragma once

#include <algorithm>
#include <chrono>
#include <cstddef>
#include <cstdint>
#include <limits>

namespace stream::pacing {
  /// Data plus parity packets for one FEC block, matching the video send path.
  inline std::size_t fec_expanded_packets(std::size_t data_packets, int fec_percentage, std::size_t min_parity_packets) {
    auto parity_packets = (data_packets * std::size_t(std::max(fec_percentage, 0)) + 99) / 100;
    if (fec_percentage > 0 && parity_packets < min_parity_packets) {
      parity_packets = min_parity_packets;
    }
    return data_packets + parity_packets;
  }

  /// Share of a block's data packets that loss protection may ask for as parity
  /// (video_loss_protection), in percent. Above it the parity percentage decides.
  inline constexpr std::size_t wanted_parity_share_percent = 50;

  /// Fewest parity packets for a block of `data_packets`.
  ///
  /// `min_parity_packets` is the session's minimum. `wanted_packets` is what
  /// recent losses showed a block needs (adaptive_fec_t::wanted_parity): it
  /// raises the minimum for blocks large enough for it to stay within the
  /// share above. A frame of one or two packets keeps the session's minimum,
  /// which already doubles or triples it.
  inline std::size_t block_min_parity(std::size_t data_packets, std::size_t min_parity_packets, std::size_t wanted_packets) {
    if (wanted_packets <= min_parity_packets) {
      return min_parity_packets;
    }
    const auto share = (data_packets * wanted_parity_share_percent + 99) / 100;
    return std::max(min_parity_packets, std::min(wanted_packets, share));
  }

  /// When the parity packets of a small frame leave, on a link that lost a
  /// packet recently (video_loss_protection).
  ///
  /// A frame of a few packets leaves in well under a millisecond, so an
  /// interruption of the link that takes one of its packets takes them all,
  /// parity included. Its data packets still leave at once, which costs no
  /// latency; its parity packets follow at even intervals over `window`, and
  /// rebuild the frame when the interruption was shorter than that.
  struct parity_trail_t {
    /// Largest frame, in data packets, whose parity is held back. Above it
    /// parity cannot replace enough of the frame for the delay to matter.
    static constexpr std::size_t max_data_packets = 8;
    /// Share of the frame interval the parity is spread over, in percent.
    static constexpr int window_percent = 50;

    std::chrono::nanoseconds step {};

    /// The trail for one block, or nothing (a zero step) when it does not apply.
    static parity_trail_t of(bool lossy, std::size_t blocks, std::size_t data_packets, std::size_t parity_packets, int framerate) {
      if (!lossy || blocks != 1 || data_packets > max_data_packets || parity_packets == 0 || framerate <= 0) {
        return {};
      }
      const auto window = std::chrono::nanoseconds {1'000'000'000LL * window_percent / 100 / framerate};
      return {window / std::int64_t(parity_packets)};
    }

    bool active() const {
      return step.count() > 0;
    }

    /// Delay of parity packet `index` (from 0) after the last data packet left.
    std::chrono::nanoseconds delay(std::size_t index) const {
      return step * std::int64_t(index + 1);
    }
  };

  /// Packets in one millisecond of pacing time, based on stream and frame demand.
  /// `frame_packets` includes any transport parity packets for the frame.
  inline std::size_t packets_per_ms(
    std::uint64_t link_bps,
    int bitrate_kbps,
    std::size_t payload_bytes,
    std::size_t wire_bytes,
    std::size_t frame_packets,
    int framerate,
    std::uint64_t calibrated_pace_bps
  ) {
    if (payload_bytes == 0 || wire_bytes == 0) {
      return 1;
    }
    const auto frame_allowance = (frame_packets * std::uint64_t(std::max(framerate, 0)) + 999) / 1000;
    const auto bitrate_allowance = (std::uint64_t(std::max(bitrate_kbps, 0)) + 8 * payload_bytes - 1) / (8 * payload_bytes);
    const auto demand = std::max(frame_allowance, bitrate_allowance);
    const auto calibrated_packets = calibrated_pace_bps / 8 / 1000 / wire_bytes;
    if (link_bps == 0) {
      return std::max<std::size_t>(1, std::max(calibrated_packets, demand));
    }
    const auto link_packets = link_bps / 8 / 1000 / wire_bytes;
    const auto target_packets = calibrated_pace_bps ? calibrated_packets : link_bps * 80 / 100 / 8 / 1000 / wire_bytes;
    return std::max<std::size_t>(1, std::min(link_packets, std::max(target_packets, demand)));
  }

  /// Bound a send batch by both its configured maximum and one pacing quantum.
  inline std::size_t max_batch_bytes(std::size_t configured_max, std::size_t packets_per_quantum, std::size_t datagram_bytes) {
    const auto quantum_bytes = datagram_bytes && packets_per_quantum > std::numeric_limits<std::size_t>::max() / datagram_bytes ?
                                 std::numeric_limits<std::size_t>::max() :
                                 packets_per_quantum * datagram_bytes;
    return std::min(configured_max, quantum_bytes);
  }
}  // namespace stream::pacing
