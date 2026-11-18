/**
 * @file src/video_quality_cap.h
 * @brief A floor under the quantiser: stop spending bits once the picture stops improving.
 *
 * A constant-bitrate encoder given more bits than the content needs spends them
 * anyway, on detail nobody can see. A quantiser floor leaves those bits unsent:
 * easy content (a desktop, a menu, a slow scene) costs a fraction of the budget,
 * and hard content, which never reaches the floor, is untouched. The bitrate
 * stays the ceiling it always was.
 */
#pragma once

namespace video::quality_cap {
  constexpr int highest_level = 3;

  /**
   * @brief Quantiser floor of a cap level.
   * @param level 0 none, 1 light, 2 medium, 3 strong.
   * @param video_format 0 H.264, 1 HEVC. Other codecs use another scale: no floor.
   * @return The floor on the 0-51 scale, 0 for none. The HEVC floors are the ones measured on NVENC
   *         (docs/economie-debit-fr.md); the H.264 ones sit one step lower, as its scale does.
   */
  constexpr int min_qp(int level, int video_format) {
    if (level <= 0 || video_format < 0 || video_format > 1) {
      return 0;
    }
    constexpr int h264[] {0, 20, 23, 26};
    constexpr int hevc[] {0, 21, 24, 27};
    const int index = level > highest_level ? highest_level : level;
    return video_format == 0 ? h264[index] : hevc[index];
  }
}  // namespace video::quality_cap
