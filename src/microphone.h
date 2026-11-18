// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <memory>
#include <string>
#include <functional>
#include <cstdint>
#include <cstddef>

namespace microphone {
  class session;
  // The token is returned only through the established launch/resume response.
  std::string token();
  std::shared_ptr<session> attach(const std::string &token, const std::string &address);
  void stop(const std::shared_ptr<session> &session);
  bool receive(const uint8_t *data, size_t size, const std::string &address,
               const std::function<void(const uint8_t *, size_t)> &reply);
}
