/* SPDX-License-Identifier: LGPL-2.1-or-later */
#pragma once
#include <stdbool.h>
#include <wchar.h>

#define UMV_READY_CLASS L"UMV.ReadyForFile.1"
#define UMV_READY_EXE L"umv-standby.exe"
#define UMV_OPEN_FILE 0x554d5601u

// Only accept a literal local DOS path. All other Shell selections use the
// ordinary command line, including UNC paths. No player commands are accepted.
static inline bool umv_local_open_path(const wchar_t *s, size_t n)
{
    return n > 3 && n < 32768 &&
           ((s[0] >= L'A' && s[0] <= L'Z') || (s[0] >= L'a' && s[0] <= L'z')) &&
           s[1] == L':' && s[2] == L'\\' && !wmemchr(s + 2, L':', n - 2) &&
           !wmemchr(s, L'\0', n);
}
