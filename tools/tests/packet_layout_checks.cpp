// SPDX-License-Identifier: GPL-3.0-or-later
// Contracts of the even packet layout: it never needs more packets or bytes than
// the padded one, never exceeds the negotiated size, and loses no byte.
#include "src/video_packet_layout.h"

#include <iostream>
#include <stdexcept>

static long long assertions = 0;
static void require(bool condition, const char *message) {
  ++assertions;
  if (!condition) {
    throw std::runtime_error(message);
  }
}

int main() {
  try {
    using stream::packet_layout::even;
    using stream::packet_layout::padded;
    // 1008 and 1376 are what 1024- and 1392-byte packets carry.
    for (std::size_t max_payload : {1ul, 2ul, 7ul, 500ul, 1008ul, 1376ul}) {
      unsigned long long padded_wire = 0, even_wire = 0;
      for (std::size_t frame = 1; frame <= 40000; frame += (frame < 6000 ? 1 : 37)) {
        const auto before = padded(frame, max_payload);
        const auto after = even(frame, max_payload);
        require(after.packets == before.packets, "the frame keeps its number of packets");
        require(after.payload_size >= 1 && after.payload_size <= max_payload, "no packet exceeds the negotiated size");
        require(after.packets * after.payload_size >= frame, "every byte of the frame has a place");
        require((after.packets - 1) * after.payload_size < frame, "the last packet is not empty");
        require(after.last_payload >= 1 && after.last_payload <= after.payload_size, "the last packet's length is within the packet");
        require((after.packets - 1) * after.payload_size + after.last_payload == frame, "the lengths add up to the frame");
        require(after.packets * after.payload_size - frame < after.packets, "less than one byte of padding per packet");
        require((before.packets - 1) * before.payload_size + before.last_payload == frame, "the padded lengths add up too");
        padded_wire += before.packets * before.payload_size;
        even_wire += after.packets * after.payload_size;
      }
      require(even_wire <= padded_wire, "never more bytes than the padded layout");
      if (max_payload >= 500) {
        std::cout << "packets of " << max_payload << " bytes: " << (100.0 * double(padded_wire - even_wire) / double(padded_wire))
                  << " % fewer data bytes over frames of 1 to 40000 bytes\n";
      }
    }
    // A frame that fills its packets exactly is laid out the same either way.
    require(even(2016, 1008).payload_size == 1008 && even(2016, 1008).last_payload == 1008, "exact fit unchanged");
    // The case the option exists for: 1.5 Mbit/s at 90 frames per second.
    const auto small = even(2100, 1008);
    require(small.packets == 3 && small.payload_size == 700 && small.last_payload == 700, "2100 bytes in three packets of 700");
    std::cout << "PASS: " << assertions << " assertions; packet count, size bound, no lost byte, padding under one byte per packet.\n";
    return 0;
  } catch (const std::exception &error) {
    std::cerr << "FAIL: " << error.what() << "\n";
    return 1;
  }
}
