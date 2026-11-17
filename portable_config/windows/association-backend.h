#pragma once
// Replaceable default-application backend. The watcher never implements hashes.
#include <windows.h>
#include <filesystem>
#include <string>
#include <vector>
namespace associations {
inline std::wstring quoteArgument(const std::wstring& text){std::wstring out=L"\"";unsigned slashes=0;for(wchar_t c:text){if(c==L'\\'){++slashes;continue;}out.append(slashes*(c==L'"'?2:1),L'\\');slashes=0;if(c==L'"')out+=L'\\';out+=c;}out.append(slashes*2,L'\\');return out+L"\"";}
inline DWORD setDefaults(const std::filesystem::path& directory,const std::vector<std::wstring>& extensions){
    if(extensions.empty())return 0;
    wchar_t windows[MAX_PATH];if(!GetWindowsDirectoryW(windows,MAX_PATH))return GetLastError();
    auto exe=std::filesystem::path(windows)/L"System32/WindowsPowerShell/v1.0/powershell.exe";
    std::wstring csv;for(const auto& ext:extensions){if(!csv.empty())csv+=L",";csv+=ext;}
    auto command=quoteArgument(exe.wstring())+L" -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "+quoteArgument((directory/L"set-default-associations.ps1").wstring())+L" -ExtensionsCsv "+quoteArgument(csv);
    STARTUPINFOW startup{};startup.cb=sizeof(startup);PROCESS_INFORMATION process{};
    if(!CreateProcessW(exe.c_str(),command.data(),nullptr,nullptr,FALSE,CREATE_NO_WINDOW|CREATE_SUSPENDED,nullptr,nullptr,&startup,&process))return GetLastError();
    HANDLE job=CreateJobObjectW(nullptr,nullptr);JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};limits.BasicLimitInformation.LimitFlags=JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if(!job||!SetInformationJobObject(job,JobObjectExtendedLimitInformation,&limits,sizeof(limits))||!AssignProcessToJobObject(job,process.hProcess)){
        DWORD error=GetLastError();TerminateProcess(process.hProcess,error);CloseHandle(process.hThread);CloseHandle(process.hProcess);if(job)CloseHandle(job);return error?error:ERROR_GEN_FAILURE;
    }
    if(ResumeThread(process.hThread)==DWORD(-1)){DWORD error=GetLastError();CloseHandle(process.hThread);CloseHandle(job);CloseHandle(process.hProcess);return error;}
    CloseHandle(process.hThread);DWORD exit=1;
    DWORD waited=WaitForSingleObject(process.hProcess,60000);
    if(waited!=WAIT_OBJECT_0){exit=waited==WAIT_TIMEOUT?ERROR_TIMEOUT:GetLastError();TerminateProcess(process.hProcess,exit);WaitForSingleObject(process.hProcess,2000);}
    else if(!GetExitCodeProcess(process.hProcess,&exit))exit=GetLastError();
    CloseHandle(process.hProcess);if(job)CloseHandle(job);return exit;
}
}
