// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <atomic>
#include <cstdint>
#include <cstring>
#include <chrono>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>
#include <nlohmann/json.hpp>
#ifdef _WIN32
#include <windows.h>
#include <wtsapi32.h>
#include <userenv.h>
#endif

namespace host_file {
using clock = std::chrono::steady_clock;
struct job {
  std::string id, owner, request_id;
  clock::time_point expires = clock::now()+std::chrono::minutes(15);
  std::mutex mutex;
  std::string state="pending", name;
  uint64_t size=0;
  std::atomic_bool sending=false;
#ifdef _WIN32
  HANDLE file=INVALID_HANDLE_VALUE;
#endif
  std::jthread worker;
  ~job() {
    worker.request_stop();
    if (worker.joinable()) worker.join();
#ifdef _WIN32
    if (file!=INVALID_HANDLE_VALUE) CloseHandle(file);
#endif
  }
  nlohmann::json status() {
    std::lock_guard lock(mutex);
    return {{"id",id},{"state",state},{"name",name},{"size",size}};
  }
  bool expired() {std::lock_guard lock(mutex);return clock::now()>expires;}
  bool read(uint64_t offset,char *buffer,uint32_t count,uint32_t &received) {
#ifdef _WIN32
    std::lock_guard lock(mutex);
    expires=clock::now()+std::chrono::minutes(15);
    LARGE_INTEGER position; position.QuadPart=offset;
    DWORD bytes=0;
    bool ok=file!=INVALID_HANDLE_VALUE && SetFilePointerEx(file,position,nullptr,FILE_BEGIN) && ReadFile(file,buffer,count,&bytes,nullptr);
    received=bytes;return ok;
#else
    return false;
#endif
  }
};

#ifdef _WIN32
struct handle {
  HANDLE value=nullptr;
  explicit handle(HANDLE value=nullptr):value(value) {}
  ~handle(){if(value && value!=INVALID_HANDLE_VALUE) CloseHandle(value);}
  handle(const handle&)=delete;
  handle &operator=(const handle&)=delete;
};
/// The token of the user at the console, never an elevated one. False when it cannot be had.
inline bool console_user(handle &user) {
  DWORD session=WTSGetActiveConsoleSessionId(), own_session=0;
  ProcessIdToSessionId(GetCurrentProcessId(),&own_session);
  // SunshineService starts its worker in the interactive console session. Never inherit handles across sessions.
  if(session==0xffffffff || own_session!=session) return false;
  if(!WTSQueryUserToken(session,&user.value)) {
    if(!OpenProcessToken(GetCurrentProcess(),TOKEN_QUERY|TOKEN_DUPLICATE|TOKEN_ASSIGN_PRIMARY|TOKEN_IMPERSONATE,&user.value)) return false;
    TOKEN_ELEVATION elevation{}; DWORD returned=0;
    if(!GetTokenInformation(user.value,TokenElevation,&elevation,sizeof(elevation),&returned) || elevation.TokenIsElevated) return false;
  }
  TOKEN_ELEVATION_TYPE elevation_type{};DWORD elevation_size=0;
  if(GetTokenInformation(user.value,TokenElevationType,&elevation_type,sizeof(elevation_type),&elevation_size) && elevation_type==TokenElevationTypeFull) {
    TOKEN_LINKED_TOKEN limited{};
    if(!GetTokenInformation(user.value,TokenLinkedToken,&limited,sizeof(limited),&elevation_size)) return false;
    CloseHandle(user.value);user.value=limited.LinkedToken;
  }
  return true;
}
inline void select(job &result, std::stop_token stop) {
  auto finish=[&](std::string state){std::lock_guard lock(result.mutex);result.state=std::move(state);};
  handle user;
  if(!console_user(user)) {finish("unavailable");return;}
  SECURITY_ATTRIBUTES sa{sizeof(sa),nullptr,TRUE};
  handle input,output;
  if(!CreatePipe(&input.value,&output.value,&sa,65536) || !SetHandleInformation(input.value,HANDLE_FLAG_INHERIT,0)) {finish("error");return;}
  std::vector<wchar_t> module(32768);
  DWORD length=GetModuleFileNameW(nullptr,module.data(),(DWORD)module.size());
  if(!length || length>=module.size()) {finish("error");return;}
  std::wstring executable(module.data(),length);
  executable=executable.substr(0,executable.find_last_of(L"\\/"))+L"\\tools\\moonlight-file-picker.exe";
  std::wstring command=L"\""+executable+L"\"";
  STARTUPINFOEXW startup{};startup.StartupInfo.cb=sizeof(startup);
  startup.StartupInfo.lpDesktop=const_cast<wchar_t*>(L"winsta0\\default");
  startup.StartupInfo.dwFlags=STARTF_USESTDHANDLES;
  startup.StartupInfo.hStdOutput=output.value;
  SIZE_T attributes_size=0;
  InitializeProcThreadAttributeList(nullptr,1,0,&attributes_size);
  std::vector<char> attributes(attributes_size);
  startup.lpAttributeList=reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(attributes.data());
  if(!InitializeProcThreadAttributeList(startup.lpAttributeList,1,0,&attributes_size)) {finish("error");return;}
  struct attributes_guard {LPPROC_THREAD_ATTRIBUTE_LIST list;~attributes_guard(){DeleteProcThreadAttributeList(list);}} attributes_cleanup{startup.lpAttributeList};
  HANDLE inherited=output.value;
  if(!UpdateProcThreadAttribute(startup.lpAttributeList,0,PROC_THREAD_ATTRIBUTE_HANDLE_LIST,&inherited,sizeof(inherited),nullptr,nullptr)) {finish("error");return;}
  void *environment=nullptr;
  CreateEnvironmentBlock(&environment,user.value,FALSE);
  handle child_job(CreateJobObjectW(nullptr,nullptr));
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
  limits.BasicLimitInformation.LimitFlags=JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
  if(!child_job.value || !SetInformationJobObject(child_job.value,JobObjectExtendedLimitInformation,&limits,sizeof(limits))) {
    if(environment) DestroyEnvironmentBlock(environment);
    finish("error");return;
  }
  PROCESS_INFORMATION process{};
  BOOL started=CreateProcessAsUserW(user.value,executable.c_str(),command.data(),nullptr,nullptr,TRUE,
                      CREATE_UNICODE_ENVIRONMENT|CREATE_NO_WINDOW|EXTENDED_STARTUPINFO_PRESENT|CREATE_SUSPENDED,
                      environment,nullptr,&startup.StartupInfo,&process);
  if(environment) DestroyEnvironmentBlock(environment);
  if(!started) {finish("unavailable");return;}
  handle child(process.hProcess), thread(process.hThread);
  if(!AssignProcessToJobObject(child_job.value,child.value) || ResumeThread(thread.value)==static_cast<DWORD>(-1)) {
    TerminateProcess(child.value,1);WaitForSingleObject(child.value,5000);finish("error");return;
  }
  CloseHandle(output.value);output.value=nullptr;
  std::vector<char> bytes;
  auto deadline=clock::now()+std::chrono::minutes(10);
  bool failed=false;
  bool exited=false;
  bool selection_received=false, picker_cancelled=false;
  while(true) {
    DWORD available=0;
    if(PeekNamedPipe(input.value,nullptr,0,nullptr,&available,nullptr) && available) {
      if(bytes.size()+available>65538) {failed=true;break;}
      auto previous=bytes.size();bytes.resize(previous+available);DWORD count=0;
      if(!ReadFile(input.value,bytes.data()+previous,available,&count,nullptr)) {failed=true;break;}
      bytes.resize(previous+count);
      if(bytes.size()>=sizeof(uint32_t)) {
        uint32_t length=0;memcpy(&length,bytes.data(),sizeof(length));
        if(length==0) {picker_cancelled=true;break;}
        if(length>65534 || length%sizeof(wchar_t)) {failed=true;break;}
        if(bytes.size()>sizeof(length)+length) {failed=true;break;}
        if(bytes.size()==sizeof(length)+length) {selection_received=true;break;}
      }
      continue;
    }
    if(exited) break;
    if(WaitForSingleObject(child.value,50)==WAIT_OBJECT_0) {exited=true;continue;}
    if(stop.stop_requested() || clock::now()>deadline) {failed=true;break;}
  }
  if(failed) {TerminateProcess(child.value,1);WaitForSingleObject(child.value,5000);finish(stop.stop_requested() || clock::now()>=deadline ? "cancelled" : "error");return;}
  // Shell extensions can keep COM teardown alive after the dialog closes. The framed result is authoritative.
  if((selection_received || picker_cancelled) && WaitForSingleObject(child.value,500)!=WAIT_OBJECT_0) {
    TerminateProcess(child.value,0);WaitForSingleObject(child.value,5000);
  }
  if(picker_cancelled) {finish("cancelled");return;}
  if(!selection_received) {finish("error");return;}
  std::wstring path((bytes.size()-sizeof(uint32_t))/sizeof(wchar_t),L'\0');
  memcpy(path.data(),bytes.data()+sizeof(uint32_t),bytes.size()-sizeof(uint32_t));
  // Reopen while impersonating the interactive user: SYSTEM must never expand what this picker can read.
  if(!ImpersonateLoggedOnUser(user.value)) {finish("error");return;}
  HANDLE selected=CreateFileW(path.c_str(),GENERIC_READ,FILE_SHARE_READ,nullptr,OPEN_EXISTING,FILE_FLAG_SEQUENTIAL_SCAN,nullptr);
  RevertToSelf();
  handle file(selected);
  BY_HANDLE_FILE_INFORMATION info{};LARGE_INTEGER size{};
  if(selected==INVALID_HANDLE_VALUE || GetFileType(selected)!=FILE_TYPE_DISK || !GetFileInformationByHandle(selected,&info) ||
     info.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY || !GetFileSizeEx(selected,&size) || size.QuadPart<0) {finish("error");return;}
  auto filename=path.substr(path.find_last_of(L"\\/")+1);
  int count=WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,filename.data(),(int)filename.size(),nullptr,0,nullptr,nullptr);
  if(count<=0) {finish("error");return;}
  std::string name(count,'\0');WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,filename.data(),(int)filename.size(),name.data(),count,nullptr,nullptr);
  std::lock_guard lock(result.mutex);
  result.file=file.value;file.value=nullptr;result.name=std::move(name);result.size=size.QuadPart;result.state="ready";
}
#endif

