// SPDX-License-Identifier: GPL-3.0-or-later
// Contracts of the encoded-size scaler: when it moves, how slowly, and what it ignores.
#include "src/video_resolution_scaler.h"

#include <iostream>
#include <stdexcept>
#include <vector>

using namespace std::chrono_literals;
using video::scaling::steady_clock;
using video::scaling::scaler_t;

static int assertions = 0;
static void require(bool condition, const char *message) {
  ++assertions;
  if (!condition) {
    throw std::runtime_error(message);
  }
}

struct change_t {
  double at_seconds;
  int percent;
};

// Feeds `seconds` of frames at `fps`, all with the same quantiser, and reports the moves.
struct stream_t {
  scaler_t scaler;
  steady_clock::time_point now {} ;
  steady_clock::time_point origin {};
  std::vector<change_t> changes;

  stream_t(bool enabled, int height) {
    now = origin = steady_clock::time_point {} + 1000s;
    scaler.reset(enabled, video::scaling::default_thresholds, height);
  }
  // `fill` is the share of the per-frame budget each frame uses: 1 for a busy
  // picture, a small fraction for a screen that barely changes.
  void run(double seconds, int fps, int qp, int key_frame_every = 0, double fill = 1.0) {
    const std::size_t budget = 2000;
    const auto frames = static_cast<int>(seconds * fps);
    for (int i = 0; i < frames; ++i) {
      now += std::chrono::microseconds(1000000 / fps);
      const bool key = key_frame_every && i % key_frame_every == 0;
      // A key frame is quantised far more finely than its neighbours.
      if (auto moved = scaler.on_frame(now, key ? 10 : qp, key, static_cast<std::size_t>(budget * fill), budget)) {
        changes.push_back({std::chrono::duration<double>(now - origin).count(), *moved});
      }
    }
  }
};

