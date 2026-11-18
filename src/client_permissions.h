// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <cstdint>
namespace client_permissions {
  // Apollo's persisted wire values. Keep the numerical contract during import.
  constexpr uint32_t controller=0x100, touch=0x200, pen=0x400, mouse=0x800, keyboard=0x1000;
  constexpr uint32_t clipboard_set=0x10000, clipboard_read=0x20000, file_upload=0x40000, file_download=0x80000, server_command=0x100000;
  constexpr uint32_t list=0x1000000, view=0x2000000, launch=0x4000000;
  constexpr uint32_t inputs=controller|touch|pen|mouse|keyboard;
  constexpr uint32_t actions=list|view|launch;
  constexpr uint32_t operations=clipboard_set|clipboard_read|file_upload|file_download|server_command;
  constexpr uint32_t all=inputs|actions|operations;
  constexpr uint32_t default_client=inputs|actions;
  constexpr bool any(uint32_t granted,uint32_t requested) { return (granted&requested)!=0; }
}
