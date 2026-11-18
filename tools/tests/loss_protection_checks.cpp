// Closed-loop model of video_loss_protection: the real parity controller and
// packet rules of the send path, a client that reports blocks the way
// Moonlight does, and a link that loses packets at random or goes silent for a
// few milliseconds. Prints how many frames each link loses with and without
// the option, and checks that the option keeps its promises.
//
// This is a model. The loss patterns are assumptions, not measurements of a
// real link.
//
//   g++ -std=c++20 -O2 -I. tools/tests/loss_protection_checks.cpp -o build/microphone-tests/loss-protection-checks.exe
#include "src/video_fec_adaptive.h"
#include "src/video_pacing_policy.h"

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <random>
#include <vector>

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

  using nanoseconds = std::chrono::nanoseconds;

  struct link_model_t {
    const char *name;
    double random_loss;  ///< Share of packets lost independently.
    double outages_per_second;  ///< Silences of the link, at random times.
    double outage_ms;  ///< Their mean length (exponential).
  };

  struct result_t {
    double lost_per_minute {};
    double overhead {};  ///< Parity packets per data packet.
    std::uint64_t packets {};
  };

  constexpr int fps = 60;
  constexpr nanoseconds frame_interval {1'000'000'000 / fps};
  constexpr nanoseconds packet_gap {80'000};  ///< Between packets of a burst.
  constexpr nanoseconds report_delay {50'000'000};  ///< Client report back at the host.

  result_t run(const link_model_t &link, double mean_packets, bool loss_protection, int minutes = 30, unsigned seed = 7) {
    std::mt19937 sizes {seed};
    std::mt19937 drops {seed + 1};
    std::mt19937 gaps {seed + 2};
    std::lognormal_distribution<double> size {std::log(mean_packets), 0.45};
    std::uniform_real_distribution<double> unit {0., 1.};

    // The link's silences over the whole run.
    std::vector<std::pair<nanoseconds, nanoseconds>> outages;
    const nanoseconds end = std::chrono::minutes {minutes};
    if (link.outages_per_second > 0) {
      std::exponential_distribution<double> between {link.outages_per_second};
      std::exponential_distribution<double> length {1000. / link.outage_ms};
      for (double t = between(gaps); t < double(minutes) * 60.; t += between(gaps)) {
        const auto start = nanoseconds {std::int64_t(t * 1e9)};
        outages.emplace_back(start, start + nanoseconds {std::int64_t(length(gaps) * 1e9)});
      }
    }
    std::size_t outage = 0;
    const auto dropped = [&](nanoseconds when) {
      if (unit(drops) < link.random_loss) {
        return true;
      }
      for (auto index = outage; index < outages.size() && outages[index].first <= when; ++index) {
        if (when <= outages[index].second) {
          return true;
        }
      }
      return false;
    };

    adaptive_fec_t fec {true, 20, loss_protection};
    const adaptive_fec_t::clock::time_point epoch {};
    struct event_t {
      nanoseconds due;
      bool frame_lost;
      fec_status_t status;
    };
    std::deque<event_t> events;

    std::uint64_t sent = 0;
    std::uint64_t data_sent = 0;
    std::uint64_t lost_frames = 0;
    nanoseconds next_tick {};
    nanoseconds busy_until {};
    for (std::int64_t frame = 0; frame_interval * frame < end; ++frame) {
      const nanoseconds start = std::max(frame_interval * frame, busy_until);
      // What the control thread did before this frame left.
      for (; next_tick <= start; next_tick += 100ms) {
        while (!events.empty() && events.front().due <= next_tick) {
          const auto &event = events.front();
          if (event.frame_lost) {
            fec.on_frame_lost(epoch + event.due);
          } else {
            fec.on_report(epoch + event.due, event.status);
          }
          events.pop_front();
        }
        fec.tick(epoch + next_tick, sent);
      }
      while (outage < outages.size() && outages[outage].second < start) {
        ++outage;
      }

      auto data = std::size_t(std::clamp(std::lround(size(sizes)), 1L, 30L));
      if (unit(sizes) < 0.01) {
        data = std::min<std::size_t>(data * 6, 180);  // a scene change
      }
      const auto min_parity = stream::pacing::block_min_parity(data, std::size_t(fec.min_parity(2)), std::size_t(fec.wanted_parity()));
      const auto parity = stream::pacing::fec_expanded_packets(data, fec.percentage(), min_parity) - data;
      const auto trail = stream::pacing::parity_trail_t::of(fec.lossy(), 1, data, parity, fps);

      std::size_t received_data = 0;
      std::size_t received_parity = 0;
      for (std::size_t packet = 0; packet < data; ++packet) {
        received_data += !dropped(start + packet_gap * std::int64_t(packet));
      }
      const nanoseconds data_end = start + packet_gap * std::int64_t(data - 1);
      nanoseconds last = data_end;
      for (std::size_t packet = 0; packet < parity; ++packet) {
        last = trail.active() ? data_end + trail.delay(packet) : data_end + packet_gap * std::int64_t(packet + 1);
        received_parity += !dropped(last);
      }
      // The sender does not wait for the trail when the next frame is ready.
      busy_until = std::min(last, frame_interval * (frame + 1)) + packet_gap;
      sent += data + parity;
      data_sent += data;

      if (received_data == data) {
        continue;
      }
      const bool rebuilt = received_data + received_parity >= data;
      if (!rebuilt) {
        ++lost_frames;
        // The client asks for a new reference whether or not it saw any packet.
        events.push_back({last + report_delay, true, {}});
      }
      if (received_data + received_parity > 0) {
        fec_status_t status;
        status.data = std::uint16_t(data);
        status.parity = std::uint16_t(parity);
        status.received_data = std::uint16_t(received_data);
        // A rebuilt block is reported as soon as enough of it arrived.
        status.received_parity = std::uint16_t(rebuilt ? data - received_data : received_parity);
        events.push_back({last + report_delay, false, status});
      }
    }
    return {double(lost_frames) / minutes, double(sent - data_sent) / double(data_sent), sent};
  }
}  // namespace

int main() {
  const link_model_t clean {"no loss", 0., 0., 0.};
  const link_model_t random1 {"1 % at random", 0.01, 0., 0.};
  const link_model_t random3 {"3 % at random", 0.03, 0., 0.};
  const link_model_t random5 {"5 % at random", 0.05, 0., 0.};
  const link_model_t short_outages {"silences of 1 ms, 2 a second", 0., 2., 1.};
  const link_model_t outages {"silences of 3 ms, 2 a second", 0., 2., 3.};
  const link_model_t long_outages {"silences of 30 ms, 1 a second", 0., 1., 30.};
  const link_model_t mixed {"1 % and silences of 3 ms, 1 a second", 0.01, 1., 3.};
  const link_model_t rare {"a silence of 3 ms every 3 minutes", 0., 1. / 180., 3.};

  std::printf("Frames lost per minute at %d fps, without and with loss protection (parity packets per data packet):\n", fps);
  for (const double mean : {2., 5., 17.}) {
    std::printf("\n  frames of about %.0f data packets\n", mean);
    for (const auto &link : {clean, random1, random3, random5, short_outages, outages, long_outages, mixed, rare}) {
      const auto before = run(link, mean, false);
      const auto after = run(link, mean, true);
      std::printf("    %-40s %7.2f (+%3.0f %%)  ->  %7.2f (+%3.0f %%)\n", link.name, before.lost_per_minute, before.overhead * 100., after.lost_per_minute, after.overhead * 100.);
    }
  }

  for (const double mean : {2., 5., 17.}) {
    check(run(clean, mean, true).packets == run(clean, mean, false).packets, "a clean link is sent exactly the same packets");
    const auto before = run(random3, mean, false);
    const auto after = run(random3, mean, true);
    // Thirty minutes hold a handful of lost frames at these rates: allow for chance.
    check(after.lost_per_minute <= before.lost_per_minute * 1.5 + 0.5, "random loss does not lose more frames with protection");
    check(after.overhead <= before.overhead + 0.5, "and protection never adds more than half of the data again");
    const auto silent_before = run(long_outages, mean, false);
    const auto silent_after = run(long_outages, mean, true);
    check(silent_after.lost_per_minute <= silent_before.lost_per_minute * 1.05, "long silences are not made worse");
  }
  {
    const auto before = run(random3, 5., false);
    const auto after = run(random3, 5., true);
    check(after.lost_per_minute * 4 <= before.lost_per_minute, "3 % random loss on five-packet frames: at most a quarter of the frames lost");
  }
  {
    // Larger frames are already covered by the percentage, with or without it.
    check(run(random3, 17., false).lost_per_minute < 1. && run(random3, 17., true).lost_per_minute < 1., "3 % random loss on seventeen-packet frames: under one frame a minute either way");
  }
  {
    const auto before = run(outages, 2., false);
    const auto after = run(outages, 2., true);
    check(after.lost_per_minute * 2 <= before.lost_per_minute, "3 ms silences on two-packet frames: at most half, by trailing parity");
  }
  {
    // A loss every few minutes must not leave the stream permanently protected.
    const auto before = run(rare, 5., false);
    const auto after = run(rare, 5., true);
    check(after.overhead <= before.overhead + 0.08, "rare losses cost little");
  }

  if (failures) {
    std::printf("%d loss protection check(s) failed\n", failures);
    return EXIT_FAILURE;
  }
  std::printf("Passed loss protection checks.\n");
  return EXIT_SUCCESS;
}
