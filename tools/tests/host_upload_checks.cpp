// Standalone checks for files received from a client (src/host_upload.h): the
// naming rules, then a real transfer into the Downloads folder of the user who
// runs this program. Every file it creates is named moonlight-upload-check-*
// and removed again.
//
//   g++ -std=c++20 -I. tools/tests/host_upload_checks.cpp -o build/microphone-tests/host-upload-checks.exe \
//     -static -lwtsapi32 -luserenv -lshell32 -lole32 -luuid   (one command)
#include "src/host_upload.h"

#include <cstdio>
#include <fstream>
#include <iterator>

using host_upload::numbered_name;
using host_upload::safe_name;

namespace {
  int failures = 0;

  void check(bool condition, const char *what) {
    if (!condition) {
      std::printf("FAILED: %s\n", what);
      ++failures;
    }
  }

  std::string read_file(const std::wstring &path) {
    std::ifstream input {std::filesystem::path {path}, std::ios::binary};
    return {std::istreambuf_iterator<char> {input}, std::istreambuf_iterator<char> {}};
  }

  bool exists(const std::wstring &path) {
    return GetFileAttributesW(path.c_str()) != INVALID_FILE_ATTRIBUTES;
  }
}  // namespace

int main() {
  // Names.
  check(safe_name(L"photo.jpg") == L"photo.jpg", "an ordinary name is kept");
  check(safe_name(L"C:\\Users\\x\\photo.jpg") == L"photo.jpg", "a Windows path is reduced to its last component");
  check(safe_name(L"../../etc/passwd") == L"passwd", "a relative path cannot climb out of the folder");
  check(safe_name(L"a<b>c:d\"e|f?g*h.txt") == L"a_b_c_d_e_f_g_h.txt", "forbidden characters are replaced");
  check(safe_name(L"rapport\x01.pdf") == L"rapport_.pdf", "control characters are replaced");
  check(safe_name(L"notes. . .") == L"notes", "trailing dots and spaces are dropped");
  check(safe_name(L"") == L"fichier" && safe_name(L"...") == L"fichier" && safe_name(L"dossier/") == L"fichier", "an empty name gets a default");
  check(safe_name(L"CON") == L"_CON" && safe_name(L"nul.txt") == L"_nul.txt" && safe_name(L"com1.log") == L"_com1.log", "device names are defused");
  check(safe_name(L"console.txt") == L"console.txt" && safe_name(L"com10.txt") == L"com10.txt", "names that merely resemble devices are kept");
  check(safe_name(L"Fichier \u00e9t\u00e9 \u2014 test.bin") == L"Fichier \u00e9t\u00e9 \u2014 test.bin", "accents and dashes are kept");
  const std::wstring long_name = std::wstring(400, L'a') + L".tar.gz";
  check(safe_name(long_name).size() == host_upload::max_name && safe_name(long_name).ends_with(L".gz"), "a long name is cut but keeps its extension");
  check(numbered_name(L"photo.jpg", 0) == L"photo.jpg" && numbered_name(L"photo.jpg", 2) == L"photo (2).jpg", "a taken name is numbered before its extension");
  check(numbered_name(L"LISEZMOI", 1) == L"LISEZMOI (1)" && numbered_name(L".profile", 1) == L".profile (1)", "names without an extension are numbered at the end");

  // A real transfer, as the user running this.
  PWSTR known = nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_Downloads, 0, nullptr, &known))) {
    std::printf("FAILED: no Downloads folder\n");
    return 1;
  }
  const std::wstring downloads = known;
  CoTaskMemFree(known);
  const std::string tag = std::to_string(GetCurrentProcessId());
  const std::string name = "moonlight-upload-check-" + tag + " \xC3\xA9t\xC3\xA9.bin";
  const std::wstring wide_name = host_upload::from_utf8(name);
  const std::wstring first = downloads + L"\\" + wide_name;
  const std::wstring second = downloads + L"\\" + numbered_name(wide_name, 1);
  const std::string owner = "owner-a";
  const auto id = [&](int n) {
    char text[37];
    std::snprintf(text, sizeof(text), "00000000-0000-4000-8000-%012d", n);
    return std::string {text};
  };

  std::string content(150000, '\0');
  for (std::size_t i = 0; i < content.size(); ++i) {
    content[i] = char((i * 7919) >> 3);
  }
  const std::string_view head {content.data(), 100000}, tail {content.data() + 100000, 50000};

  {
    host_upload::manager manager;
    auto reply = manager.chunk(id(1), owner, name, 150000, 0, head, false);
    if (reply.status == 503) {
      // An elevated shell has no unelevated token to act as; the service does.
      std::printf("skipped the transfer checks: no console user token (run from an unelevated shell)\n");
    } else {
      check(reply.status == 200 && reply.body["state"] == "receiving" && reply.body["received"] == 100000, "the first chunk is accepted");
      check(exists(first + L".part") && !exists(first), "the file keeps a .part name while it is incomplete");
      reply = manager.chunk(id(1), owner, "", 150000, 0, head, false);
      check(reply.status == 200 && reply.body["received"] == 100000, "a repeated chunk is acknowledged without being written twice");
      reply = manager.chunk(id(1), owner, "", 150000, 4000, tail, false);
      check(reply.status == 409 && reply.body["received"] == 100000, "a chunk at the wrong offset is refused with the offset to resume from");
      reply = manager.chunk(id(1), "owner-b", "", 150000, 100000, tail, true);
      check(reply.status == 404, "another client cannot write into the transfer");
      reply = manager.chunk(id(1), owner, "", 150000, 100000, tail, true);
      check(reply.status == 200 && reply.body["state"] == "done" && reply.body["name"] == name, "the last chunk publishes the file under its name");
      check(exists(first) && !exists(first + L".part") && read_file(first) == content, "the published file holds exactly what was sent");
      reply = manager.chunk(id(1), owner, "", 150000, 100000, tail, true);
      check(reply.status == 200 && reply.body["state"] == "done", "a repeated last chunk gets the same answer");

      reply = manager.chunk(id(2), owner, name, -1, 0, content, true);
      check(reply.status == 200 && reply.body["state"] == "done" && host_upload::from_utf8(reply.body["name"].get<std::string>()) == numbered_name(wide_name, 1),
            "a second file of the same name is numbered, without a declared size");
      check(exists(second) && read_file(second) == content && read_file(first) == content, "and the first one is untouched");
      DeleteFileW(second.c_str());

      reply = manager.chunk(id(3), owner, name, 150000, 0, head, false);
      check(reply.status == 200 && exists(second + L".part"), "a third transfer starts");
      manager.discard(id(3), owner);
      check(!exists(second + L".part") && !exists(second), "discarding it removes the partial file");

      reply = manager.chunk(id(4), owner, name, 150000, 0, head, false);
      reply = manager.chunk(id(5), owner, name, 150000, 0, head, false);
      check(reply.status == 200, "a new transfer replaces an unfinished one from the same client");
      reply = manager.chunk(id(4), owner, "", 150000, 100000, tail, true);
      check(reply.status == 404, "and the replaced one is gone");

      reply = manager.chunk(id(6), owner, name, 10, 0, head, false);
      check(reply.status == 400, "more bytes than the declared size are refused");
      reply = manager.chunk(id(7), owner, name, 150000, 0, head, true);
      check(reply.status == 400, "a last chunk short of the declared size is refused");
      reply = manager.chunk(id(8), owner, "\xff\xfe", -1, 0, head, true);
      check(reply.status == 400, "a name that is not UTF-8 is refused");
      reply = manager.chunk(id(9), owner, name, -1, 0, std::string(host_upload::max_chunk + 1, 'x'), true);
      check(reply.status == 413, "an oversized chunk is refused");
      reply = manager.chunk(id(10), owner, name, 0, 0, std::string_view {}, true);
      check(reply.status == 200 && reply.body["state"] == "done" && reply.body["received"] == 0, "an empty file is a file");
      DeleteFileW((downloads + L"\\" + host_upload::from_utf8(reply.body.value("name", std::string {}))).c_str());
    }
  }
  // The manager is gone: nothing of an unfinished transfer may remain.
  DeleteFileW(first.c_str());
  WIN32_FIND_DATAW found {};
  const HANDLE search = FindFirstFileW((downloads + L"\\moonlight-upload-check-" + host_upload::from_utf8(tag) + L"*").c_str(), &found);
  check(search == INVALID_HANDLE_VALUE, "no file of these checks is left in Downloads");
  if (search != INVALID_HANDLE_VALUE) {
    do {
      std::printf("left over: %ls\n", found.cFileName);
      DeleteFileW((downloads + L"\\" + found.cFileName).c_str());
    } while (FindNextFileW(search, &found));
    FindClose(search);
  }

  if (failures) {
    std::printf("%d check(s) failed\n", failures);
    return 1;
  }
  std::printf("host upload checks passed\n");
  return 0;
}
