#pragma once
// Windows association operations. Receives policy; knows nothing about NCM.
#include <windows.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <string>
#include <vector>
#include "association-policy.h"
namespace associations {
struct Failure{std::wstring key;LONG code;std::string reason;};
struct Result{unsigned changes=0;std::vector<Failure> failures;std::vector<std::pair<std::wstring,std::wstring>> defaults;};
struct RepairState {
    std::map<std::wstring,std::pair<std::wstring,ULONGLONG>> attempts;
    std::map<std::wstring,std::wstring> blocked;
    bool permit(const std::wstring& ext,const std::wstring& choice){
        auto found=blocked.find(ext);if(found!=blocked.end()){if(found->second==choice)return false;blocked.erase(found);}
        auto previous=attempts.find(ext);auto now=GetTickCount64();
        if(previous!=attempts.end()&&previous->second.first==choice&&now-previous->second.second<10000){blocked[ext]=choice;return false;}
        attempts[ext]={choice,now};return true;
    }
};
inline std::wstring readValue(HKEY hive,const std::wstring& path,const wchar_t* name){
    HKEY key=nullptr;if(RegOpenKeyExW(hive,path.c_str(),0,KEY_QUERY_VALUE,&key)!=ERROR_SUCCESS)return {};
    DWORD type=0,bytes=0;LONG code=RegQueryValueExW(key,name,nullptr,&type,nullptr,&bytes);std::wstring value;
    if(code==ERROR_SUCCESS&&type==REG_SZ&&bytes<=65536){std::vector<wchar_t> buf(bytes/sizeof(wchar_t)+1);if(RegQueryValueExW(key,name,nullptr,nullptr,reinterpret_cast<BYTE*>(buf.data()),&bytes)==ERROR_SUCCESS)value=buf.data();}RegCloseKey(key);return value;
}
class Registry {
    Result result;
    void error(const std::wstring& path,LONG code,const std::string& reason="Windows registry operation failed"){result.failures.push_back({path,code,reason});}
public:
    void ensure(const std::wstring& path,const wchar_t* name,DWORD type,const BYTE* value,DWORD size){
        HKEY key=nullptr;LONG code=RegCreateKeyExW(HKEY_CURRENT_USER,path.c_str(),0,nullptr,0,KEY_QUERY_VALUE|KEY_SET_VALUE,nullptr,&key,nullptr);
        if(code!=ERROR_SUCCESS){error(path,code);return;}DWORD actualType=0,bytes=0;code=RegQueryValueExW(key,name,nullptr,&actualType,nullptr,&bytes);bool equal=false;
        if(code==ERROR_SUCCESS&&type==actualType&&bytes==size){std::vector<BYTE> buffer(bytes);equal=RegQueryValueExW(key,name,nullptr,nullptr,buffer.data(),&bytes)==ERROR_SUCCESS&&!memcmp(buffer.data(),value,size);}
        if(!equal){code=RegSetValueExW(key,name,0,type,value,size);if(code==ERROR_SUCCESS)++result.changes;else error(path,code);}RegCloseKey(key);
    }
    void text(const std::wstring& path,const wchar_t* name,const std::wstring& value){ensure(path,name,REG_SZ,reinterpret_cast<const BYTE*>(value.c_str()),DWORD((value.size()+1)*sizeof(wchar_t)));}
    void dword(const std::wstring& path,const wchar_t* name,DWORD value){ensure(path,name,REG_DWORD,reinterpret_cast<BYTE*>(&value),sizeof(value));}
    Result apply(const Policy& policy,const std::filesystem::path& directory){
        auto root=directory.parent_path().parent_path();auto command=L"\""+(root/L"umv.exe").wstring()+L"\" -- \"%1\"";
        const auto selectionServer=L"Software\\Classes\\CLSID\\"+policy.openSelection+L"\\InprocServer32";
        text(selectionServer,L"",(directory/policy.iconProvider).wstring());
        text(selectionServer,L"ThreadingModel",L"Apartment");
        for(const auto& id:policy.accepted){
            auto base=L"Software\\Classes\\"+id;
            if(id!=L"mpv.exe" && id!=L"Applications\\mpv.exe")
                text(base+L"\\Application",L"ApplicationName",L"通用媒体视听器");
            text(base+L"\\shell\\open\\command",L"",command);
            text(base+L"\\shell\\open",L"MultiSelectModel",L"Player");
            text(base+L"\\shell\\open\\DropTarget",L"CLSID",policy.openSelection);
            text(base+L"\\DefaultIcon",L"",L"%1");
            text(base+L"\\shellex\\IconHandler",L"",policy.icon);
        }
        const std::wstring capabilities=L"Software\\mpv-viewer\\Capabilities";
        text(L"Software\\RegisteredApplications",L"通用媒体视听器",capabilities);text(capabilities,L"ApplicationName",L"通用媒体视听器");text(capabilities,L"ApplicationDescription",L"Universal Media Viewer (UMV)");
        HKEY registered=nullptr;
        if(RegOpenKeyExW(HKEY_CURRENT_USER,L"Software\\RegisteredApplications",0,KEY_QUERY_VALUE|KEY_SET_VALUE,&registered)==ERROR_SUCCESS){
            if(readValue(HKEY_CURRENT_USER,L"Software\\RegisteredApplications",L"mpv Viewer")==capabilities){
                if(RegDeleteValueW(registered,L"mpv Viewer")==ERROR_SUCCESS)++result.changes;
            }
            RegCloseKey(registered);
        }
        for(const auto& format:policy.formats){
            const auto& ext=format.first;const auto& kind=format.second;
            auto fileExt=L"Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\FileExts\\."+ext;
            // Legacy per-user ProgId can outrank Classes even after UserChoice
            // is removed (observed with NetEase's NCM registration).
            text(fileExt,L"ProgId",policy.progId);
            auto choice=readValue(HKEY_CURRENT_USER,fileExt+L"\\UserChoice",L"ProgId");
            auto cls=L"Software\\Classes\\."+ext;
            text(cls,L"",policy.progId);text(cls,L"PerceivedType",kind);text(cls,L"mpv-viewer-kind",kind);text(cls,L"TypeOverlay",L"");text(cls+L"\\OpenWithProgids",policy.progId.c_str(),L"");
            text(L"Software\\Classes\\Applications\\umv.exe\\SupportedTypes",(L"."+ext).c_str(),L"");text(capabilities+L"\\FileAssociations",(L"."+ext).c_str(),policy.progId);
            auto thumbnail=policy.thumbnailFor(ext,kind,directory);
            for(const auto& base:{cls,L"Software\\Classes\\SystemFileAssociations\\."+ext}){text(base,L"TypeOverlay",L"");text(base+L"\\shellex\\IconHandler",L"",policy.icon);text(base+L"\\shellex\\"+policy.thumbnailInterface,L"",thumbnail);}
            wchar_t executable[32768]{};DWORD length=32768;
            HRESULT query=AssocQueryStringW(ASSOCF_NONE,ASSOCSTR_EXECUTABLE,(L"."+ext).c_str(),L"open",executable,&length);
            if((!choice.empty()&&policy.accepted.find(choice)==policy.accepted.end())||FAILED(query)||_wcsicmp(executable,(root/L"umv.exe").c_str()))result.defaults.push_back({ext,choice+L"|"+executable});
        }
        if(result.changes)SHChangeNotify(SHCNE_ASSOCCHANGED,SHCNF_IDLIST|SHCNF_FLUSHNOWAIT,nullptr,nullptr);
        return result;
    }
};
}
