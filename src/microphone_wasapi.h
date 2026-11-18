// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#ifdef _WIN32
#include <winsock2.h>
#include <windows.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <functiondiscoverykeys_devpkey.h>
#include <atomic>
#include <array>
#include <algorithm>
#include <cstring>
#include <cstdint>
#include <string>

namespace microphone {
  // Only the explicitly configured virtual render endpoint receives microphone
  // samples. Never fall back to the host's default speakers.
  class wasapi_sink {
    inline static std::atomic<wasapi_sink *> owner {nullptr};
    IAudioClient *client = nullptr;
    IAudioRenderClient *render = nullptr;
    UINT32 buffer_frames = 0;
    template<class T> static void release(T *&value) { if(value) { value->Release(); value=nullptr; } }
    static std::wstring configured_id() {
      DWORD bytes=0;
      if(RegGetValueW(HKEY_LOCAL_MACHINE,L"SOFTWARE\\Vibeshine\\Microphone",L"RenderEndpointId",RRF_RT_REG_SZ,nullptr,nullptr,&bytes)!=ERROR_SUCCESS || bytes>65536) return {};
      std::wstring value(bytes/sizeof(wchar_t),L'\0');
      if(RegGetValueW(HKEY_LOCAL_MACHINE,L"SOFTWARE\\Vibeshine\\Microphone",L"RenderEndpointId",RRF_RT_REG_SZ,nullptr,value.data(),&bytes)!=ERROR_SUCCESS) return {};
      while(!value.empty() && !value.back()) value.pop_back();
      return value;
    }
  public:
    ~wasapi_sink() { close(); }
    bool is_open() const { return render!=nullptr; }
    bool busy() const { auto current=owner.load(); return current && current!=this; }
    void close() {
      if(client) { client->Stop(); client->Reset(); }
      release(render); release(client); buffer_frames=0;
      auto expected=this; owner.compare_exchange_strong(expected,nullptr);
    }
    bool open() {
      close();
      wasapi_sink *expected=nullptr;
      if(!owner.compare_exchange_strong(expected,this)) return false;
      IMMDeviceEnumerator *enumerator=nullptr;
      IMMDevice *device=nullptr;
      HRESULT hr=CoCreateInstance(__uuidof(MMDeviceEnumerator),nullptr,CLSCTX_ALL,IID_PPV_ARGS(&enumerator));
      if(SUCCEEDED(hr)) {
        const auto id=configured_id();
        if(id.empty()) hr=HRESULT_FROM_WIN32(ERROR_NOT_FOUND);
        else hr=enumerator->GetDevice(id.c_str(),&device);
      }
      release(enumerator);
      if(SUCCEEDED(hr)) hr=device->Activate(__uuidof(IAudioClient),CLSCTX_ALL,nullptr,reinterpret_cast<void **>(&client));
      release(device);
      // The Windows audio engine performs the explicit PCM/channel conversion
      // to the signed cable's mix format. AMIC always remains 48 kHz mono S16.
      WAVEFORMATEX format {WAVE_FORMAT_PCM,1,48000,96000,2,16,0};
      if(SUCCEEDED(hr)) hr=client->Initialize(AUDCLNT_SHAREMODE_SHARED,AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM|AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,300000,0,&format,nullptr);
      if(SUCCEEDED(hr)) hr=client->GetBufferSize(&buffer_frames);
      if(SUCCEEDED(hr) && buffer_frames<480) hr=E_FAIL;
      if(SUCCEEDED(hr)) hr=client->GetService(IID_PPV_ARGS(&render));
      if(SUCCEEDED(hr)) hr=client->Start();
      if(FAILED(hr)) { close(); return false; }
      return true;
    }
    // Follow the endpoint's audio clock rather than assuming a timer tick
    // always consumes exactly 480 samples. Keep at most 20 ms queued here.
    int needed_frames() {
      UINT32 padding=0;
      if(!client || FAILED(client->GetCurrentPadding(&padding))) { close(); return -1; }
      const UINT32 target=(std::min)(buffer_frames,UINT32(960));
      if(padding>=target || buffer_frames-padding<480) return 0;
      return int((std::min)((buffer_frames-padding)/480,(target-padding+479)/480));
    }
    bool write(const std::array<int16_t,480> &pcm) {
      BYTE *data=nullptr;
      if(!render || FAILED(render->GetBuffer(480,&data))) { close(); return false; }
      std::memcpy(data,pcm.data(),pcm.size()*sizeof(int16_t));
      if(FAILED(render->ReleaseBuffer(480,0))) { close(); return false; }
      return true;
    }
  };
}
#endif