class manager {
  std::mutex mutex;
  std::map<std::string,std::shared_ptr<job>> jobs;
  std::jthread sweeper;
  void prune() {
    std::vector<std::shared_ptr<job>> retired;
    {
      std::lock_guard lock(mutex);
      for(auto it=jobs.begin();it!=jobs.end();) {
        if(it->second->expired() && !it->second->sending) {retired.push_back(it->second);it=jobs.erase(it);}else ++it;
      }
    }
  }
public:
  manager():sweeper([this](std::stop_token stop){
    while(!stop.stop_requested()) {prune();std::this_thread::sleep_for(std::chrono::seconds(1));}
  }) {}
  void cancel_pending(const std::string &owner) {
    std::vector<std::shared_ptr<job>> retired;
    {
      std::lock_guard lock(mutex);
      for(auto it=jobs.begin();it!=jobs.end();) {
        if(it->second->owner==owner && it->second->status()["state"]=="pending") {retired.push_back(it->second);it=jobs.erase(it);}else ++it;
      }
    }
  }
  std::shared_ptr<job> find(const std::string &id,const std::string &owner) {
    std::lock_guard lock(mutex);
    auto found=jobs.find(id);
    if(found==jobs.end() || found->second->owner!=owner || found->second->expired()) return {};
    return found->second;
  }
  void release(const std::string &id,const std::string &owner) {
    std::shared_ptr<job> removed;
    {std::lock_guard lock(mutex);auto found=jobs.find(id);if(found!=jobs.end() && found->second->owner==owner) {removed=found->second;jobs.erase(found);}}
  }
  std::shared_ptr<job> pick(const std::string &id,const std::string &owner,const std::string &request_id) {
    std::lock_guard lock(mutex);
    for(auto it=jobs.begin();it!=jobs.end();) {
      if(it->second->expired() && !it->second->sending) it=jobs.erase(it);else ++it;
    }
    for(auto &[key,value]:jobs) if(value->owner==owner && value->request_id==request_id) return value;
    // A new service instance must not inherit a stranded picker or file handle from an interrupted app.
    for(auto it=jobs.begin();it!=jobs.end();) {
      if(it->second->owner==owner && !it->second->sending) it=jobs.erase(it);else ++it;
    }
    for(auto &[key,value]:jobs) if(value->status()["state"]=="pending") return nullptr;
    if(jobs.size()>=4) return {};
    auto result=std::make_shared<job>();result->id=id;result->owner=owner;result->request_id=request_id;
#ifdef _WIN32
    result->worker=std::jthread([pointer=result.get()](std::stop_token stop){select(*pointer,stop);});
#else
    result->state="unavailable";
#endif
    jobs.emplace(id,result);return result;
  }
};
}
