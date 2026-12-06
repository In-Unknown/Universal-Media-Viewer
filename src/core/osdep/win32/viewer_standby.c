/* SPDX-License-Identifier: LGPL-2.1-or-later */
#include <windows.h>
#include <stdint.h>
#include <stdio.h>
#include "osdep/io.h"
#include "mpv_talloc.h"
#include "viewer_standby.h"
#include "viewer_open_protocol.h"

struct viewer_standby {
    HANDLE guard, claimed;
    char *path;
};

struct viewer_standby *viewer_standby_parse(void *parent, const char *args)
{
    unsigned long long guard, claimed;
    char tail;
    DWORD flags;
    if (sscanf(args, "%llu,%llu%c", &guard, &claimed, &tail) != 2 ||
        !GetHandleInformation((HANDLE)(uintptr_t)guard, &flags) ||
        !GetHandleInformation((HANDLE)(uintptr_t)claimed, &flags))
        return NULL;
    struct viewer_standby *s = talloc_zero(parent, struct viewer_standby);
    s->guard = (HANDLE)(uintptr_t)guard;
    s->claimed = (HANDLE)(uintptr_t)claimed;
    SetHandleInformation(s->guard, HANDLE_FLAG_INHERIT, 0);
    SetHandleInformation(s->claimed, HANDLE_FLAG_INHERIT, 0);
    return s;
}

static LRESULT CALLBACK open_file(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg != WM_COPYDATA)
        return DefWindowProcW(hwnd, msg, wp, lp);
    struct viewer_standby *s = (void *)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
    const COPYDATASTRUCT *data = (const void *)lp;
    if (!s || s->path || !data || data->dwData != UMV_OPEN_FILE ||
        !data->lpData || data->cbData < sizeof(wchar_t) ||
        data->cbData % sizeof(wchar_t) || data->cbData > 32768 * sizeof(wchar_t))
        return FALSE;
    const wchar_t *path = data->lpData;
    size_t n = data->cbData / sizeof(wchar_t) - 1;
    if (path[n] || !umv_local_open_path(path, n))
        return FALSE;
    s->path = mp_to_utf8(s, path);
    return s->path != NULL;
}

char *viewer_wait_for_open(struct viewer_standby *s)
{
    HINSTANCE instance = GetModuleHandleW(NULL);
    WNDCLASSW cls = {.lpfnWndProc = open_file, .hInstance = instance,
                     .lpszClassName = UMV_READY_CLASS};
    wchar_t image[32768];
    DWORD n = GetModuleFileNameW(NULL, image, 32768);
    HWND hwnd = NULL;
    if (n && n < 32768 && RegisterClassW(&cls)) {
        hwnd = CreateWindowExW(0, UMV_READY_CLASS, image, 0, 0, 0, 0, 0,
                               HWND_MESSAGE, NULL, instance, NULL);
    }
    if (hwnd) {
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)s);
        while (!s->path && MsgWaitForMultipleObjects(1, &s->guard, FALSE, INFINITE,
                                                      QS_ALLINPUT) == WAIT_OBJECT_0 + 1) {
            MSG msg;
            while (!s->path && PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE))
                DispatchMessageW(&msg);
        }
        DestroyWindow(hwnd);
    }
    if (s->path)
        SetEvent(s->claimed);
    CloseHandle(s->guard);
    CloseHandle(s->claimed);
    return s->path;
}
