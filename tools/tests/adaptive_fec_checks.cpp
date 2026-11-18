// Standalone checks for the adaptive video FEC controller and the budget rule
// shared by session negotiation and runtime bitrate changes.
//
//   g++ -std=c++20 -I. tools/tests/adaptive_fec_checks.cpp -o build/microphone-tests/adaptive-fec-checks.exe
#include "src/video_fec_adaptive.h"
#include "src/video_pacing_policy.h"

#include <cstdio>
#include <cstdlib>

using namespace std::chrono_literals;
using stream::pacing::adaptive_fec_t;
using stream::pacing::fec_status_t;

namespace {
  int failures = 0;

  void check(bool condition, const char *what) {
    if (!condition) {
      std::printf("FAILED: %s\n", what);
      ++failures;
    }
  }

  // The rule from src/stream.h, repeated here because that header pulls in the
  // whole streaming stack. The static_asserts below pin both copies to the
  // figures the installed host logged for real sessions.
  constexpr int encoder_bitrate_for_budget(long long budget_kbps, int fec_percentage, int audio_kbps) {
    if (fec_percentage <= 80) {
      budget_kbps = budget_kbps * (100 - fec_percentage) / 100;
    }
    budget_kbps -= audio_kbps < budget_kbps / 5 ? audio_kbps : budget_kbps / 5;
    budget_kbps -= 500 < budget_kbps / 10 ? 500 : budget_kbps / 10;
    return static_cast<int>(budget_kbps);
  }
  // 15 Mbps with high quality stereo, 20% parity: the 10988 kbps of the session history.
  static_assert(encoder_bitrate_for_budget(15000, 20, 512) == 10988);
  // 3 Mbps with normal stereo: 1988 kbps.
  static_assert(encoder_bitrate_for_budget(3000, 20, 192) == 1988);

  fec_status_t recovered(int data, int percentage, int lost_data) {
    fec_status_t status;
    status.data = data;
    status.percentage = percentage;
    status.parity = (data * percentage + 99) / 100;
    status.received_data = data - lost_data;
    status.received_parity = lost_data;  // just enough parity to rebuild
    return status;
  }

  fec_status_t abandoned(int data, int percentage, int lost) {
    fec_status_t status;
    status.data = data;
    status.percentage = percentage;
    status.parity = (data * percentage + 99) / 100;
    status.received_data = data - lost;
    status.received_parity = status.parity;
    return status;
  }

  // A block of `data` + `parity` packets of which the client received these.
  fec_status_t block(int data, int parity, int received_data, int received_parity) {
    fec_status_t status;
    status.data = data;
    status.parity = parity;
    status.percentage = parity * 100 / data;
    status.received_data = received_data;
    status.received_parity = received_parity;
    return status;
  }

  struct link_t {
    adaptive_fec_t fec;
    adaptive_fec_t::clock::time_point now {};
    std::uint64_t sent = 0;

    explicit link_t(int configured, bool enabled = true, bool loss_protection = false):
        fec {enabled, configured, loss_protection} {
    }

    // Advance in control-loop steps while sending `packets_per_second`.
    void run(std::chrono::milliseconds duration, int packets_per_second = 600) {
      for (auto elapsed = 0ms; elapsed < duration; elapsed += 100ms) {
        now += 100ms;
        sent += packets_per_second / 10;
        fec.tick(now, sent);
      }
    }
  };
}  // namespace

