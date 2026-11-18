// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include "microphone_wire.h"

#include <opus/opus.h>

namespace microphone {
  // Opus decoder for the client's compressed microphone: mono, 48 kHz, 10 ms frames.
  // A frame lost on the way is rebuilt from the redundancy the next frame carries
  // when there is one, and otherwise by letting the decoder extend the voice.
  class opus_voice_decoder final: public voice_decoder {
    OpusDecoder *state = nullptr;

  public:
    opus_voice_decoder() {
      int error = OPUS_OK;
      state = opus_decoder_create(48000, 1, &error);
      if (error != OPUS_OK) {
        state = nullptr;
      }
    }
    ~opus_voice_decoder() override {
      if (state) {
        opus_decoder_destroy(state);
      }
    }
    opus_voice_decoder(const opus_voice_decoder &) = delete;
    opus_voice_decoder &operator=(const opus_voice_decoder &) = delete;

    bool available() const {
      return state != nullptr;
    }
    bool decode(const uint8_t *data, size_t size, int16_t *pcm) override {
      return state && opus_decode(state, data, opus_int32(size), pcm, int(frame_samples), 0) == int(frame_samples);
    }
    bool conceal(const uint8_t *next, size_t next_size, int16_t *pcm) override {
      if (!state) {
        return false;
      }
      if (next && opus_decode(state, next, opus_int32(next_size), pcm, int(frame_samples), 1) == int(frame_samples)) {
        return true;
      }
      return opus_decode(state, nullptr, 0, pcm, int(frame_samples), 0) == int(frame_samples);
    }
    void reset() override {
      if (state) {
        opus_decoder_ctl(state, OPUS_RESET_STATE);
      }
    }
  };
}
