// Standalone checks for the key frame spacing rule (video_key_frame_spacing).
//
//   g++ -std=c++20 -I. tools/tests/idr_spacing_checks.cpp -o build/microphone-tests/idr-spacing-checks.exe
#include "src/video_idr_spacing.h"

#include <cstdio>

using namespace std::chrono_literals;
using stream::pacing::idr_spacing_t;

namespace {
  int failures = 0;

  void check(bool condition, const char *what) {
    if (!condition) {
      std::printf("FAILED: %s\n", what);
      ++failures;
    }
  }

  // 30 kB at 600 kbps is 400 ms on the wire.
  static_assert(idr_spacing_t::spacing(400ms, 40ms) == 470ms);
  static_assert(idr_spacing_t::spacing(0ms, 0ms) == idr_spacing_t::shortest);
  static_assert(idr_spacing_t::spacing(5000ms, 300ms) == idr_spacing_t::longest);

  /// Key frames a narrow link is asked to carry while every one of them is lost
  /// and the client asks again each @p request_every.
  int key_frames_in_a_storm(bool enabled, std::chrono::milliseconds request_every, std::chrono::milliseconds length) {
    idr_spacing_t spacing;
    spacing.reset(enabled);
    const idr_spacing_t::clock::time_point start {1000s};
    int key_frames = 0;
    bool wanted = false;
    for (auto t = 0ms; t < length; t += 10ms) {
      const auto now = start + t;
      if (t.count() % request_every.count() == 0 && spacing.on_request(now, 40ms)) {
        wanted = true;
      }
      if (spacing.take_due(now)) {
        wanted = true;
      }
      if (wanted) {
        // The encoder answers on the next frame; 30 kB at 600 kbps.
        spacing.on_key_frame_sent(now, 30000, 600);
        ++key_frames;
        wanted = false;
      }
    }
    return key_frames;
  }
}  // namespace

int main() {
  const idr_spacing_t::clock::time_point start {1000s};

  {
    idr_spacing_t spacing;
    spacing.reset(false);
    check(spacing.on_request(start, 40ms), "disabled: every request passes");
    spacing.on_key_frame_sent(start, 30000, 600);
    check(spacing.on_request(start + 1ms, 40ms), "disabled: a request right after a key frame passes");
    check(!spacing.take_due(start + 10s), "disabled: nothing is ever held");
  }

  {
    idr_spacing_t spacing;
    spacing.reset(true);
    check(spacing.on_request(start, 40ms), "the first request passes at once");
    spacing.on_key_frame_sent(start + 5ms, 30000, 600);
    check(!spacing.on_request(start + 100ms, 40ms), "a request before the key frame can have arrived is held");
    check(!spacing.take_due(start + 400ms), "and stays held while the key frame is on its way");
    check(spacing.take_due(start + 480ms), "then released once the key frame can have arrived");
    check(!spacing.take_due(start + 500ms), "and released only once");
  }

  {
    idr_spacing_t spacing;
    spacing.reset(true);
    spacing.on_key_frame_sent(start, 150000, 20000);  // 60 ms on a 20 Mbps stream
    check(spacing.on_request(start + 200ms, 20ms), "a fast link answers a later loss immediately");
    check(!spacing.on_request(start + 210ms, 20ms), "but not twice before the encoder has answered");
    check(spacing.take_due(start + 250ms), "the second request follows the shortest spacing");
  }

  {
    idr_spacing_t spacing;
    spacing.reset(true);
    spacing.on_key_frame_sent(start, 4000000, 500);  // an absurd estimate: over a minute
    check(!spacing.on_request(start + 10ms, 40ms), "an oversized key frame holds the next request");
    check(spacing.take_due(start + 1000ms), "but never for more than a second");
  }

  // Ten requests a second for ten seconds, as measured on a 1.2 Mbps link.
  const int unspaced = key_frames_in_a_storm(false, 100ms, 10s);
  const int spaced = key_frames_in_a_storm(true, 100ms, 10s);
  std::printf("storm of 100 requests: %d key frames unspaced, %d spaced\n", unspaced, spaced);
  check(unspaced == 100, "without spacing every request becomes a key frame");
  check(spaced >= 18 && spaced <= 22, "with spacing they leave about one transit time apart");
  // 30 kB each at 600 kbps: spaced key frames fit the link, unspaced ones need 4x it.
  check(spaced * 30000 * 8 / 10 <= 600000, "spaced key frames fit in the stream's bitrate");

  if (failures) {
    std::printf("%d check(s) failed\n", failures);
    return 1;
  }
  std::printf("idr spacing checks passed\n");
  return 0;
}