int main() {
  {
    // A clean link drifts from the configured value down to the floor, no further.
    link_t link {20};
    check(link.fec.percentage() == 20, "starts at the configured percentage");
    link.run(10s);
    check(link.fec.percentage() == 20, "holds the configured percentage while the link is unknown");
    link.run(60s);
    check(link.fec.percentage() == adaptive_fec_t::low_percentage, "decays to the floor on a clean link");
    link.run(600s);
    check(link.fec.percentage() == adaptive_fec_t::low_percentage, "never goes below the floor");
  }
  {
    // A large block that lost a tenth of its packets raises parity at once, with headroom.
    link_t link {20};
    link.run(90s);
    check(link.fec.on_report(link.now, recovered(100, 10, 10)), "a lossy large block raises parity");
    check(link.fec.percentage() == 20, "10% loss asks for 20% parity");
    link.run(10s);
    check(link.fec.percentage() == 20, "a raise is held");
    link.run(120s);
    check(link.fec.percentage() == adaptive_fec_t::low_percentage, "parity returns to the floor once loss stops");
  }
  {
    // An abandoned block asks for more than it carried.
    link_t link {20};
    link.run(90s);
    link.fec.on_report(link.now, abandoned(100, 10, 25));
    check(link.fec.percentage() > 30, "an unrecoverable block raises parity past what it had");
    check(link.fec.percentage() <= adaptive_fec_t::high_percentage, "parity stays under the ceiling");
  }
  {
    // One lost datagram of a tiny frame is not a third of the link.
    link_t link {20};
    link.run(90s);
    link.fec.on_report(link.now, recovered(1, 200, 1));
    check(link.fec.percentage() == adaptive_fec_t::low_percentage, "a one-packet block does not raise parity by itself");
    link.run(2s, 60);
    check(link.fec.percentage() == adaptive_fec_t::low_percentage, "one lost packet in an idle second is ignored");
  }
  {
    // Steady loss spread over small frames is still seen through the windowed ratio.
    link_t link {20};
    link.run(90s);
    for (int second = 0; second < 30; ++second) {
      for (int i = 0; i < 12; ++i) {
        link.fec.on_report(link.now, recovered(4, 50, 1));
      }
      link.run(1s, 150);  // 12 lost of 150 sent: 8%
    }
    check(link.fec.percentage() >= 15 && link.fec.percentage() <= 20, "8% windowed loss holds about 17% parity");
    link.run(200s, 150);
    check(link.fec.percentage() == adaptive_fec_t::low_percentage, "and decays once it stops");
  }
  {
    // Ongoing light loss keeps parity where that loss needs it, not at an old peak.
    link_t link {20};
    link.run(90s);
    link.fec.on_report(link.now, recovered(100, 10, 20));
    check(link.fec.percentage() == 35, "20% loss asks for 35% parity");
    for (int second = 0; second < 120; ++second) {
      link.fec.on_report(link.now, recovered(100, 35, 4));
      link.run(1s);
    }
    check(link.fec.percentage() == 11, "settles on what the continuing 4% loss needs");
  }
  {
    // The client's minimum of two parity packets is kept until the link has been
    // silent for long enough, and comes back with the first lost packet.
    link_t link {20};
    check(link.fec.min_parity(2) == 2, "starts with the parity minimum the client asked for");
    link.run(30s);
    check(link.fec.percentage() > adaptive_fec_t::low_percentage && link.fec.min_parity(2) == 2,
          "keeps that minimum while the percentage is still settling");
    link.run(60s);
    check(link.fec.min_parity(2) == 1, "one parity packet is enough once the link has been clean");
    check(link.fec.min_parity(0) == 0 && link.fec.min_parity(1) == 1, "never raises a minimum the client set lower");
    check(link.fec.on_report(link.now, recovered(1, 200, 1)), "a lost packet of a one-packet frame is published");
    check(link.fec.min_parity(2) == 2, "and restores the client's minimum at once");
    link.run(10s);
    check(link.fec.min_parity(2) == 2, "which is held after the loss");
    link.fec.on_report(link.now, recovered(2, 100, 1));
    link.run(15s);
    check(link.fec.min_parity(2) == 2, "a further loss restarts the wait");
    link.run(10s);
    check(link.fec.min_parity(2) == 1, "and it relaxes again once the link has stayed clean");
    link.fec.on_report(link.now, abandoned(100, 10, 25));
    link.run(30s);
    check(link.fec.min_parity(2) == 2, "it stays at the client's minimum while the percentage is raised");
  }
  {
    // Disabled: the configured value, whatever is reported.
    link_t link {20, false};
    link.run(120s);
    link.fec.on_report(link.now, recovered(100, 20, 15));
    check(link.fec.percentage() == 20 && !link.fec.enabled(), "a disabled controller stays at the configured percentage");
    check(link.fec.min_parity(2) == 2, "and at the client's parity minimum");
  }
  {
    // Configured values outside the usual range stretch it.
    link_t low {5};
    low.run(120s);
    check(low.fec.percentage() == 5, "a low configured percentage is its own floor");
    link_t high {80};
    high.run(30s);
    high.fec.on_report(high.now, abandoned(100, 80, 150));
    check(high.fec.percentage() <= 80, "a high configured percentage is its own ceiling");
  }

  {
    // Loss protection: a block given up for want of a few packets asks every
    // block for the parity it lacked, for a while.
    link_t link {20, true, true};
    link.run(90s);
    check(link.fec.wanted_parity() == 0 && !link.fec.lossy(), "asks for nothing on a clean link");
    check(link.fec.on_report(link.now, block(6, 2, 4, 1)), "an abandoned block is published");
    check(link.fec.wanted_parity() == 3, "a block that lost three packets asks for three parity packets");
    check(link.fec.lossy(), "and marks the link as losing packets");
    link.fec.on_report(link.now, block(6, 2, 5, 0));
    check(link.fec.wanted_parity() == 3, "a smaller need does not lower the request");
    link.fec.on_report(link.now, block(12, 3, 6, 0));
    check(link.fec.wanted_parity() == adaptive_fec_t::wanted_parity_cap, "the request is capped");
    link.run(59s);
    check(link.fec.wanted_parity() == adaptive_fec_t::wanted_parity_cap, "it stands for a minute");
    link.run(2s);
    check(link.fec.wanted_parity() == adaptive_fec_t::wanted_parity_cap - 1, "then goes one packet at a time");
    link.run(120s);
    check(link.fec.wanted_parity() == 0, "down to nothing");
    check(link.fec.min_parity(2) == 1 && !link.fec.lossy(), "after which the link counts as clean again");
  }
  {
    // A block rebuilt with its last parity packet asks for one to spare; one
    // rebuilt with parity left over asks for nothing.
    link_t link {20, true, true};
    link.run(90s);
    link.fec.on_report(link.now, block(10, 2, 9, 1));
    check(link.fec.wanted_parity() == 0, "a block rebuilt with parity to spare asks for nothing more");
    link.fec.on_report(link.now, block(10, 2, 8, 2));
    check(link.fec.wanted_parity() == 3, "a block rebuilt with its last parity packet asks for one more");
  }
  {
    // Loss soon after a relaxation makes the next one wait longer.
    link_t link {20, true, true};
    link.run(90s);
    check(link.fec.min_parity(2) == 1 && link.fec.quiet_wait() == 20s, "relaxes after twenty clean seconds at first");
    link.fec.on_report(link.now, recovered(1, 200, 1));
    check(link.fec.min_parity(2) == 2 && link.fec.quiet_wait() == 40s, "a loss soon after relaxing doubles the wait");
    link.run(30s);
    check(link.fec.min_parity(2) == 2 && link.fec.lossy(), "the client's minimum is kept for the longer wait");
    link.run(15s);
    check(link.fec.min_parity(2) == 1 && !link.fec.lossy(), "and relaxed once it has passed");
    for (int i = 0; i < 8; ++i) {
      link.fec.on_report(link.now, recovered(1, 200, 1));
      link.run(std::chrono::seconds {link.fec.quiet_wait().count() + 5});
    }
    check(link.fec.quiet_wait() == 600s, "the wait stops growing at ten minutes");
    check(link.fec.min_parity(2) == 1, "and the link is still relaxed when it stays clean that long");
    link.run(400s);
    link.fec.on_report(link.now, recovered(1, 200, 1));
    check(link.fec.quiet_wait() == 20s, "a loss after a long clean stretch is an isolated event");
  }
  {
    // A frame the client could not decode counts as a loss, except while connecting.
    link_t link {20, true, true};
    link.run(1s);
    check(!link.fec.on_frame_lost(link.now) && !link.fec.lossy(), "the key frame request of a connection is not a loss");
    link.run(90s);
    check(link.fec.min_parity(2) == 1, "relaxed before the frame is lost");
    check(link.fec.on_frame_lost(link.now, 3), "a reference invalidation is published");
    check(link.fec.min_parity(2) == 2 && link.fec.lossy(), "and restores the client's minimum");
    const auto counts = link.fec.take_counts();
    check(counts.undecodable == 1 && counts.longest_run == 3, "the lost frames are counted for the log");
    check(!link.fec.take_counts().any(), "once");
  }
  {
    // Without loss protection none of this happens.
    link_t link {20};
    link.run(90s);
    link.fec.on_report(link.now, block(6, 2, 4, 1));
    check(link.fec.wanted_parity() == 0 && !link.fec.lossy(), "no parity request without loss protection");
    check(!link.fec.on_frame_lost(link.now), "a lost frame is ignored without it");
    link.run(25s);
    check(link.fec.min_parity(2) == 1 && link.fec.quiet_wait() == 20s, "and the wait stays at twenty seconds");
  }
  {
    // The sender bounds the request by half of each block's data packets.
    using stream::pacing::block_min_parity;
    check(block_min_parity(1, 2, 6) == 2 && block_min_parity(4, 2, 6) == 2, "small blocks keep the session minimum");
    check(block_min_parity(5, 2, 6) == 3 && block_min_parity(8, 2, 6) == 4, "medium blocks get half their data packets");
    check(block_min_parity(12, 2, 6) == 6 && block_min_parity(40, 2, 6) == 6, "large blocks get the whole request");
    check(block_min_parity(8, 2, 0) == 2 && block_min_parity(8, 1, 0) == 1 && block_min_parity(8, 2, 1) == 2, "no request, no change");
    check(stream::pacing::fec_expanded_packets(8, 10, block_min_parity(8, 2, 6)) == 12, "which the packet count follows");
  }
  {
    // Trailing parity: only small single-block frames on a lossy link.
    using stream::pacing::parity_trail_t;
    check(!parity_trail_t::of(false, 1, 3, 2, 60).active(), "no trail on a clean link");
    check(!parity_trail_t::of(true, 2, 3, 2, 60).active(), "no trail for a frame of several blocks");
    check(!parity_trail_t::of(true, 1, parity_trail_t::max_data_packets + 1, 2, 60).active(), "no trail for a large frame");
    check(!parity_trail_t::of(true, 1, 3, 0, 60).active(), "no trail without parity");
    const auto trail = parity_trail_t::of(true, 1, 3, 2, 60);
    check(trail.active(), "a small frame on a lossy link trails its parity");
    check(trail.delay(0) > 4ms && trail.delay(0) < 4200us, "the first parity packet a quarter of a frame interval later");
    check(trail.delay(1) > 8ms && trail.delay(1) <= 8334us, "the last one half an interval later");
    check(parity_trail_t::of(true, 1, 3, 2, 120).delay(1) < 4200us, "scaled to the frame rate");
  }

  if (failures) {
    std::printf("%d adaptive FEC check(s) failed\n", failures);
    return EXIT_FAILURE;
  }
  std::printf("Passed adaptive FEC checks.\n");
  return EXIT_SUCCESS;
}
