#pragma once
// Application-owned runtime data stays inside portable_config. Never fall back
// to the user's profile if the installation directory is read-only.
#include <windows.h>
#include <shlobj.h>
#include <filesystem>
#include <string>
#include <algorithm>
#include <cwctype>
namespace viewer_paths {
inline std::filesystem::path moduleDirectory(){
    HMODULE module=nullptr;
    if(!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS|GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,reinterpret_cast<LPCWSTR>(&moduleDirectory),&module))return {};
    wchar_t path[32768];DWORD n=GetModuleFileNameW(module,path,32768);
    return n&&n<32768?std::filesystem::path(path).parent_path():std::filesystem::path{};
}
inline std::filesystem::path cacheRoot(){auto dir=moduleDirectory();return dir.empty()?dir:dir.parent_path()/L"cache";}
inline std::filesystem::path ensure(const std::filesystem::path& path){
    if(path.empty())return {};
    std::error_code error;std::filesystem::create_directories(path,error);
    return error?std::filesystem::path{}:path;
}
inline std::wstring normalized(const std::filesystem::path& path){
    if(path.empty())return {};
    HANDLE h=CreateFileW(path.c_str(),0,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,nullptr,OPEN_EXISTING,FILE_FLAG_BACKUP_SEMANTICS,nullptr);
    std::wstring result;wchar_t buffer[32768];
    if(h!=INVALID_HANDLE_VALUE){DWORD n=GetFinalPathNameByHandleW(h,buffer,32768,FILE_NAME_NORMALIZED|VOLUME_NAME_DOS);CloseHandle(h);if(n&&n<32768)result.assign(buffer,n);}
    if(result.empty()){DWORD n=GetFullPathNameW(path.c_str(),32768,buffer,nullptr);if(n&&n<32768)result.assign(buffer,n);}
    if(result.rfind(L"\\\\?\\UNC\\",0)==0)result=L"\\\\"+result.substr(8);
    else if(result.rfind(L"\\\\?\\",0)==0)result.erase(0,4);
    std::replace(result.begin(),result.end(),L'/',L'\\');
    while(result.size()>3&&result.back()==L'\\')result.pop_back();
    std::transform(result.begin(),result.end(),result.begin(),[](wchar_t c){return std::towlower(c);});return result;
}
inline bool within(const std::wstring& path,const std::wstring& root){return !root.empty()&&(path==root||(path.size()>root.size()&&path.compare(0,root.size(),root)==0&&path[root.size()]==L'\\'));}
inline bool internal(const std::filesystem::path& path){
    auto input=normalized(path);if(input.empty())return true;
    auto root=cacheRoot();if(root.empty())return true;
    if(within(input,normalized(root)))return true;
    // Also exclude the retired cache while it is being migrated.
    wchar_t local[MAX_PATH]{};
    return SUCCEEDED(SHGetFolderPathW(nullptr,CSIDL_LOCAL_APPDATA,nullptr,0,local))&&within(input,normalized(std::filesystem::path(local)/L"mpv-viewer"));
}
}
