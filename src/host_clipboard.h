// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#ifdef _WIN32
#include <windows.h>
#include <wtsapi32.h>
#include <chrono>
#include <mutex>
#include <string>
#include <thread>

namespace host_clipboard {
struct result { int status=503; std::string text; };

// Explicit selection copying only: never return an unchanged, pre-existing clipboard.
inline result copy_selection() {
  static std::mutex copying;
  std::unique_lock lock(copying,std::try_to_lock);
  if(!lock.owns_lock()) return {409,{}};
  result answer;
  std::thread worker([&] {
    DWORD session=0;
    if(!ProcessIdToSessionId(GetCurrentProcessId(),&session) || session!=WTSGetActiveConsoleSessionId()) return;
    HDESK previous=GetThreadDesktop(GetCurrentThreadId());
    // SendInput also requires JOURNALPLAYBACK on the bound desktop handle.
    // Without it, binding succeeds but Ctrl+C fails with ERROR_ACCESS_DENIED.
    HDESK desktop=OpenInputDesktop(0,FALSE,DESKTOP_READOBJECTS|DESKTOP_WRITEOBJECTS|DESKTOP_SWITCHDESKTOP|DESKTOP_JOURNALPLAYBACK);
    if(!desktop) return;
    struct desktop_guard {
      HDESK previous,desktop;
      ~desktop_guard(){SetThreadDesktop(previous);CloseDesktop(desktop);}
    } guard{previous,desktop};
    wchar_t name[256]{};DWORD size=0;
    // A secure desktop is never a clipboard source.
    if(!GetUserObjectInformationW(desktop,UOI_NAME,name,sizeof(name),&size) || _wcsicmp(name,L"Default") || !SetThreadDesktop(desktop)) return;
    using clock=std::chrono::steady_clock;
    auto modifiers=[] {
      constexpr int keys[]={VK_CONTROL,VK_SHIFT,VK_MENU,VK_LWIN,VK_RWIN,'C'};
      for(int key:keys)
        if(GetAsyncKeyState(key)&0x8000) return true;
      return false;
    };
    auto deadline=clock::now()+std::chrono::milliseconds(700);
    while(modifiers() && clock::now()<deadline) std::this_thread::sleep_for(std::chrono::milliseconds(10));
    if(modifiers()) {answer.status=409;return;}
    const HWND foreground=GetForegroundWindow();
    if(!foreground) return;
    const DWORD before=GetClipboardSequenceNumber();
    INPUT keys[4]{};
    for(auto &key:keys) key.type=INPUT_KEYBOARD;
    keys[0].ki.wVk=VK_CONTROL;keys[1].ki.wVk='C';
    keys[2].ki.wVk='C';keys[2].ki.dwFlags=KEYEVENTF_KEYUP;
    keys[3].ki.wVk=VK_CONTROL;keys[3].ki.dwFlags=KEYEVENTF_KEYUP;
    const UINT sent=SendInput(4,keys,sizeof(INPUT));
    if(sent!=4) {
      // A partial injection must not leave our Ctrl/C keys pressed.
      if(sent) SendInput(2,keys+2,sizeof(INPUT));
      return;
    }
    deadline=clock::now()+std::chrono::seconds(3);
    while(clock::now()<deadline) {
      if(GetForegroundWindow()!=foreground) {answer.status=409;return;}
      if(GetClipboardSequenceNumber()!=before && OpenClipboard(nullptr)) {
        struct clipboard_guard {~clipboard_guard(){CloseClipboard();}} clipboard;
        if(!IsClipboardFormatAvailable(CF_UNICODETEXT)) {answer.status=204;return;}
        HANDLE data=GetClipboardData(CF_UNICODETEXT);
        if(data) {
          const SIZE_T bytes=GlobalSize(data);
          // Leave room below Android's Binder transaction limit for the ClipData parcel.
          if(bytes>256*1024) {answer.status=413;return;}
          const auto text=static_cast<const wchar_t*>(GlobalLock(data));
          if(text) {
            struct memory_guard {HANDLE data;~memory_guard(){GlobalUnlock(data);}} memory{data};
            const size_t count=wcsnlen(text,bytes/sizeof(wchar_t));
            if(count==bytes/sizeof(wchar_t)) return;
            if(!count) {answer.status=204;return;}
            const int length=WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,text,static_cast<int>(count),nullptr,0,nullptr,nullptr);
            if(length<=0) return;
            answer.text.resize(length);
            if(!WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,text,static_cast<int>(count),answer.text.data(),length,nullptr,nullptr)) return;
            if(GetForegroundWindow()!=foreground) {answer.text.clear();answer.status=409;return;}
            answer.status=200;return;
          }
        }
      }
      std::this_thread::sleep_for(std::chrono::milliseconds(20));
    }
    answer.status=204;
  });
  worker.join();
  return answer;
}
}
#endif
