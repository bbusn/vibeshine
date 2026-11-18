/**
 * @file src/video_resolution_scaler.h
 * @brief Chooses the size the encoder works at from how hard it has to quantise.
 *
 * At a given bitrate there is a picture size past which the encoder spends its
 * bits on more pixels than it can describe, and blocking and smearing take over.
 * Which size that is depends on the content, so it cannot be read from the
 * bitrate alone; the quantiser the rate controller ends up at is the usual
 * witness (WebRTC's quality scaler and the resolution ladders of cloud gaming
 * services work the same way).
 *
 * The quantiser is only evidence while the encoder is actually using its
 * budget. A screen that barely changes produces frames far smaller than the
 * budget whatever quantiser the rate controller reports for them (x264 leaves
 * it high for a long time on a still picture): such a stream has bits to spare,
 * and it is the one that should get its full size back, since text left
 * blurred because nothing moves any more is the worst outcome.
 *
 * The client's negotiated size never changes: it remains the size of its picture
 * and the frame of reference of its pointer. Only the encoded size moves below
 * it, and the client's decoder stretches what it receives.
 *
 * A change of size costs a key frame and an encoder rebuild, so the scaler is
 * deliberately slow to move and remembers when moving up did not hold.
 *
 * No OS, encoder or network calls: fed with frames, returns decisions.
 */
#pragma once

#include <algorithm>
#include <array>
#include <chrono>
#include <cstddef>
#include <cstdint>
#include <optional>

namespace video::scaling {
  using steady_clock = std::chrono::steady_clock;

  struct thresholds_t {
    int low;  ///< Below this average quantiser there are bits to spare for more pixels.
    int high;  ///< Above it the picture is breaking up and fewer pixels would look better.
  };

  /// H.264 and HEVC share the 0-51 scale. See docs/economie-debit-fr.md for how these were chosen.
  constexpr thresholds_t default_thresholds {30, 40};

  /// Encoded size as a percentage of each negotiated dimension, largest first.
  constexpr std::array<int, 4> steps {100, 75, 60, 50};

  /// Dimension of one encoded side: even, and never below what a decoder accepts.
  constexpr int scaled_dimension(int negotiated, int percent) {
    const int scaled = (negotiated * percent + 50) / 100;
    return std::max(64, scaled & ~1);
  }

  class scaler_t {
  public:
    /**
     * @param enabled Off keeps the negotiated size for the whole session.
     * @param minimum_height Sizes whose height would fall under this are not used.
     */
    void reset(bool enabled, thresholds_t thresholds, int negotiated_height, int minimum_height = 480) {
      enabled_ = enabled;
      thresholds_ = thresholds;
      last_step_ = 0;
      for (std::size_t i = 0; i < steps.size(); ++i) {
        if (scaled_dimension(negotiated_height, steps[i]) >= minimum_height) {
          last_step_ = i;
        }
      }
      step_ = 0;
      up_wait_ = base_up_wait;
      started_ = false;
    }

    int percent() const {
      return steps[step_];
    }

    bool enabled() const {
      return enabled_;
    }

    /// What the last completed window measured, for the log.
    struct window_t {
      double average_qp = 0;
      int frames = 0;
      int budget_used_percent = 0;
      std::uint64_t number = 0;
    };

    window_t last_window() const {
      return last_window_;
    }

    /// The bitrate changed: what was measured before says nothing about what follows.
    void on_bitrate_change(steady_clock::time_point now) {
      starved_windows_ = spare_windows_ = 0;
      restart_window(now + settle);
    }

