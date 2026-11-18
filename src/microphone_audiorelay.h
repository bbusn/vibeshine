// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#ifdef _WIN32
#include <winsock2.h>
#include <windows.h>
#include <array>
#include <atomic>
#include <algorithm>
#include <chrono>
#include <cstdint>

namespace microphone {
  // Interoperability with the unmodified, Microsoft-signed AudioRelay virtual
  // microphone 1.0.2.0. The producer contract is PCM S16LE, 48 kHz, stereo.
  // Bind only the pinned driver package; never install its desktop receiver.
  class audio_relay_sink {
    inline static std::atomic<audio_relay_sink *> owner {nullptr};
    static constexpr DWORD initialize_queue=0x223070, write_pcm=0x223074;
    static constexpr uint32_t bytes_per_second=48000*2*2;
    static constexpr DWORD capacity=bytes_per_second/10;
    bool opened=false;
    uint32_t queued=0;
    bool control(DWORD code,void *input,DWORD length,void *output,DWORD output_length,DWORD &bytes) {
      // The reference driver releases its control handle after every request.
      // Retaining an exclusive handle prevents the capture side from draining.
      HANDLE device=CreateFileW(L"\\\\.\\AudioRelayVirtualMicDeviceLink",0,0,nullptr,OPEN_EXISTING,FILE_ATTRIBUTE_SYSTEM,nullptr);
      if(device==INVALID_HANDLE_VALUE)return false;
      const bool ok=DeviceIoControl(device,code,input,length,output,output_length,&bytes,nullptr)!=FALSE;
      CloseHandle(device);return ok;
    }
    bool reset_queue() {
      DWORD bytes=0,value=capacity;
      queued=0;
      return control(initialize_queue,&value,sizeof(value),nullptr,0,bytes);
    }
  public:
    ~audio_relay_sink() {close();}
    bool is_open() const {return opened;}
    uint32_t queued_bytes() const {return queued;}
    bool busy() const {auto current=owner.load();return current && current!=this;}
    void close() {
      if(is_open()) {reset_queue();opened=false;}
      auto expected=this;owner.compare_exchange_strong(expected,nullptr);
    }
    bool open() {
      close();audio_relay_sink *expected=nullptr;
      if(!owner.compare_exchange_strong(expected,this))return false;
      opened=reset_queue();
      if(!opened) {close();return false;}
      return true;
    }
    int needed_frames() {
      if(!is_open())return -1;
      std::array<DWORD,2> result{};DWORD bytes=0;
      // A zero-length write queries the real queue without adding samples.
      // Wall-clock estimates drift from the capture consumer's pull clock.
      if(!control(write_pcm,nullptr,0,result.data(),DWORD(sizeof(result)),bytes)||bytes!=sizeof(result)) {close();return -1;}
      queued=result[1];
      // The driver's capture pull and Windows shared engine wake in bursts.
      // Keep 50 ms so a normal 20-30 ms scheduler delay cannot cut a syllable.
      constexpr uint32_t target=480*2*2*5;
      return queued>=target?0:int((target-queued+1919)/1920);
    }
    bool write(const std::array<int16_t,480> &mono) {
      std::array<int16_t,960> stereo{};
      for(size_t i=0;i<mono.size();++i)stereo[2*i]=stereo[2*i+1]=mono[i];
      std::array<DWORD,2> result{};DWORD bytes=0;
      if(!control(write_pcm,stereo.data(),DWORD(sizeof(stereo)),result.data(),DWORD(sizeof(result)),bytes)||bytes!=sizeof(result)) {close();return false;}
      queued=result[1];
      // An unopened or stalled capture consumer must not retain old speech.
      if(queued>bytes_per_second*80/1000 && !reset_queue()) {close();return false;}
      return true;
    }
  };
}
#endif
