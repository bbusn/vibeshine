// SPDX-License-Identifier: GPL-3.0-or-later
// Runs as the signed-in desktop user, with no command line path or elevated shell.
#include <windows.h>
#include <shobjidl.h>
#include <string>
#include <cstdint>

int main() {
  if(FAILED(CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED|COINIT_DISABLE_OLE1DDE))) return 1;
  IFileOpenDialog *dialog=nullptr;
  HRESULT hr=CoCreateInstance(CLSID_FileOpenDialog,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&dialog));
  if(FAILED(hr)) {CoUninitialize();return 1;}
  DWORD options=0;dialog->GetOptions(&options);
  dialog->SetOptions(options|FOS_FORCEFILESYSTEM|FOS_FILEMUSTEXIST|FOS_PATHMUSTEXIST|FOS_DONTADDTORECENT|FOS_NOCHANGEDIR);
  hr=dialog->Show(nullptr);
  int result=hr==HRESULT_FROM_WIN32(ERROR_CANCELLED) ? 2 : 1;
  if(SUCCEEDED(hr)) {
    IShellItem *item=nullptr;
    if(SUCCEEDED(dialog->GetResult(&item))) {
      PWSTR path=nullptr;
      if(SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH,&path))) {
        uint32_t length=(uint32_t)(wcslen(path)*sizeof(wchar_t));DWORD written=0;
        HANDLE output=GetStdHandle(STD_OUTPUT_HANDLE);
        result=length<=65534 && WriteFile(output,&length,sizeof(length),&written,nullptr) && written==sizeof(length) &&
               WriteFile(output,path,length,&written,nullptr) && written==length ? 0 : 1;
        CoTaskMemFree(path);
      }
      item->Release();
    }
  }
  if(result!=0) {
    uint32_t code=result==2 ? 0 : 0xffffffff;DWORD written=0;
    WriteFile(GetStdHandle(STD_OUTPUT_HANDLE),&code,sizeof(code),&written,nullptr);
  }
  dialog->Release();CoUninitialize();return result;
}
