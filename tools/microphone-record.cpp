// SPDX-License-Identifier: GPL-3.0-or-later
// Capture the configured endpoint through shared WASAPI.
#define UNICODE
#define _UNICODE
#include <windows.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <ks.h>
#include <ksmedia.h>
#include <wrl/client.h>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <thread>
#include <vector>
#include <string>
using Microsoft::WRL::ComPtr;
static void check(HRESULT hr,const char *what){if(FAILED(hr)){std::cerr<<what<<" HRESULT="<<std::hex<<static_cast<unsigned long>(hr)<<'\n';throw std::runtime_error(what);}}
static void record_endpoint(const char *path,unsigned seconds){
  if(!seconds || seconds>180)throw std::runtime_error("Recording duration must be 1..180 seconds");
  check(CoInitializeEx(nullptr,COINIT_MULTITHREADED),"COM");
  wchar_t id[4096]{};DWORD bytes=sizeof(id);
  if(RegGetValueW(HKEY_LOCAL_MACHINE,L"SOFTWARE\\Vibeshine\\Microphone",L"CaptureEndpointId",RRF_RT_REG_SZ,nullptr,id,&bytes)!=ERROR_SUCCESS)throw std::runtime_error("Configured microphone endpoint missing");
  ComPtr<IMMDeviceEnumerator> enumerator;ComPtr<IMMDevice> endpoint;ComPtr<IAudioClient> client;ComPtr<IAudioCaptureClient> capture;
  check(CoCreateInstance(__uuidof(MMDeviceEnumerator),nullptr,CLSCTX_ALL,IID_PPV_ARGS(&enumerator)),"Enumerator");
  check(enumerator->GetDevice(id,&endpoint),"Configured endpoint");
  check(endpoint->Activate(__uuidof(IAudioClient),CLSCTX_ALL,nullptr,reinterpret_cast<void **>(client.GetAddressOf())),"Capture client");
  WAVEFORMATEX *mix=nullptr;check(client->GetMixFormat(&mix),"Capture format");
  const bool floating=mix->wFormatTag==WAVE_FORMAT_IEEE_FLOAT || (mix->wFormatTag==WAVE_FORMAT_EXTENSIBLE && reinterpret_cast<WAVEFORMATEXTENSIBLE *>(mix)->SubFormat==KSDATAFORMAT_SUBTYPE_IEEE_FLOAT);
  const bool integer=mix->wFormatTag==WAVE_FORMAT_PCM || (mix->wFormatTag==WAVE_FORMAT_EXTENSIBLE && reinterpret_cast<WAVEFORMATEXTENSIBLE *>(mix)->SubFormat==KSDATAFORMAT_SUBTYPE_PCM);
  const unsigned channels=mix->nChannels,bits=mix->wBitsPerSample,block=mix->nBlockAlign;
  if(mix->nSamplesPerSec!=48000 || !channels || channels>2 || !((floating&&bits==32)||(integer&&bits==16)))throw std::runtime_error("Unexpected native capture format");
  check(client->Initialize(AUDCLNT_SHAREMODE_SHARED,0,1000000,0,mix,nullptr),"Shared capture initialize");CoTaskMemFree(mix);
  check(client->GetService(IID_PPV_ARGS(&capture)),"Capture service");check(client->Start(),"Capture start");
  std::cout<<"Recording configured microphone: native 48000 Hz channels="<<channels<<" bits="<<bits<<" float="<<floating<<"; output mono PCM16"<<std::endl;
  std::vector<short> pcm;const size_t wanted=size_t(seconds)*48000;pcm.reserve(wanted);
  const auto deadline=std::chrono::steady_clock::now()+std::chrono::seconds(seconds+10);
  while(pcm.size()<wanted){
    UINT32 pending=0;check(capture->GetNextPacketSize(&pending),"Capture packet size");
    if(!pending){std::this_thread::sleep_for(std::chrono::milliseconds(1));if(std::chrono::steady_clock::now()>deadline)throw std::runtime_error("Capture timed out");continue;}
    BYTE *data=nullptr;UINT32 frames=0;DWORD flags=0;
    check(capture->GetBuffer(&data,&frames,&flags,nullptr,nullptr),"Capture packet");
    for(UINT32 i=0;i<frames && pcm.size()<wanted;++i){
      double sample=0;
      if(!(flags&AUDCLNT_BUFFERFLAGS_SILENT))for(unsigned channel=0;channel<channels;++channel){
        const BYTE *value=data+size_t(i)*block+channel*(bits/8);
        sample+=floating?double(*reinterpret_cast<const float *>(value)):double(*reinterpret_cast<const short *>(value))/32768.;
      }
      sample/=channels;
      pcm.push_back(short(std::clamp(std::lround(sample*32768.),-32768L,32767L)));
    }
    check(capture->ReleaseBuffer(frames),"Release capture packet");
  }
  check(client->Stop(),"Capture stop");
  std::ofstream out(path,std::ios::binary);if(!out)throw std::runtime_error("Recording output open failed");
  auto u16=[&](unsigned value){const char b[]={char(value),char(value>>8)};out.write(b,2);};
  auto u32=[&](unsigned value){const char b[]={char(value),char(value>>8),char(value>>16),char(value>>24)};out.write(b,4);};
  out.write("RIFF",4);u32(unsigned(pcm.size()*2+36));out.write("WAVEfmt ",8);u32(16);u16(1);u16(1);u32(48000);u32(96000);u16(2);u16(16);out.write("data",4);u32(unsigned(pcm.size()*2));out.write(reinterpret_cast<const char *>(pcm.data()),std::streamsize(pcm.size()*2));
  if(!out)throw std::runtime_error("Recording output write failed");std::cout<<"Recorded samples="<<pcm.size()<<std::endl;
}
int main(int argc,char **argv){try{if(argc!=4 || std::string(argv[1])!="--record")return 2;record_endpoint(argv[2],unsigned(std::stoul(argv[3])));return 0;}catch(const std::exception &error){std::cerr<<error.what()<<std::endl;return 1;}}
