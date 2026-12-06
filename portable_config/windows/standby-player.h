// One renderer per interactive desktop. Once claimed it becomes an ordinary
// independent player. The guard only supervises its unclaimed successor.
#pragma once
#include <windows.h>
#include <filesystem>
#include <thread>
#include <vector>
#include "../../src/core/osdep/win32/viewer_open_protocol.h"

namespace standby {
inline HANDLE start(const std::filesystem::path& exe, HANDLE guard, HANDLE claimed)
{
    STARTUPINFOEXW si{};
    si.StartupInfo.cb = sizeof(si);
    SIZE_T size = 0;
    InitializeProcThreadAttributeList(nullptr, 1, 0, &size);
    std::vector<BYTE> storage(size);
    si.lpAttributeList = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(storage.data());
    if (!InitializeProcThreadAttributeList(si.lpAttributeList, 1, 0, &size))
        return nullptr;
    HANDLE inherited[] = {guard, claimed};
    PROCESS_INFORMATION pi{};
    auto args = L"\"" + exe.wstring() + L"\" --umv-standby=" +
        std::to_wstring(reinterpret_cast<uintptr_t>(guard)) + L"," +
        std::to_wstring(reinterpret_cast<uintptr_t>(claimed));
    if (UpdateProcThreadAttribute(si.lpAttributeList, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
                                  inherited, sizeof(inherited), nullptr, nullptr)) {
        // The interactive shell owns the open action. Never start a media
        // renderer with an installer's higher integrity level on its behalf.
        DWORD pid = 0;
        GetWindowThreadProcessId(GetShellWindow(), &pid);
        HANDLE explorer = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
        HANDLE shellToken = nullptr, ownToken = nullptr;
        TOKEN_STATISTICS a{}, b{};
        DWORD used = 0;
        if (explorer && OpenProcessToken(explorer, TOKEN_QUERY | TOKEN_DUPLICATE, &shellToken) &&
            OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &ownToken) &&
            GetTokenInformation(shellToken, TokenStatistics, &a, sizeof(a), &used) &&
            GetTokenInformation(ownToken, TokenStatistics, &b, sizeof(b), &used)) {
            DWORD flags = EXTENDED_STARTUPINFO_PRESENT | CREATE_NO_WINDOW;
            if (a.AuthenticationId.LowPart == b.AuthenticationId.LowPart &&
                a.AuthenticationId.HighPart == b.AuthenticationId.HighPart) {
                CreateProcessW(exe.c_str(), args.data(), nullptr, nullptr, TRUE, flags,
                               nullptr, exe.parent_path().c_str(), &si.StartupInfo, &pi);
            } else {
                HANDLE primary = nullptr;
                if (DuplicateTokenEx(shellToken, TOKEN_QUERY | TOKEN_DUPLICATE | TOKEN_ASSIGN_PRIMARY,
                                     nullptr, SecurityImpersonation, TokenPrimary, &primary)) {
                    CreateProcessAsUserW(primary, exe.c_str(), args.data(), nullptr, nullptr,
                                         TRUE, flags, nullptr, exe.parent_path().c_str(),
                                         &si.StartupInfo, &pi);
                    CloseHandle(primary);
                }
            }
        }
        if (ownToken) CloseHandle(ownToken);
        if (shellToken) CloseHandle(shellToken);
        if (explorer) CloseHandle(explorer);
    }
    DeleteProcThreadAttributeList(si.lpAttributeList);
    if (pi.hThread) CloseHandle(pi.hThread);
    return pi.hProcess;
}

inline void supervise(std::filesystem::path root, HANDLE stop)
{
    SECURITY_ATTRIBUTES sa{sizeof(sa), nullptr, TRUE};
    HANDLE guard = OpenProcess(SYNCHRONIZE, TRUE, GetCurrentProcessId());
    HANDLE claimed = CreateEventW(&sa, FALSE, FALSE, nullptr);
    if (guard && claimed) {
        auto exe = root / UMV_READY_EXE;
        while (WaitForSingleObject(stop, 0) == WAIT_TIMEOUT) {
            // Manual removal of the portable entry point must stay possible.
            HANDLE child = GetFileAttributesW((root / L"umv.exe").c_str()) == INVALID_FILE_ATTRIBUTES
                         ? nullptr : start(exe, guard, claimed);
            HANDLE events[] = {stop, claimed, child};
            DWORD why = child ? WaitForMultipleObjects(3, events, FALSE, INFINITE) : WAIT_FAILED;
            if (child) CloseHandle(child);
            if (why == WAIT_OBJECT_0) break;
            if (WaitForSingleObject(stop, why == WAIT_OBJECT_0 + 1 ? 300 : 30000) != WAIT_TIMEOUT)
                break;
        }
    }
    if (claimed) CloseHandle(claimed);
    if (guard) CloseHandle(guard);
}
}
