// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
/**
 * @file src/host_upload.h
 * @brief Files a paired client sends to this PC.
 *
 * A file arrives as a sequence of small requests, because the HTTPS server holds
 * a whole request in memory and caps it at 256 KiB. It is written into the
 * Downloads folder of the user at the console, as that user: the service account
 * never creates a file the user could not have created, and the file is theirs.
 * It keeps a ".part" name until its last byte has arrived.
 */
#include <algorithm>
#include <chrono>
#include <cstdint>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <string_view>
#include <thread>
#include <vector>
#include <nlohmann/json.hpp>
#ifdef _WIN32
#include "host_file.h"

#include <knownfolders.h>
#include <shlobj.h>
#endif

namespace host_upload {
  using clock = std::chrono::steady_clock;

  /// Largest body of one request. With its headers it has to fit the server's limit.
  constexpr std::size_t max_chunk = 192 * 1024;
  /// A transfer that receives nothing for this long is abandoned and its partial file deleted.
  constexpr auto idle_timeout = std::chrono::minutes(2);
  /// Transfers in progress, all clients together.
  constexpr std::size_t max_transfers = 4;
  /// Longest file name kept, in UTF-16 units, extension included.
  constexpr std::size_t max_name = 180;

  /**
   * @brief The name a file sent by a client gets on this PC.
   *
   * Only the last path component counts. What Windows forbids in a name is
   * replaced, device names are defused, and the extension survives truncation.
   */
  inline std::wstring safe_name(std::wstring_view given) {
    if (const auto slash = given.find_last_of(L"/\\"); slash != std::wstring_view::npos) {
      given.remove_prefix(slash + 1);
    }
    std::wstring name;
    name.reserve(given.size());
    for (const wchar_t c : given) {
      name.push_back(c < 0x20 || c == 0x7f || std::wstring_view {L"<>:\"/\\|?*"}.find(c) != std::wstring_view::npos ? L'_' : c);
    }
    // Windows drops trailing dots and spaces, which would let two names collide.
    while (!name.empty() && (name.back() == L'.' || name.back() == L' ')) {
      name.pop_back();
    }
    while (!name.empty() && name.front() == L' ') {
      name.erase(name.begin());
    }
    if (name.empty()) {
      name = L"fichier";
    }

    if (name.size() > max_name) {
      const auto dot = name.find_last_of(L'.');
      std::wstring extension = dot != std::wstring::npos && name.size() - dot <= 20 ? name.substr(dot) : std::wstring {};
      name.resize(max_name - extension.size());
      // Never cut a surrogate pair in two.
      if (!name.empty() && name.back() >= 0xD800 && name.back() <= 0xDBFF) {
        name.pop_back();
      }
      name += extension;
    }

    // CON, NUL, COM1... are devices whatever extension follows.
    std::wstring stem = name.substr(0, name.find(L'.'));
    std::transform(stem.begin(), stem.end(), stem.begin(), [](wchar_t c) {
      return c >= L'a' && c <= L'z' ? wchar_t(c - 32) : c;
    });
    const bool numbered_device = stem.size() == 4 && (stem.substr(0, 3) == L"COM" || stem.substr(0, 3) == L"LPT") && stem[3] >= L'1' && stem[3] <= L'9';
    if (stem == L"CON" || stem == L"PRN" || stem == L"AUX" || stem == L"NUL" || numbered_device) {
      name.insert(name.begin(), L'_');
    }
    return name;
  }

  /// "photo.jpg" becomes "photo (2).jpg"; attempt 0 is the name itself.
  inline std::wstring numbered_name(const std::wstring &name, unsigned attempt) {
    if (attempt == 0) {
      return name;
    }
    const auto dot = name.find_last_of(L'.');
    const std::wstring suffix = L" (" + std::to_wstring(attempt) + L")";
    return dot == std::wstring::npos || dot == 0 ? name + suffix : name.substr(0, dot) + suffix + name.substr(dot);
  }

  /// What a request gets back: an HTTP status and a JSON body.
  struct reply {
    int status;
    nlohmann::json body;
  };

#ifdef _WIN32
  inline std::string to_utf8(const std::wstring &text) {
    const int count = WideCharToMultiByte(CP_UTF8, 0, text.data(), (int) text.size(), nullptr, 0, nullptr, nullptr);
    std::string result(std::max(count, 0), '\0');
    if (count > 0) {
      WideCharToMultiByte(CP_UTF8, 0, text.data(), (int) text.size(), result.data(), count, nullptr, nullptr);
    }
    return result;
  }

