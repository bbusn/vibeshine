// SPDX-License-Identifier: GPL-3.0-or-later
#define UNICODE
#define _UNICODE
#include <windows.h>
#include <setupapi.h>
#include <newdev.h>
#include <initguid.h>
#include <devguid.h>
#include <iostream>
#include <cwchar>

static const wchar_t hardware[] = L"*AudioRelayVirtualMic\0";
static bool is_microphone(HDEVINFO devices, SP_DEVINFO_DATA &item) {
  wchar_t ids[4096]{}; DWORD kind = 0;
  if (!SetupDiGetDeviceRegistryPropertyW(devices,&item,SPDRP_HARDWAREID,&kind,
      reinterpret_cast<BYTE *>(ids),sizeof(ids)-2*sizeof(wchar_t),nullptr) || kind != REG_MULTI_SZ) { return false; }
  for (const wchar_t *id = ids; *id; id += std::wcslen(id)+1) {
    if (_wcsicmp(id,hardware) == 0) { return true; }
  }
  return false;
}
static int uninstall() {
  HDEVINFO devices = SetupDiGetClassDevsW(&GUID_DEVCLASS_MEDIA,nullptr,nullptr,0);
  if (devices == INVALID_HANDLE_VALUE) { return 4; }
  bool reboot = false, failed = false;
  SP_DEVINFO_DATA item{}; item.cbSize = sizeof(item);
  DWORD index = 0;
  for (; SetupDiEnumDeviceInfo(devices,index,&item); ++index) {
    if (!is_microphone(devices,item)) { continue; }
    BOOL restart = FALSE;
    if (!DiUninstallDevice(nullptr,devices,&item,0,&restart)) {
      std::wcerr << L"AudioRelay Virtual Mic removal failed: " << GetLastError() << L"\n";
      failed = true;
    }
    reboot = reboot || restart;
  }
  const DWORD enumeration = GetLastError();
  SetupDiDestroyDeviceInfoList(devices);
  if (failed || enumeration != ERROR_NO_MORE_ITEMS) { return 5; }
  std::wcout << L"AudioRelay Virtual Mic removed.\n";
  return reboot ? 3010 : 0;
}

int wmain(int argc, wchar_t **argv) {
  if (argc == 2 && std::wcscmp(argv[1],L"--uninstall") == 0) { return uninstall(); }
  if (argc != 2) {
    std::wcerr << L"Usage: vibeshine-microphone-install <signed AudioRelayVirtualMic.inf>\n";
    return 2;
  }
  wchar_t path[MAX_PATH];
  if (!GetFullPathNameW(argv[1], MAX_PATH, path, nullptr) || GetFileAttributesW(path) == INVALID_FILE_ATTRIBUTES) {
    std::wcerr << L"Driver INF not found.\n"; return 2;
  }
  SP_INF_SIGNER_INFO_W signer{}; signer.cbSize = sizeof(signer);
  const BOOL system_signed = SetupVerifyInfFileW(path, nullptr, &signer);
  const DWORD verification = GetLastError();
  // SetupAPI returns FALSE even for valid Authenticode signatures from a
  // trusted publisher. TRUE specifically means system-supplied/WHQL signed.
  if (!system_signed && verification != ERROR_AUTHENTICODE_TRUSTED_PUBLISHER) {
    std::wcerr << L"Driver package signature verification failed: " << verification << L"\n";
    return 3;
  }
  HDEVINFO devices = SetupDiGetClassDevsW(&GUID_DEVCLASS_MEDIA,nullptr,nullptr,DIGCF_PRESENT);
  bool present = false;
  if (devices == INVALID_HANDLE_VALUE) {
    std::wcerr << L"Device enumeration failed: " << GetLastError() << L"\n"; return 4;
  } else {
    SP_DEVINFO_DATA item{}; item.cbSize = sizeof(item);
    for (DWORD index = 0; SetupDiEnumDeviceInfo(devices,index,&item); ++index) {
      if (is_microphone(devices,item)) { present = true; }
    }
    const DWORD enumeration = GetLastError();
    SetupDiDestroyDeviceInfoList(devices);
    if (enumeration != ERROR_NO_MORE_ITEMS) { return 4; }
  }
  if(present) {std::wcout<<L"Signed microphone driver already installed.\n";return 0;}
  if (!present) {
    devices = SetupDiCreateDeviceInfoList(&GUID_DEVCLASS_MEDIA,nullptr);
    if (devices == INVALID_HANDLE_VALUE) { return 4; }
    SP_DEVINFO_DATA item{}; item.cbSize = sizeof(item);
    const bool created = SetupDiCreateDeviceInfoW(devices,L"AudioRelayVirtualMic",&GUID_DEVCLASS_MEDIA,
          L"AudioRelay Virtual Mic",nullptr,DICD_GENERATE_ID,&item) &&
        SetupDiSetDeviceRegistryPropertyW(devices,&item,SPDRP_HARDWAREID,
          reinterpret_cast<const BYTE *>(hardware),sizeof(hardware)) &&
        SetupDiCallClassInstaller(DIF_REGISTERDEVICE,devices,&item);
    const DWORD error = GetLastError();
    SetupDiDestroyDeviceInfoList(devices);
    if (!created) {
      std::wcerr << L"Device registration failed: " << error << L"\n"; return 4;
    }
  }
  BOOL reboot = FALSE;
  if (!UpdateDriverForPlugAndPlayDevicesW(nullptr,hardware,path,0,&reboot)) {
    const DWORD error = GetLastError();
    if (error == ERROR_NO_MORE_ITEMS) {
      std::wcout << L"AudioRelay Virtual Mic already installed.\n"; return 0;
    }
    std::wcerr << L"Driver installation failed: " << error << L"\n"; return 5;
  }
  std::wcout << L"AudioRelay Virtual Mic installed.\n";
  if (reboot) { std::wcout << L"Windows requires a restart.\n"; return 3010; }
  return 0;
}
