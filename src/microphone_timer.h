// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <chrono>
#include <thread>
#ifdef _WIN32
#include <windows.h>
#include <avrt.h>
#endif

namespace microphone {
  // Audio scheduling must not depend on another process requesting a short
  // system timer period. Sleep(10) may otherwise wake after 15.6 ms.
  class pacer {
#ifdef _WIN32
    HANDLE timer = nullptr, task = nullptr;
#endif
  public:
    pacer() {
#ifdef _WIN32
      DWORD index = 0;
      task = AvSetMmThreadCharacteristicsW(L"Audio",&index);
      timer = CreateWaitableTimerExW(nullptr,nullptr,CREATE_WAITABLE_TIMER_HIGH_RESOLUTION,TIMER_MODIFY_STATE|SYNCHRONIZE);
#endif
    }
    pacer(const pacer &) = delete;
    pacer &operator=(const pacer &) = delete;
    ~pacer() {
#ifdef _WIN32
      if (timer) { CloseHandle(timer); }
      if (task) { AvRevertMmThreadCharacteristics(task); }
#endif
    }
    void wait_until(std::chrono::steady_clock::time_point deadline) {
#ifdef _WIN32
      if (timer) {
        const auto remaining = std::chrono::duration_cast<std::chrono::nanoseconds>(deadline-std::chrono::steady_clock::now()).count()/100;
        if (remaining <= 0) { return; }
        LARGE_INTEGER due; due.QuadPart = -remaining;
        if (SetWaitableTimer(timer,&due,0,nullptr,nullptr,FALSE) && WaitForSingleObject(timer,1000) == WAIT_OBJECT_0) { return; }
      }
#endif
      std::this_thread::sleep_until(deadline);
    }
  };
}
