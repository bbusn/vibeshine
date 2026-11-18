/**
 * @file src/video_packet_layout.h
 * @brief How a frame is divided over its packets.
 *
 * GameStream cuts a frame into packets of the negotiated size. The last one is
 * filled with zeros, and every parity packet is as long as a full data packet:
 * at a high frame rate and a modest bitrate that padding is a large share of
 * what crosses the link (a 1.5 Mbit/s stream at 90 frames per second is two
 * packets per frame, half a packet of zeros each, plus parity as long as the
 * longest). Dividing the frame evenly over the same number of packets removes
 * it: every packet of the frame shrinks to the size the frame needs.
 *
 * Reed-Solomon works byte column by byte column, so a block of shorter shards
 * is an ordinary block. The client only has to give a packet rebuilt from
 * parity the length of its block rather than the negotiated one, which it
 * announces (streamOptions 0x2). Unlike trimming zeros off the wire, this also
 * holds when packets are encrypted.
 */
#pragma once

#include <cstddef>

namespace stream::packet_layout {
  struct layout_t {
    std::size_t payload_size;  ///< Frame bytes carried by each packet, the last one included once padded.
    std::size_t packets;  ///< Data packets of the frame.
    std::size_t last_payload;  ///< Frame bytes in the last packet, 1 to payload_size.
  };

  /// The classic layout: full packets, whatever is left in the last one.
  constexpr layout_t padded(std::size_t frame_bytes, std::size_t max_payload) {
    const std::size_t packets = (frame_bytes + max_payload - 1) / max_payload;
    const std::size_t last = frame_bytes % max_payload;
    return {max_payload, packets, last ? last : max_payload};
  }

  /**
   * @brief The same number of packets, all of the size the frame needs.
   * @param frame_bytes Bytes to carry, frame header included; at least 1.
   * @param max_payload Bytes a packet of the negotiated size carries; at least 1.
   */
  constexpr layout_t even(std::size_t frame_bytes, std::size_t max_payload) {
    const std::size_t packets = (frame_bytes + max_payload - 1) / max_payload;
    const std::size_t payload = (frame_bytes + packets - 1) / packets;
    const std::size_t last = frame_bytes % payload;
    return {payload, (frame_bytes + payload - 1) / payload, last ? last : payload};
  }
}  // namespace stream::packet_layout
