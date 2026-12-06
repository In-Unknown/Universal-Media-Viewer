// Event loop only. Policy loading and registry repair are independent modules.
#ifndef UNICODE
#define UNICODE
#endif
#define _UNICODE
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <shellapi.h>
#include <shlobj.h>
#include <sddl.h>
#include <filesystem>
#include <fstream>
#include <string>
#include <vector>
#include "association-policy.h"
#include "association-registry.h"
#include "association-backend.h"
#include "standby-player.h"
namespace {
std::filesystem::path directory(){wchar_t path[32768];DWORD n=GetModuleFileNameW(nullptr,path,32768);if(!n||n>=32768)return {};return std::filesystem::path(path).parent_path();}
std::wstring userId(){HANDLE token=nullptr;if(!OpenProcessToken(GetCurrentProcess(),TOKEN_QUERY,&token))return {};DWORD bytes=0;GetTokenInformation(token,TokenUser,nullptr,0,&bytes);std::vector<BYTE> data(bytes);bool ok=GetTokenInformation(token,TokenUser,data.data(),bytes,&bytes)!=0;CloseHandle(token);if(!ok)return {};LPWSTR sid=nullptr;if(!ConvertSidToStringSidW(reinterpret_cast<TOKEN_USER*>(data.data())->User.Sid,&sid))return {};std::wstring result=sid;LocalFree(sid);return result;}
std::string utf8(const std::wstring& text){int n=WideCharToMultiByte(CP_UTF8,0,text.data(),int(text.size()),nullptr,0,nullptr,nullptr);std::string result(n,0);WideCharToMultiByte(CP_UTF8,0,text.data(),int(text.size()),result.data(),n,nullptr,nullptr);return result;}
void removeOwnedValue(const std::wstring& path,const wchar_t* name,const std::wstring& expected){
    HKEY key=nullptr;if(RegOpenKeyExW(HKEY_CURRENT_USER,path.c_str(),0,KEY_QUERY_VALUE|KEY_SET_VALUE,&key)!=ERROR_SUCCESS)return;
    DWORD type=0,bytes=0;LONG status=RegQueryValueExW(key,name,nullptr,&type,nullptr,&bytes);
    if(status==ERROR_SUCCESS&&type==REG_SZ&&bytes<=65536){
        std::vector<wchar_t> value(bytes/sizeof(wchar_t)+1);
        if(RegQueryValueExW(key,name,nullptr,nullptr,reinterpret_cast<BYTE*>(value.data()),&bytes)==ERROR_SUCCESS&&
           !_wcsicmp(value.data(),expected.c_str()))RegDeleteValueW(key,name);
    }
    RegCloseKey(key);
}
void requestCleanupTask(const std::wstring& name){
    wchar_t systemDir[MAX_PATH];
    const auto length=GetSystemDirectoryW(systemDir,MAX_PATH);
    if(length && length<MAX_PATH){
        const auto scheduler=std::filesystem::path(systemDir)/L"schtasks.exe";
        std::wstring args=L"schtasks.exe /Run /TN \""+name+L"\"";
        STARTUPINFOW startup{};startup.cb=sizeof(startup);
        PROCESS_INFORMATION child{};
        if(CreateProcessW(scheduler.c_str(),args.data(),nullptr,nullptr,FALSE,CREATE_NO_WINDOW,nullptr,systemDir,&startup,&child)){
            CloseHandle(child.hThread);CloseHandle(child.hProcess);
        }
    }
}
// Repeated opens normally need only a registry read and an event lookup.
// Only the first open after installation, or a stopped watcher, needs PowerShell.
int ensureMaintenance(const std::filesystem::path& dir,const std::wstring& sid,const std::wstring& stem){
    HANDLE lock=CreateMutexW(nullptr,FALSE,(stem+L"-bootstrap").c_str());
    if(!lock)return 1;
    const DWORD held=WaitForSingleObject(lock,INFINITE);
    if(held!=WAIT_OBJECT_0 && held!=WAIT_ABANDONED){CloseHandle(lock);return 1;}
    const auto marker=dir.parent_path()/L"cache"/L"associations"/(L"bootstrap-v1-"+sid);
    const auto expected=L"\""+(dir/L"media-association-guard.exe").wstring()+L"\" --watch";
    HANDLE watch=OpenEventW(SYNCHRONIZE,FALSE,(stem+L"-stop").c_str());
    const bool ready=watch && GetFileAttributesW(marker.c_str())!=INVALID_FILE_ATTRIBUTES &&
        !_wcsicmp(associations::readValue(HKEY_CURRENT_USER,L"Software\\Microsoft\\Windows\\CurrentVersion\\Run",L"UMV Associations").c_str(),expected.c_str());
    if(watch)CloseHandle(watch);
    DWORD code=0;
    if(!ready){
        wchar_t sys[MAX_PATH];
        const auto len=GetSystemDirectoryW(sys,MAX_PATH);
        code=1;
        if(len && len<MAX_PATH){
            auto shell=std::filesystem::path(sys)/L"WindowsPowerShell"/L"v1.0"/L"powershell.exe";
            auto cmd=L"\""+shell.wstring()+L"\" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File \""+
                     (dir/L"install-association-guard.ps1").wstring()+L"\" -Bootstrap";
            STARTUPINFOW si{};si.cb=sizeof(si);
            PROCESS_INFORMATION pi{};
            if(CreateProcessW(shell.c_str(),cmd.data(),nullptr,nullptr,FALSE,CREATE_NO_WINDOW,nullptr,sys,&si,&pi)){
                CloseHandle(pi.hThread);
                WaitForSingleObject(pi.hProcess,INFINITE);
                GetExitCodeProcess(pi.hProcess,&code);
                CloseHandle(pi.hProcess);
            }
        }
    }
    ReleaseMutex(lock);CloseHandle(lock);
    return code==0?0:1;
}
void cleanupRemovedPlayer(const std::filesystem::path& dir,const associations::Policy* policy){
    const auto root=dir.parent_path().parent_path();
    const auto command=L"\""+(root/L"umv.exe").wstring()+L"\" -- \"%1\"";
    removeOwnedValue(L"Software\\Microsoft\\Windows\\CurrentVersion\\Run",L"UMV Associations",L"\""+(dir/L"media-association-guard.exe").wstring()+L"\" --watch");
    if(!policy||_wcsicmp(associations::readValue(HKEY_CURRENT_USER,L"Software\\Classes\\"+policy->progId+L"\\shell\\open\\command",L"").c_str(),command.c_str()))return;
    for(const auto& id:policy->accepted){
        auto base=L"Software\\Classes\\"+id;
        if(!_wcsicmp(associations::readValue(HKEY_CURRENT_USER,base+L"\\shell\\open\\command",L"").c_str(),command.c_str())){
            auto location=associations::readValue(HKEY_CURRENT_USER,base+L"\\shell\\open\\DropTarget",L"CLSID");
            if(location==policy->openSelection){
                removeOwnedValue(base+L"\\shell\\open\\DropTarget",L"CLSID",location);
                removeOwnedValue(base+L"\\shell\\open",L"MultiSelectModel",L"Player");
            }
            removeOwnedValue(base+L"\\shell\\open\\command",L"",command);
            if(id!=L"mpv.exe" && id!=L"Applications\\mpv.exe")
                removeOwnedValue(base+L"\\Application",L"ApplicationName",L"通用媒体视听器");
            if(id==L"io.mpv.file" || id==L"Applications\\umv.exe")
                removeOwnedValue(base,L"FriendlyAppName",L"通用媒体视听器");
            removeOwnedValue(base+L"\\DefaultIcon",L"",L"%1");
            removeOwnedValue(base+L"\\shellex\\IconHandler",L"",policy->icon);
        }
    }
    auto selectionServer=L"Software\\Classes\\CLSID\\"+policy->openSelection+L"\\InprocServer32";
    if(!_wcsicmp(associations::readValue(HKEY_CURRENT_USER,selectionServer,L"").c_str(),(dir/policy->iconProvider).c_str())){
        removeOwnedValue(selectionServer,L"",(dir/policy->iconProvider).wstring());
        removeOwnedValue(selectionServer,L"ThreadingModel",L"Apartment");
    }
    removeOwnedValue(L"Software\\RegisteredApplications",L"通用媒体视听器",L"Software\\mpv-viewer\\Capabilities");
    removeOwnedValue(L"Software\\RegisteredApplications",L"mpv Viewer",L"Software\\mpv-viewer\\Capabilities");
    removeOwnedValue(L"Software\\mpv-viewer\\Capabilities",L"ApplicationName",L"通用媒体视听器");
    removeOwnedValue(L"Software\\mpv-viewer\\Capabilities",L"ApplicationDescription",L"Universal Media Viewer (UMV)");
    for(const auto& format:policy->formats){
        const auto& ext=format.first;const auto& kind=format.second;
        const auto cls=L"Software\\Classes\\."+ext;
        if(!_wcsicmp(associations::readValue(HKEY_CURRENT_USER,cls,L"").c_str(),policy->progId.c_str())){
            removeOwnedValue(cls,L"",policy->progId);
            removeOwnedValue(cls,L"PerceivedType",kind);
            removeOwnedValue(cls,L"mpv-viewer-kind",kind);
            removeOwnedValue(cls,L"TypeOverlay",L"");
            removeOwnedValue(cls+L"\\OpenWithProgids",policy->progId.c_str(),L"");
        }
        for(const auto& base:{cls,L"Software\\Classes\\SystemFileAssociations\\."+ext}){
            removeOwnedValue(base+L"\\shellex\\IconHandler",L"",policy->icon);
            const auto thumb=base+L"\\shellex\\"+policy->thumbnailInterface;
            removeOwnedValue(thumb,L"",policy->thumbnail);
            removeOwnedValue(thumb,L"",policy->nativeThumbnail);
            removeOwnedValue(thumb,L"",policy->svgThumbnail);
        }
        removeOwnedValue(L"Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\FileExts\\."+ext,L"ProgId",policy->progId);
        removeOwnedValue(L"Software\\Classes\\Applications\\umv.exe\\SupportedTypes",(L"."+ext).c_str(),L"");
        removeOwnedValue(L"Software\\mpv-viewer\\Capabilities\\FileAssociations",(L"."+ext).c_str(),policy->progId);
    }
    SHChangeNotify(SHCNE_ASSOCCHANGED,SHCNF_IDLIST|SHCNF_FLUSHNOWAIT,nullptr,nullptr);
}
struct Runner {
    std::filesystem::path dir;
    std::filesystem::file_time_type formatsTime{},policyTime{};
    std::unique_ptr<associations::Policy> policy;
    associations::RepairState repairState;
    bool stateLoaded=false;
    uint64_t checks=0,totalChanges=0;
    bool run(){
        ++checks;associations::Result result;std::string error;
        auto folder=dir.parent_path()/L"cache/associations";
        if(!stateLoaded){
            stateLoaded=true;
            try{auto saved=associations::readJson(folder/L"association-repair-state.json");for(auto item=saved->child;item;item=item->next)if(cJSON_IsString(item)&&item->string)repairState.blocked[associations::ascii(item->string)]=associations::ascii(item->valuestring);}catch(...){}
        }
        try {
            auto f=std::filesystem::last_write_time(dir/L"media-formats.json"),p=std::filesystem::last_write_time(dir/L"shell-policy.json");
            if(!policy||formatsTime!=f||policyTime!=p){auto next=std::make_unique<associations::Policy>(associations::Policy::load(dir));policy=std::move(next);formatsTime=f;policyTime=p;}
            associations::Registry registry;result=registry.apply(*policy,dir);totalChanges+=result.changes;
            // Drop obsolete failure records when Windows now resolves correctly,
            // or when the format was removed from the managed policy.
            for(auto it=repairState.blocked.begin();it!=repairState.blocked.end();){
                bool unresolved=false;for(const auto& item:result.defaults)if(item.first==it->first){unresolved=true;break;}
                if(!unresolved)it=repairState.blocked.erase(it);else ++it;
            }
            std::vector<std::wstring> pending;
            for(const auto& item:result.defaults){
                if(repairState.permit(item.first,item.second))pending.push_back(item.first);
                else result.failures.push_back({L"."+item.first,ERROR_RETRY,"Default backend did not persist; automatic retries suspended"});
            }
            if(!pending.empty()){
                DWORD code=associations::setDefaults(dir,pending);
                // The backend runs in another process. Invalidate this process's
                // Shell association cache before checking its effective result.
                SHChangeNotify(SHCNE_ASSOCCHANGED,SHCNF_IDLIST|SHCNF_FLUSHNOWAIT,nullptr,nullptr);
                for(const auto& ext:pending){
                    wchar_t executable[32768]{};DWORD size=32768;HRESULT query=AssocQueryStringW(ASSOCF_NONE,ASSOCSTR_EXECUTABLE,(L"."+ext).c_str(),L"open",executable,&size);
                    if(SUCCEEDED(query)&&!_wcsicmp(executable,(dir.parent_path().parent_path()/L"umv.exe").c_str())){repairState.blocked.erase(ext);++result.changes;++totalChanges;}
                    else{for(const auto& item:result.defaults)if(item.first==ext)repairState.blocked[ext]=item.second;result.failures.push_back({L"."+ext,LONG(code?code:ERROR_RETRY),"Default backend verification failed"});}
                }
            }
        }catch(const std::exception& e){error=e.what();}
        // Status is outside the watched windows directory. Failed repairs
        // are reported, not retried in a busy loop or disguised as success.
        {
            std::error_code ec;std::filesystem::create_directories(folder,ec);
            auto status=folder/L"association-status.json",pending=folder/L"association-status.pending";
            auto json=associations::Json(cJSON_CreateObject(),cJSON_Delete);cJSON_AddNumberToObject(json.get(),"pid",GetCurrentProcessId());cJSON_AddNumberToObject(json.get(),"checks",double(checks));cJSON_AddNumberToObject(json.get(),"changes",result.changes);cJSON_AddNumberToObject(json.get(),"total_changes",double(totalChanges));
            cJSON_AddNumberToObject(json.get(),"formats",policy?double(policy->formats.size()):0);cJSON_AddBoolToObject(json.get(),"ok",error.empty()&&result.failures.empty());cJSON_AddStringToObject(json.get(),"error",error.c_str());
            auto failures=cJSON_AddArrayToObject(json.get(),"failures");for(const auto& failure:result.failures){auto item=cJSON_CreateObject();cJSON_AddStringToObject(item,"key",utf8(failure.key).c_str());cJSON_AddNumberToObject(item,"code",failure.code);cJSON_AddStringToObject(item,"reason",failure.reason.c_str());cJSON_AddItemToArray(failures,item);}
            char* text=cJSON_PrintUnformatted(json.get());if(text){{std::ofstream file(pending,std::ios::binary);file<<text;}cJSON_free(text);MoveFileExW(pending.c_str(),status.c_str(),MOVEFILE_REPLACE_EXISTING);}
            auto saved=associations::Json(cJSON_CreateObject(),cJSON_Delete);for(const auto& item:repairState.blocked)cJSON_AddStringToObject(saved.get(),utf8(item.first).c_str(),utf8(item.second).c_str());
            text=cJSON_PrintUnformatted(saved.get());if(text){std::ofstream file(folder/L"association-repair-state.json",std::ios::binary);file<<text;cJSON_free(text);}
        }
        return error.empty()&&result.failures.empty();
    }
};
}
int WINAPI wWinMain(HINSTANCE,HINSTANCE,PWSTR,int){
    auto dir=directory();auto sid=userId();if(dir.empty()||sid.empty())return 1;
    int argc=0;LPWSTR* argv=CommandLineToArgvW(GetCommandLineW(),&argc);
    std::wstring mode=argc>1?argv[1]:L"--once";
    std::filesystem::path removedRoot=argc==3?argv[2]:L"";
    LocalFree(argv);
    if(mode==L"--cleanup-removed"){
        if(!removedRoot.is_absolute() || removedRoot==removedRoot.root_path())return 2;
        if(GetFileAttributesW((removedRoot/L"umv.exe").c_str())!=INVALID_FILE_ATTRIBUTES)return 1;
        const DWORD error=GetLastError();
        if(error!=ERROR_FILE_NOT_FOUND && error!=ERROR_PATH_NOT_FOUND)return 1;
        try{
            const auto policy=associations::Policy::load(dir);
            cleanupRemovedPlayer(removedRoot/L"portable_config"/L"windows",&policy);
            return 0;
        }catch(const std::exception&){return 1;}
    }
    auto stem=L"Local\\mpv-media-association-"+sid;
    if(mode==L"--bootstrap")return ensureMaintenance(dir,sid,stem);
    if(mode==L"--stop"){HANDLE event=OpenEventW(EVENT_MODIFY_STATE,FALSE,(stem+L"-stop").c_str());if(event){SetEvent(event);CloseHandle(event);}return 0;}
    Runner runner;runner.dir=dir;
    if(mode==L"--once")return runner.run()?0:1;
    if(mode!=L"--watch")return 2;
    HANDLE mutex=CreateMutexW(nullptr,FALSE,(stem+L"-owner").c_str());if(!mutex)return 1;
    DWORD ownership=WaitForSingleObject(mutex,5000);if(ownership!=WAIT_OBJECT_0&&ownership!=WAIT_ABANDONED){CloseHandle(mutex);return 1;}
    HANDLE events[5]={CreateEventW(nullptr,TRUE,FALSE,(stem+L"-stop").c_str()),CreateEventW(nullptr,FALSE,FALSE,nullptr),CreateEventW(nullptr,FALSE,FALSE,nullptr),CreateEventW(nullptr,FALSE,FALSE,nullptr),FindFirstChangeNotificationW(dir.c_str(),FALSE,FILE_NOTIFY_CHANGE_LAST_WRITE|FILE_NOTIFY_CHANGE_FILE_NAME)};
    HKEY keys[3]{};const wchar_t* paths[]={L"Software\\Classes",L"Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\FileExts",L"Software\\mpv-viewer"};bool ok=true;
    for(int i=0;i<4;++i)if(!events[i]||events[i]==INVALID_HANDLE_VALUE)ok=false;
    DWORD eventCount=events[4]&&events[4]!=INVALID_HANDLE_VALUE?5:4;
    for(int i=0;i<3&&ok;++i)if(RegCreateKeyExW(HKEY_CURRENT_USER,paths[i],0,nullptr,0,KEY_NOTIFY,nullptr,&keys[i],nullptr)!=ERROR_SUCCESS)ok=false;
    if(ok){
        std::thread standbyThread(standby::supervise, dir.parent_path().parent_path(), events[0]);
        for(int i=0;i<3;++i)RegNotifyChangeKeyValue(keys[i],TRUE,REG_NOTIFY_CHANGE_NAME|REG_NOTIFY_CHANGE_LAST_SET,events[i+1],TRUE);
        auto player=dir.parent_path().parent_path()/L"umv.exe";ULONGLONG missingSince=0;
        if(GetFileAttributesW(player.c_str())!=INVALID_FILE_ATTRIBUTES)runner.run();
        while(true){DWORD result=WaitForMultipleObjects(eventCount,events,FALSE,5000);if(result==WAIT_OBJECT_0||result==WAIT_FAILED)break;
            if(GetFileAttributesW(player.c_str())==INVALID_FILE_ATTRIBUTES){
                const DWORD error=GetLastError();
                if((error!=ERROR_FILE_NOT_FOUND && error!=ERROR_PATH_NOT_FOUND) ||
                   GetFileAttributesW(player.root_path().c_str())==INVALID_FILE_ATTRIBUTES){
                    missingSince=0;
                    continue;
                }
                if(!missingSince)missingSince=GetTickCount64();
                if(GetTickCount64()-missingSince>=5000){
                    cleanupRemovedPlayer(dir,runner.policy.get());
                    requestCleanupTask(L"UMV Explorer association notifications");
                    requestCleanupTask(L"UMV portable cleanup "+sid);
                    break;
                }
                continue;
            }
            missingSince=0;
            if(result==WAIT_TIMEOUT)continue;
            int index=int(result-WAIT_OBJECT_0)-1;if(index<0||index>3)break;
            if(index==3){if(!FindNextChangeNotification(events[4])){FindCloseChangeNotification(events[4]);events[4]=INVALID_HANDLE_VALUE;eventCount=4;continue;}}
            else if(RegNotifyChangeKeyValue(keys[index],TRUE,REG_NOTIFY_CHANGE_NAME|REG_NOTIFY_CHANGE_LAST_SET,events[index+1],TRUE)!=ERROR_SUCCESS)break;
            if(WaitForSingleObject(events[0],100)==WAIT_OBJECT_0)break;
            runner.run();
        }
        SetEvent(events[0]);
        standbyThread.join();
    }
    for(auto key:keys)if(key)RegCloseKey(key);
    for(int i=0;i<4;++i)if(events[i])CloseHandle(events[i]);
    if(events[4]!=INVALID_HANDLE_VALUE)FindCloseChangeNotification(events[4]);
    ReleaseMutex(mutex);CloseHandle(mutex);return ok?0:1;
}