    /**
     * @brief Account for one encoded frame.
     * @param average_qp Average quantiser of the frame, negative when the encoder does not tell.
     * @param key_frame Key frames are quantised on their own terms and are left out.
     * @param frame_bytes Encoded size of the frame.
     * @param budget_bytes What the bitrate allows a frame on average (bitrate / frame rate).
     * @return The new percentage when the encoded size should change now.
     */
    std::optional<int> on_frame(steady_clock::time_point now, int average_qp, bool key_frame, std::size_t frame_bytes, std::size_t budget_bytes) {
      if (!enabled_ || last_step_ == 0) {
        return std::nullopt;
      }
      if (!started_) {
        started_ = true;
        changed_at_ = now;
        restart_window(now + settle);
      }
      if (average_qp < 0 || key_frame || now < window_start_) {
        return std::nullopt;
      }
      qp_sum_ += static_cast<std::uint64_t>(average_qp);
      bytes_sum_ += frame_bytes;
      ++frames_;
      if (now - window_start_ < window) {
        return std::nullopt;
      }

      const bool busy = frames_ >= minimum_frames;
      const double average = static_cast<double>(qp_sum_) / frames_;
      // Share of its budget the encoder used over the window's frames.
      const double used = budget_bytes ? static_cast<double>(bytes_sum_) / (static_cast<double>(frames_) * static_cast<double>(budget_bytes)) : 1.0;
      last_window_ = {average, frames_, static_cast<int>(std::min(used, 9.99) * 100), ++windows_};
      restart_window(now);

      // Having stayed up long enough, an earlier failed attempt is forgotten.
      if (now - changed_at_ >= forgive_after) {
        up_wait_ = base_up_wait;
      }

      // Starved: a busy window, quantised coarsely, by an encoder that used its budget.
      // A handful of frames, or frames well under the budget, are not that, whatever
      // quantiser comes with them.
      const bool starved = busy && average > thresholds_.high && used >= starved_budget_share;
      // Bits to spare: a fine quantiser, or frames far under the budget.
      const bool spare = !starved && (average < thresholds_.low || used < spare_budget_share);

      if (starved) {
        spare_windows_ = 0;
        if (++starved_windows_ >= windows_before_down && step_ < last_step_ && now - changed_at_ >= down_wait) {
          // Coming straight back down means the step up was a mistake: wait longer before the next one.
          if (last_move_was_up_ && now - changed_at_ < bounce_within) {
            up_wait_ = std::min<steady_clock::duration>(up_wait_ * 2, max_up_wait);
          }
          return move(now, step_ + 1, false);
        }
      } else if (spare) {
        starved_windows_ = 0;
        if (++spare_windows_ >= windows_before_up && step_ > 0 && now - changed_at_ >= up_wait_) {
          return move(now, step_ - 1, true);
        }
      } else {
        starved_windows_ = spare_windows_ = 0;
      }
      return std::nullopt;
    }

    static constexpr auto window = std::chrono::seconds(1);
    static constexpr auto settle = std::chrono::milliseconds(700);
    static constexpr int minimum_frames = 20;
    static constexpr int windows_before_down = 2;
    static constexpr int windows_before_up = 3;
    static constexpr double starved_budget_share = 0.5;
    static constexpr double spare_budget_share = 0.25;
    static constexpr auto down_wait = std::chrono::seconds(3);
    static constexpr auto base_up_wait = std::chrono::seconds(8);
    static constexpr auto max_up_wait = std::chrono::seconds(128);
    static constexpr auto bounce_within = std::chrono::seconds(15);
    static constexpr auto forgive_after = std::chrono::seconds(90);

  private:
    std::optional<int> move(steady_clock::time_point now, std::size_t step, bool up) {
      step_ = step;
      last_move_was_up_ = up;
      changed_at_ = now;
      starved_windows_ = spare_windows_ = 0;
      restart_window(now + settle);
      return steps[step_];
    }

    void restart_window(steady_clock::time_point start) {
      window_start_ = start;
      qp_sum_ = 0;
      bytes_sum_ = 0;
      frames_ = 0;
    }

    window_t last_window_ {};
    std::uint64_t windows_ = 0;
    bool enabled_ = false;
    bool started_ = false;
    bool last_move_was_up_ = false;
    thresholds_t thresholds_ = default_thresholds;
    std::size_t step_ = 0;
    std::size_t last_step_ = 0;
    int starved_windows_ = 0;
    int spare_windows_ = 0;
    std::uint64_t qp_sum_ = 0;
    std::uint64_t bytes_sum_ = 0;
    int frames_ = 0;
    steady_clock::time_point window_start_ {};
    steady_clock::time_point changed_at_ {};
    steady_clock::duration up_wait_ = base_up_wait;
  };
}  // namespace video::scaling
