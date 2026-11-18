// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#ifdef _WIN32
#include <winsock2.h>
#include <windows.h>
#include <mmdeviceapi.h>
#include "platform/windows/PolicyConfig.h"
#include <atomic>
#include <chrono>
#include <string>
#include <thread>

namespace microphone {
  // Windows keeps one recording device per role (general, multimedia,
  // communications) and hands it to every application that does not name one.
  // A streaming host carries other virtual capture endpoints (the loopback
  // cable, Steam's streaming microphone), and Windows may rank one of them above
  // the microphone that carries the client's voice: applications then record
  // silence until their user picks the right device by hand. Each time the
  // client's microphone comes up, the configured capture endpoint is made the
  // default for the three roles. A choice made on the PC afterwards stands until
  // the microphone comes up again. PreferCaptureEndpoint=0 (DWORD) beside the
  // endpoint identifiers in the registry switches this off.
  class capture_preference {
    inline static std::atomic<bool> running {false};
    static constexpr const wchar_t *settings=L"SOFTWARE\\Vibeshine\\Microphone";
    template<class T> static void release(T *&value) { if(value) { value->Release(); value=nullptr; } }
    static std::wstring configured_id() {
      wchar_t id[512] {};
      DWORD bytes=sizeof(id)-sizeof(wchar_t);
      if(RegGetValueW(HKEY_LOCAL_MACHINE,settings,L"CaptureEndpointId",RRF_RT_REG_SZ,nullptr,id,&bytes)!=ERROR_SUCCESS) return {};
      return id;
    }
    static bool wanted() {
      DWORD value=1, bytes=sizeof(value);
      if(RegGetValueW(HKEY_LOCAL_MACHINE,settings,L"PreferCaptureEndpoint",RRF_RT_REG_DWORD,nullptr,&value,&bytes)!=ERROR_SUCCESS) return true;
      return value!=0;
    }
    static bool leads(IMMDeviceEnumerator *enumerator,const std::wstring &id,ERole role) {
      IMMDevice *current=nullptr;
      LPWSTR current_id=nullptr;
      bool same=false;
      if(SUCCEEDED(enumerator->GetDefaultAudioEndpoint(eCapture,role,&current)) && SUCCEEDED(current->GetId(&current_id))) {
        same=_wcsicmp(current_id,id.c_str())==0;
      }
      if(current_id) CoTaskMemFree(current_id);
      release(current);
      return same;
    }
    // True once the endpoint is the recording device of every role. False while
    // it is not there yet (a driver that is still starting) or Windows refuses.
    static bool apply(const std::wstring &id) {
      IMMDeviceEnumerator *enumerator=nullptr;
      IMMDevice *device=nullptr;
      IPolicyConfig *policy=nullptr;
      DWORD state=0;
      bool done=false;
      if(SUCCEEDED(CoCreateInstance(__uuidof(MMDeviceEnumerator),nullptr,CLSCTX_ALL,IID_PPV_ARGS(&enumerator))) &&
         SUCCEEDED(enumerator->GetDevice(id.c_str(),&device)) &&
         SUCCEEDED(device->GetState(&state)) && state==DEVICE_STATE_ACTIVE) {
        done=true;
        for(const auto role : {eConsole,eMultimedia,eCommunications}) {
          if(leads(enumerator,id,role)) continue;
          if(!policy && FAILED(CoCreateInstance(CLSID_CPolicyConfigClient,nullptr,CLSCTX_ALL,IID_IPolicyConfig,reinterpret_cast<void **>(&policy)))) {
            done=false;
            break;
          }
          if(FAILED(policy->SetDefaultEndpoint(id.c_str(),role))) done=false;
        }
      }
      release(policy); release(device); release(enumerator);
      return done;
    }
  public:
    // Called when the client's microphone starts feeding the virtual device.
    // Returns at once: the audio policy calls can take longer than the 10 ms the
    // caller has between two writes of voice.
    static void request() {
      if(running.exchange(true)) return;
      std::thread([] {
        const auto id=configured_id();
        if(!id.empty() && wanted() && SUCCEEDED(CoInitializeEx(nullptr,COINIT_MULTITHREADED))) {
          for(int attempt=0;attempt<20 && !apply(id);++attempt) std::this_thread::sleep_for(std::chrono::milliseconds(500));
          CoUninitialize();
        }
        running.store(false);
      }).detach();
    }
  };
}
#endif