int main() {
  try {
    using video::scaling::scaled_dimension;
    require(scaled_dimension(2560, 75) == 1920 && scaled_dimension(1600, 75) == 1200, "three quarters of 2560x1600");
    require(scaled_dimension(1080, 60) == 648 && scaled_dimension(1080, 50) == 540, "sizes stay even");
    require(scaled_dimension(1366, 75) % 2 == 0 && scaled_dimension(100, 50) == 64, "odd and tiny sizes");

    {
      stream_t off(false, 1600);
      off.run(60, 90, 45);
      require(off.changes.empty() && off.scaler.percent() == 100, "disabled: the negotiated size is kept");
    }
    {
      stream_t healthy(true, 1600);
      healthy.run(120, 90, 31);
      require(healthy.changes.empty(), "a quantiser between the thresholds moves nothing");
      healthy.run(120, 90, 20);
      require(healthy.changes.empty() && healthy.scaler.percent() == 100, "nothing above the negotiated size");
    }
    {
      // Starved: down one step at a time, never in the first seconds, never past the last step.
      stream_t starved(true, 1600);
      starved.run(60, 90, 42);
      require(starved.changes.size() == 3, "a starved stream walks down every step");
      require(starved.changes[0].percent == 75 && starved.changes[1].percent == 60 && starved.changes[2].percent == 50, "one step at a time");
      require(starved.changes[0].at_seconds >= 2.5 && starved.changes[0].at_seconds <= 4.5, "first step after a few seconds of evidence");
      for (std::size_t i = 1; i < starved.changes.size(); ++i) {
        require(starved.changes[i].at_seconds - starved.changes[i - 1].at_seconds >= 3.0, "steps down are spaced");
      }
      starved.run(60, 90, 48);
      require(starved.changes.size() == 3 && starved.scaler.percent() == 50, "the smallest size is a floor");

      // Bits to spare again: back up, slowly.
      const auto before = starved.changes.back().at_seconds;
      starved.run(40, 90, 22);
      require(starved.changes.size() == 6 && starved.scaler.percent() == 100, "a stream with bits to spare walks back up");
      require(starved.changes[3].percent == 60 && starved.changes[3].at_seconds - before >= 8.0, "steps up wait longer than steps down");
      require(starved.changes[4].at_seconds - starved.changes[3].at_seconds >= 8.0, "each step up waits");
    }
    {
      // A step up that does not hold makes the next one wait twice as long.
      stream_t bouncing(true, 1600);
      bouncing.run(5, 90, 42);
      require(bouncing.scaler.percent() == 75, "starts by stepping down once");
      bouncing.run(12, 90, 22);
      require(bouncing.scaler.percent() == 100, "steps up when there are bits to spare");
      const auto up_at = bouncing.changes.back().at_seconds;
      bouncing.run(4, 90, 42);
      require(bouncing.scaler.percent() == 75, "comes back down when the larger size starves");
      const auto down_at = bouncing.changes.back().at_seconds;
      require(down_at - up_at < 15.0, "the bounce is quick");
      bouncing.run(12, 90, 22);
      require(bouncing.scaler.percent() == 75, "after a bounce the first wait is not enough");
      bouncing.run(7, 90, 22);
      require(bouncing.scaler.percent() == 100, "after a bounce the doubled wait is");
      require(bouncing.changes.back().at_seconds - down_at >= 16.0, "the wait doubled");
    }
    {
      // A screen that barely changes sends a few frames per second: never evidence of starvation.
      stream_t idle(true, 1600);
      idle.run(120, 10, 45);
      require(idle.changes.empty(), "a few coarse frames per window do not shrink the picture");
      // But once shrunk, a screen that went still must get its full size back: its
      // few repeated frames are finely quantised.
      stream_t settled(true, 1600);
      settled.run(8, 90, 42);
      require(settled.scaler.percent() < 100, "starved while it moved");
      const auto shrunk_at = settled.changes.back().at_seconds;
      settled.run(60, 20, 18);
      require(settled.scaler.percent() == 100, "a still screen returns to its full size");
      require(settled.changes[settled.changes.size() - (settled.changes.size() > 2 ? 2 : 1)].at_seconds - shrunk_at >= 8.0 ||
                settled.changes.back().at_seconds - shrunk_at >= 8.0,
              "and takes its time doing so");
      // A slow stream whose frames still fill their budget has nothing to spare: it stays where it is.
      stream_t stuck(true, 1600);
      stuck.run(8, 90, 42);
      const auto stuck_percent = stuck.scaler.percent();
      stuck.run(60, 10, 33);
      require(stuck.scaler.percent() == stuck_percent, "a slow stream without bits to spare keeps its size");
    }
    {
      // The software encoder leaves a coarse quantiser on a still picture for a long
      // time, while its frames shrink to a fraction of the budget (measured in the
      // lab: 45 to 55 on 80-byte frames). Frame size is then the evidence.
      stream_t software(true, 1600);
      software.run(8, 90, 48);
      require(software.scaler.percent() < 100, "starved while it moved");
      software.run(40, 19, 48, 0, 0.1);
      require(software.scaler.percent() == 100, "small frames give a still screen its size back whatever their quantiser");
      // And the same frames at a higher repeat rate are not starvation either.
      stream_t repeating(true, 1600);
      repeating.run(120, 30, 48, 0, 0.1);
      require(repeating.changes.empty(), "coarse but tiny frames do not shrink the picture");
      // A busy stream that fills half its budget or more at a coarse quantiser is starved.
      stream_t half(true, 1600);
      half.run(10, 90, 46, 0, 0.6);
      require(half.scaler.percent() < 100, "a coarse quantiser with the budget in use shrinks the picture");
    }
    {
      // Key frames and frames without a quantiser are left out of the average.
      stream_t keyed(true, 1600);
      keyed.run(30, 90, 42, 3);
      require(!keyed.changes.empty(), "frequent key frames do not hide starvation");
      stream_t blind(true, 1600);
      blind.run(60, 90, -1);
      require(blind.changes.empty(), "an encoder that reports no quantiser moves nothing");
    }
    {
      // A size is never chosen below the minimum height.
      stream_t small(true, 720);
      small.run(120, 60, 45);
      require(small.scaler.percent() == 75, "720p stops at 540 lines");
      stream_t tiny(true, 480);
      tiny.run(120, 60, 45);
      require(tiny.changes.empty(), "480p has nowhere to go");
    }
    {
      // A bitrate change discards what was measured before it.
      stream_t adapting(true, 1600);
      for (int i = 0; i < 40; ++i) {
        adapting.run(1.5, 90, 42);
        adapting.scaler.on_bitrate_change(adapting.now);
      }
      require(adapting.changes.empty(), "evidence does not straddle a bitrate change");
    }
    std::cout << "PASS: " << assertions << " assertions; thresholds, pacing of moves, bounce memory, idle and key frames, floors.\n";
    return 0;
  } catch (const std::exception &error) {
    std::cerr << "FAIL: " << error.what() << "\n";
    return 1;
  }
}