  /// Empty when the bytes are not valid UTF-8.
  inline std::wstring from_utf8(const std::string &text) {
    const int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(), (int) text.size(), nullptr, 0);
    std::wstring result(std::max(count, 0), L'\0');
    if (count > 0) {
      MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(), (int) text.size(), result.data(), count);
    }
    return result;
  }

  /// Runs while the calling thread acts as the console user.
  class impersonation {
  public:
    explicit impersonation(HANDLE user):
        active_ {ImpersonateLoggedOnUser(user) != FALSE} {
    }

    ~impersonation() {
      if (active_ && !RevertToSelf()) {
        // Carrying on with the user's identity on a server thread is not an option.
        std::terminate();
      }
    }

    explicit operator bool() const {
      return active_;
    }

    impersonation(const impersonation &) = delete;
    impersonation &operator=(const impersonation &) = delete;

  private:
    bool active_;
  };

  /// One file on its way in.
  class transfer {
  public:
    std::string id, owner;

    transfer(std::string id, std::string owner):
        id {std::move(id)},
        owner {std::move(owner)} {
    }

    ~transfer() {
      abandon();
    }

    bool expired() {
      std::lock_guard lock {mutex_};
      return clock::now() > expires_;
    }

    bool finished() {
      std::lock_guard lock {mutex_};
      return done_;
    }

    /**
     * @brief Opens "<name>.part" in the console user's Downloads folder.
     * @param declared_size Total size the client announced, or negative if it does not know.
     */
    reply open(const std::wstring &name, std::int64_t declared_size) {
      std::lock_guard lock {mutex_};
      host_file::handle user;
      if (!host_file::console_user(user)) {
        return {503, {{"error", "unavailable"}}};
      }
      PWSTR known = nullptr;
      const HRESULT found = SHGetKnownFolderPath(FOLDERID_Downloads, KF_FLAG_CREATE, user.value, &known);
      std::wstring folder = SUCCEEDED(found) && known ? known : L"";
      CoTaskMemFree(known);
      if (folder.empty()) {
        return {503, {{"error", "unavailable"}}};
      }

      impersonation as_user {user.value};
      if (!as_user) {
        return {503, {{"error", "unavailable"}}};
      }
      ULARGE_INTEGER available {};
      if (declared_size > 0 && GetDiskFreeSpaceExW(folder.c_str(), &available, nullptr, nullptr) &&
          available.QuadPart < std::uint64_t(declared_size)) {
        return {507, {{"error", "space"}}};
      }
      for (unsigned attempt = 0; attempt < 1000; ++attempt) {
        const std::wstring candidate = folder + L"\\" + numbered_name(name, attempt);
        // The final name must be free as well, or a finished file would have to be renamed again.
        if (GetFileAttributesW(candidate.c_str()) != INVALID_FILE_ATTRIBUTES) {
          continue;
        }
        const std::wstring partial = candidate + L".part";
        HANDLE created = CreateFileW(partial.c_str(), GENERIC_WRITE | DELETE, 0, nullptr, CREATE_NEW, FILE_ATTRIBUTE_NORMAL | FILE_FLAG_SEQUENTIAL_SCAN, nullptr);
        if (created != INVALID_HANDLE_VALUE) {
          file_ = created;
          folder_ = folder;
          name_ = numbered_name(name, attempt);
          size_ = declared_size;
          token_ = user.value;
          user.value = nullptr;
          touch();
          return status();
        }
        if (GetLastError() != ERROR_FILE_EXISTS && GetLastError() != ERROR_ALREADY_EXISTS) {
          break;
        }
      }
      return {500, {{"error", "storage"}}};
    }

    /**
     * @brief Appends a chunk.
     * @param offset Where the client believes this chunk starts.
     * @param last Whether the file is complete after it.
     */
    reply write(std::uint64_t offset, std::string_view bytes, bool last) {
      std::lock_guard lock {mutex_};
      if (done_) {
        // The reply to the last chunk was lost and the client repeats it.
        return offset + bytes.size() == received_ ? status() : reply {409, {{"error", "offset"}, {"received", received_}}};
      }
      if (file_ == INVALID_HANDLE_VALUE) {
        return {410, {{"error", "expired"}}};
      }
      if (offset != received_) {
        // A repeated chunk is acknowledged; anything else tells the client where to resume.
        if (!last && offset + bytes.size() == received_) {
          touch();
          return status();
        }
        return {409, {{"error", "offset"}, {"received", received_}}};
      }
      if (size_ >= 0 && received_ + bytes.size() > std::uint64_t(size_)) {
        return {400, {{"error", "request"}}};
      }
      std::size_t written = 0;
      while (written < bytes.size()) {
        DWORD count = 0;
        if (!WriteFile(file_, bytes.data() + written, DWORD(bytes.size() - written), &count, nullptr) || count == 0) {
          abandon_locked();
          return {500, {{"error", "storage"}}};
        }
        written += count;
      }
      received_ += bytes.size();
      touch();
      if (!last) {
        return status();
      }
      if (size_ >= 0 && received_ != std::uint64_t(size_)) {
        abandon_locked();
        return {400, {{"error", "request"}}};
      }
      return publish();
    }

    void abandon() {
      std::lock_guard lock {mutex_};
      abandon_locked();
    }

  private:
    void touch() {
      expires_ = clock::now() + idle_timeout;
    }

    reply status() {
      return {200, {{"id", id}, {"state", done_ ? "done" : "receiving"}, {"received", received_}, {"name", to_utf8(name_)}}};
    }

    /// Gives the complete file its name. The handle is renamed, so nothing else can slip in between.
    reply publish() {
      bool renamed = false;
      {
        impersonation as_user {token_};
        for (unsigned attempt = 0; as_user && attempt < 1000 && !renamed; ++attempt) {
          const std::wstring candidate = attempt == 0 ? name_ : numbered_name(name_, attempt);
          const std::wstring target = folder_ + L"\\" + candidate;
          std::vector<char> buffer(sizeof(FILE_RENAME_INFO) + target.size() * sizeof(wchar_t));
          auto *info = reinterpret_cast<FILE_RENAME_INFO *>(buffer.data());
          info->ReplaceIfExists = FALSE;
          info->RootDirectory = nullptr;
          info->FileNameLength = DWORD(target.size() * sizeof(wchar_t));
          std::copy(target.begin(), target.end(), info->FileName);
          if (SetFileInformationByHandle(file_, FileRenameInfo, info, DWORD(buffer.size()))) {
            name_ = candidate;
            renamed = true;
          } else if (GetLastError() != ERROR_ALREADY_EXISTS && GetLastError() != ERROR_FILE_EXISTS) {
            break;
          }
        }
      }
      if (!renamed) {
        abandon_locked();
        return {500, {{"error", "storage"}}};
      }
      CloseHandle(file_);
      file_ = INVALID_HANDLE_VALUE;
      close_token();
      done_ = true;
      // Kept for a while so a repeated last chunk still gets its answer.
      touch();
      return status();
    }

    void abandon_locked() {
      if (file_ != INVALID_HANDLE_VALUE) {
        FILE_DISPOSITION_INFO disposition {TRUE};
        SetFileInformationByHandle(file_, FileDispositionInfo, &disposition, sizeof(disposition));
        CloseHandle(file_);
        file_ = INVALID_HANDLE_VALUE;
      }
      close_token();
    }

    void close_token() {
      if (token_) {
        CloseHandle(token_);
        token_ = nullptr;
      }
    }

    std::mutex mutex_;
    clock::time_point expires_ = clock::now() + idle_timeout;
    HANDLE file_ = INVALID_HANDLE_VALUE;
    HANDLE token_ = nullptr;
    std::wstring folder_, name_;
    std::int64_t size_ = -1;
    std::uint64_t received_ = 0;
    bool done_ = false;
  };

  class manager {
  public:
    manager():
        sweeper_ {[this](std::stop_token stop) {
          while (!stop.stop_requested()) {
            prune();
            std::this_thread::sleep_for(std::chrono::seconds(1));
          }
        }} {
    }

    /**
     * @brief Handles one chunk of a file.
     * @param name The file's name on the client, UTF-8. Only read when offset is zero.
     */
    reply chunk(const std::string &id, const std::string &owner, const std::string &name, std::int64_t declared_size, std::uint64_t offset, std::string_view bytes, bool last) {
      if (bytes.size() > max_chunk) {
        return {413, {{"error", "request"}}};
      }
      std::shared_ptr<transfer> file;
      bool created = false;
      {
        std::lock_guard lock {mutex_};
        if (const auto found = transfers_.find(id); found != transfers_.end()) {
          if (found->second->owner != owner) {
            return {404, {{"error", "expired"}}};
          }
          file = found->second;
        } else if (offset == 0) {
          // A client sends one file at a time: an unfinished one it left behind is dropped.
          std::erase_if(transfers_, [&](const auto &entry) {
            return entry.second->owner == owner && !entry.second->finished();
          });
          if (transfers_.size() >= max_transfers) {
            return {429, {{"error", "busy"}}};
          }
          file = std::make_shared<transfer>(id, owner);
          transfers_.emplace(id, file);
          created = true;
        } else {
          return {404, {{"error", "expired"}}};
        }
      }
      if (created) {
        const std::wstring wide = from_utf8(name);
        if (wide.empty()) {
          discard(id, owner);
          return {400, {{"error", "request"}}};
        }
        const auto opened = file->open(safe_name(wide), declared_size);
        if (opened.status != 200) {
          discard(id, owner);
          return opened;
        }
      }
      auto result = file->write(offset, bytes, last);
      if (result.status != 200 && result.status != 409) {
        discard(id, owner);
      }
      return result;
    }

    /// Drops a transfer and its partial file. A finished file is left where it is.
    void discard(const std::string &id, const std::string &owner) {
      std::shared_ptr<transfer> removed;
      std::lock_guard lock {mutex_};
      if (const auto found = transfers_.find(id); found != transfers_.end() && found->second->owner == owner) {
        removed = found->second;
        transfers_.erase(found);
      }
    }

  private:
    void prune() {
      std::vector<std::shared_ptr<transfer>> retired;
      std::lock_guard lock {mutex_};
      for (auto it = transfers_.begin(); it != transfers_.end();) {
        if (it->second->expired()) {
          retired.push_back(it->second);
          it = transfers_.erase(it);
        } else {
          ++it;
        }
      }
    }

    std::mutex mutex_;
    std::map<std::string, std::shared_ptr<transfer>> transfers_;
    std::jthread sweeper_;
  };
#endif
}  // namespace host_upload
