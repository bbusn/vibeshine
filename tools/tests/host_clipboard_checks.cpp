// SPDX-License-Identifier: GPL-3.0-or-later
#include <windows.h>
#include <atomic>
#include <fstream>
#include <iostream>
#include <thread>
#include <nlohmann/json.hpp>

namespace trace {
  nlohmann::json calls = nlohmann::json::array();
  bool legacy_access = false;
  HDESK open_desktop(DWORD flags, BOOL inherit, ACCESS_MASK access) {
    SetLastError(0);
    if (legacy_access) access &= ~DESKTOP_JOURNALPLAYBACK;
    auto desktop = OpenInputDesktop(flags, inherit, access);
    calls.push_back({{"api", "OpenInputDesktop"}, {"ok", desktop != nullptr}, {"error", GetLastError()}});
    return desktop;
  }
  BOOL set_desktop(HDESK desktop) {
    SetLastError(0);
    auto ok = SetThreadDesktop(desktop);
    calls.push_back({{"api", "SetThreadDesktop"}, {"ok", ok != FALSE}, {"error", GetLastError()}});
    return ok;
  }
  UINT send_input(UINT count, LPINPUT input, int size) {
    SetLastError(0);
    auto sent = SendInput(count, input, size);
    calls.push_back({{"api", "SendInput"}, {"sent", sent}, {"error", GetLastError()}});
    return sent;
  }
}
#define OpenInputDesktop trace::open_desktop
#define SetThreadDesktop trace::set_desktop
#define SendInput trace::send_input
#include "../../src/host_clipboard.h"
#undef OpenInputDesktop
#undef SetThreadDesktop
#undef SendInput

host_clipboard::result copy_with_messages(HWND window) {
  std::atomic_bool done = false;
  host_clipboard::result answer;
  std::thread worker([&] {
    answer = host_clipboard::copy_selection();
    done = true;
    PostMessageW(window, WM_NULL, 0, 0);
  });
  while (!done) {
    MSG message;
    while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
      TranslateMessage(&message);
      DispatchMessageW(&message);
    }
    Sleep(5);
  }
  worker.join();
  return answer;
}

int main(int argc, char **argv) {
  if (argc < 2) return 2;
  nlohmann::json report;
  DWORD session = 0;
  ProcessIdToSessionId(GetCurrentProcessId(), &session);
  report["session"] = session;
  report["consoleSession"] = WTSGetActiveConsoleSessionId();
  wchar_t station[256]{};
  DWORD returned = 0;
  GetUserObjectInformationW(GetProcessWindowStation(), UOI_NAME, station, sizeof(station), &returned);
  report["windowStation"] = std::string(station, station + wcslen(station));
  HWND window = CreateWindowExW(WS_EX_TOPMOST, L"STATIC", L"Moonlight Clipboard Lab",
                               WS_OVERLAPPEDWINDOW | WS_VISIBLE, 40, 40, 720, 300,
                               nullptr, nullptr, nullptr, nullptr);
  HWND edit = CreateWindowExW(0, L"EDIT", L"Moonlight clipboard \u00e9t\u00e9 \u2014 \u4e2d\u6587 \U0001f319\r\nsecond line",
                             WS_CHILD | WS_VISIBLE | ES_MULTILINE, 10, 10, 660, 220,
                             window, nullptr, nullptr, nullptr);
  ShowWindow(window, SW_SHOW);
  SetForegroundWindow(window);
  SetFocus(edit);
  SendMessageW(edit, EM_SETSEL, 0, -1);
  report["foregroundReady"] = GetForegroundWindow() == window;
  if (argc == 3 && std::string(argv[2]) == "--fixture") {
    std::ofstream(argv[1]) << report.dump(2);
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::minutes(10);
    while (std::chrono::steady_clock::now() < deadline) {
      MSG message;
      while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
        if (message.message == WM_QUIT) return 0;
        TranslateMessage(&message);
        DispatchMessageW(&message);
      }
      Sleep(5);
    }
    DestroyWindow(window);
    return 0;
  }

  trace::legacy_access = true;
  auto denied = copy_with_messages(window);
  report["legacy"] = {{"status", denied.status}, {"calls", trace::calls}};
  trace::legacy_access = false;
  trace::calls.clear();
  auto answer = copy_with_messages(window);
  report["unicode"] = {{"status", answer.status}, {"text", answer.text}, {"calls", trace::calls}};
  bool passed = report["foregroundReady"] && denied.status == 503 && answer.status == 200 &&
    answer.text == "Moonlight clipboard \xc3\xa9t\xc3\xa9 \xe2\x80\x94 \xe4\xb8\xad\xe6\x96\x87 \xf0\x9f\x8c\x99\r\nsecond line";

  // Ctrl+C without a selection must never export the previous Unicode clipboard.
  SendMessageW(edit, EM_SETSEL, 0, 0);
  auto empty = copy_with_messages(window);
  report["noSelection"] = {{"status", empty.status}, {"empty", empty.text.empty()}};
  passed &= empty.status == 204 && empty.text.empty();

  // Keep oversized text below the edit control's limit but above the Binder guard.
  SendMessageW(edit, EM_SETLIMITTEXT, 200000, 0);
  std::wstring large(140000, L'x');
  SetWindowTextW(edit, large.c_str());
  SendMessageW(edit, EM_SETSEL, 0, -1);
  auto oversized = copy_with_messages(window);
  report["oversized"] = {{"status", oversized.status}, {"empty", oversized.text.empty()}};
  passed &= oversized.status == 413 && oversized.text.empty();

  INPUT control{};
  control.type = INPUT_KEYBOARD;
  control.ki.wVk = VK_CONTROL;
  const auto pressed = SendInput(1, &control, sizeof(INPUT));
  auto held = copy_with_messages(window);
  control.ki.dwFlags = KEYEVENTF_KEYUP;
  SendInput(1, &control, sizeof(INPUT));
  report["heldModifier"] = {{"status", held.status}, {"pressed", pressed}};
  passed &= pressed == 1 && held.status == 409 && held.text.empty();
  report["passed"] = passed;
  DestroyWindow(window);
  std::ofstream(argv[1]) << report.dump(2);
  return report["passed"].get<bool>() ? 0 : 1;
}
