// SPDX-License-Identifier: GPL-3.0-or-later
#define UNICODE
#define _UNICODE
#include <windows.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <endpointvolume.h>
#include <functiondiscoverykeys_devpkey.h>
#include <initguid.h>
#include "microphone-policy.h"
#include <array>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>
#include <stdexcept>

static void check(HRESULT result,const char *operation) {
  if(FAILED(result)) { std::cerr<<operation<<": HRESULT="<<std::hex<<static_cast<unsigned long>(result)<<'\n';throw std::runtime_error(operation); }
}
template<class T> static void release(T *&value) {if(value){value->Release();value=nullptr;}}
static std::wstring id_of(IMMDevice *device) {LPWSTR id=nullptr;check(device->GetId(&id),"Endpoint ID");std::wstring result(id);CoTaskMemFree(id);return result;}
static std::wstring name_of(IMMDevice *device) {
  IPropertyStore *store=nullptr;check(device->OpenPropertyStore(STGM_READ,&store),"Read endpoint properties");
  PROPVARIANT value{};auto hr=store->GetValue(PKEY_Device_FriendlyName,&value);
  std::wstring result=SUCCEEDED(hr)&&value.vt==VT_LPWSTR ? value.pwszVal : L"";
  PropVariantClear(&value);release(store);return result;
}
static void rename_endpoint(IMMDevice *device,IPolicyConfig *policy,const std::wstring &name) {
  PROPVARIANT value{};value.vt=VT_LPWSTR;value.pwszVal=const_cast<LPWSTR>(name.c_str());
  const auto id=id_of(device);
  // FriendlyName is synthesized by MMDevice from this editable endpoint label
  // and the driver's adapter name. The signed driver identity stays intact.
  check(policy->SetPropertyValue(id.c_str(),FALSE,PKEY_Device_DeviceDesc,&value),"Save microphone label");
}
static void save_id(HKEY registry,const wchar_t *name,const std::wstring &id) {
  const auto result=RegSetValueExW(registry,name,0,REG_SZ,reinterpret_cast<const BYTE *>(id.c_str()),DWORD((id.size()+1)*sizeof(wchar_t)));
  if(result!=ERROR_SUCCESS) throw std::runtime_error("Save configured endpoint");
}
int wmain(int argc,wchar_t **argv) {
  try {
    check(CoInitializeEx(nullptr,COINIT_MULTITHREADED),"COM initialization");
    IMMDeviceEnumerator *enumerator=nullptr;
    check(CoCreateInstance(__uuidof(MMDeviceEnumerator),nullptr,CLSCTX_ALL,IID_PPV_ARGS(&enumerator)),"Endpoint enumeration");
    const bool audiorelay=argc==2 && std::wstring(argv[1])==L"--configure-audiorelay";
    const bool restore_cable=argc==2 && std::wstring(argv[1])==L"--restore-cable-names";
    const bool configure=argc==2 && (std::wstring(argv[1])==L"--configure" || audiorelay);
    const bool save_defaults=argc==3 && std::wstring(argv[1])==L"--save-defaults";
    const bool restore_defaults=argc==3 && std::wstring(argv[1])==L"--restore-defaults";
    if(save_defaults) {
      std::wofstream file(argv[2]);if(!file)throw std::runtime_error("Default endpoint backup file");
      for(int flow=0;flow<2;++flow) for(int role=0;role<3;++role) {
        IMMDevice *device=nullptr;
        if(SUCCEEDED(enumerator->GetDefaultAudioEndpoint(EDataFlow(flow),ERole(role),&device))) {file<<flow<<L' '<<role<<L' '<<id_of(device)<<L'\n';release(device);}
      }
      file.close();release(enumerator);CoUninitialize();return 0;
    }
    IPolicyConfig *policy=nullptr;
    if(configure||restore_defaults||restore_cable)check(CoCreateInstance(__uuidof(CPolicyConfigClient),nullptr,CLSCTX_ALL,__uuidof(IPolicyConfig),reinterpret_cast<void **>(&policy)),"Audio policy configuration");
    if(restore_cable) {
      for(int flow=0;flow<2;++flow) {
        wchar_t id[4096]{};DWORD bytes=sizeof(id);
        if(RegGetValueW(HKEY_LOCAL_MACHINE,L"SOFTWARE\\Vibeshine\\Microphone",flow==eRender?L"RenderEndpointId":L"CaptureEndpointId",RRF_RT_REG_SZ,nullptr,id,&bytes)!=ERROR_SUCCESS)continue;
        IMMDevice *device=nullptr;if(FAILED(enumerator->GetDevice(id,&device)))continue;
        if(name_of(device).find(L"Vibeshine Microphone")!=std::wstring::npos) {
          rename_endpoint(device,policy,flow==eRender?L"CABLE Input (VB-Audio Virtual Cable)":L"CABLE Output (VB-Audio Virtual Cable)");
        }
        release(device);
      }
      release(policy);release(enumerator);CoUninitialize();return 0;
    }
    if(restore_defaults) {
      std::wifstream file(argv[2]);if(!file)throw std::runtime_error("Default endpoint backup missing");
      int flow=0,role=0;std::wstring id;
      while(file>>flow>>role>>id) {check(policy->SetDefaultEndpoint(id.c_str(),ERole(role)),"Restore default audio endpoint");}
      release(policy);release(enumerator);CoUninitialize();return 0;
    }
    HKEY registry=nullptr;
    if(configure && RegCreateKeyExW(HKEY_LOCAL_MACHINE,L"SOFTWARE\\Vibeshine\\Microphone",0,nullptr,0,KEY_SET_VALUE,nullptr,&registry,nullptr)!=ERROR_SUCCESS)throw std::runtime_error("Microphone configuration registry");
    unsigned matched=0;
    for(int flow=0;flow<2;++flow) {
      if(audiorelay && flow==eRender)continue;
      IMMDeviceCollection *collection=nullptr;check(enumerator->EnumAudioEndpoints(EDataFlow(flow),DEVICE_STATE_ACTIVE,&collection),"Audio device list");
      UINT count=0;check(collection->GetCount(&count),"Audio device count");
      std::vector<IMMDevice *> candidates;
      for(UINT i=0;i<count;++i) {
        IMMDevice *device=nullptr;check(collection->Item(i,&device),"Audio device");const auto name=name_of(device);
        if(argc==2 && std::wstring(argv[1])==L"--all")std::wcout<<(flow==eRender?L"render":L"capture")<<L" available="<<name<<L" id="<<id_of(device)<<L'\n';
        const bool cable=audiorelay ? name.find(L"Virtual Mic for AudioRelay")!=std::wstring::npos || name==L"Vibeshine Microphone" : flow==eRender ? name==L"CABLE Input (VB-Audio Virtual Cable)"||name==L"Speakers (VB-Audio Virtual Cable)"||name==L"Vibeshine Microphone Input" : name==L"CABLE Output (VB-Audio Virtual Cable)"||name==L"Vibeshine Microphone";
        if(cable)candidates.push_back(device);else release(device);
      }
      release(collection);
      if(candidates.size()!=1) {for(auto &device:candidates)release(device);if(argc==2 && std::wstring(argv[1])==L"--all")continue;throw std::runtime_error("Expected exactly one main VB-CABLE endpoint for each direction");}
      auto *device=candidates.front();const auto id=id_of(device);
      IAudioClient *client=nullptr;check(device->Activate(__uuidof(IAudioClient),CLSCTX_ALL,nullptr,reinterpret_cast<void **>(&client)),"Read endpoint audio format");
      WAVEFORMATEX *format=nullptr;check(client->GetMixFormat(&format),"Endpoint mix format");
      std::wcout<<(flow==eRender?L"render":L"capture")<<L" name="<<name_of(device)<<L" rate="<<format->nSamplesPerSec<<L" channels="<<format->nChannels<<L" bits="<<format->wBitsPerSample<<L" id="<<id<<L'\n';
      CoTaskMemFree(format);release(client);
      if(configure) {
        const std::wstring name=flow==eRender?L"Vibeshine Microphone Input":L"Vibeshine Microphone";
        rename_endpoint(device,policy,name);
        save_id(registry,flow==eRender?L"RenderEndpointId":L"CaptureEndpointId",id);
        IAudioEndpointVolume *volume=nullptr;check(device->Activate(__uuidof(IAudioEndpointVolume),CLSCTX_ALL,nullptr,reinterpret_cast<void **>(&volume)),"Virtual endpoint level");
        check(volume->SetMute(FALSE,nullptr),"Unmute virtual endpoint");check(volume->SetMasterVolumeLevelScalar(1.0f,nullptr),"Normalize virtual endpoint volume");release(volume);
      }
      ++matched;release(device);
    }
    if(registry)RegCloseKey(registry);release(policy);release(enumerator);CoUninitialize();
    return matched==(audiorelay?1u:2u) || (argc==2 && std::wstring(argv[1])==L"--all")?0:1;
  }catch(const std::exception &error){std::cerr<<error.what()<<'\n';return 1;}
}
