#pragma once
// Native consumers use the same source/input split as viewer-media-source.lua.
// Adapter selection belongs here, never in a thumbnail/analysis feature.
#include <windows.h>
#include <string>
#include <vector>
#include <fstream>
#include <filesystem>
#include "viewer-paths.h"
#include "media-source-registry.h"
#include "media-content.h"
namespace media_source {
inline std::string declaredKind(const std::wstring& directory,const std::wstring& path){
    try {auto entries=registry(directory);auto it=entries.find(media_content::probe(directory,path).format);return it==entries.end()?"":it->second.kind;}
    catch(...) {return "";}
}
inline std::wstring commandQuote(const std::wstring& s){std::wstring out=L"\"";unsigned n=0;for(auto c:s){if(c==L'\\'){++n;continue;}out.append(n*(c==L'"'?2:1),L'\\');n=0;if(c==L'"')out+=L'\\';out+=c;}out.append(n*2,L'\\');return out+L"\"";}
inline bool adapted(const std::wstring& directory,const std::wstring& path){
    // A bad deployment must not escape through an Explorer worker exception.
    return !declaredKind(directory,path).empty();
}
class Input {
    HANDLE process=nullptr,job=nullptr;
    std::wstring ready;
    std::wstring value;
public:
    Input(const std::wstring& directory,const std::wstring& source):value(source){
        // Even native media uses an extension-free, seekable byte URL for
        // external analysis: FFmpeg can otherwise force image2 from the suffix.
        value.clear();
        auto temp=viewer_paths::ensure(std::filesystem::path(directory).parent_path()/L"cache/runtime");
        wchar_t name[MAX_PATH];if(temp.empty()||!GetTempFileNameW(temp.c_str(),L"mvs",0,name))return;
        ready=name;DeleteFileW(ready.c_str());
        auto exe=directory+L"\\media-source.exe";
        auto command=commandQuote(exe)+L" --serve "+std::to_wstring(GetCurrentProcessId())+L" "+commandQuote(ready);
        STARTUPINFOW si{sizeof(si)};PROCESS_INFORMATION pi{};
        job=CreateJobObjectW(nullptr,nullptr);JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};limits.BasicLimitInformation.LimitFlags=JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        if(job)SetInformationJobObject(job,JobObjectExtendedLimitInformation,&limits,sizeof(limits));
        if(!CreateProcessW(exe.c_str(),command.data(),nullptr,nullptr,FALSE,CREATE_NO_WINDOW|CREATE_SUSPENDED,nullptr,nullptr,&si,&pi))return;
        process=pi.hProcess;if(job)AssignProcessToJobObject(job,process);ResumeThread(pi.hThread);CloseHandle(pi.hThread);
        auto start=GetTickCount64();
        while(GetTickCount64()-start<3000&&WaitForSingleObject(process,0)==WAIT_TIMEOUT){
            std::ifstream file(std::filesystem::path(ready),std::ios::binary);
            if(file){std::string text((std::istreambuf_iterator<char>(file)),{});auto pos=text.find("\"base\":\"");
                if(pos!=std::string::npos){pos+=8;auto end=text.find('"',pos);auto base=text.substr(pos,end-pos);
                    if(end!=std::string::npos&&base.rfind("http://127.0.0.1:",0)==0){
                        int size=WideCharToMultiByte(CP_UTF8,0,source.data(),int(source.size()),nullptr,0,nullptr,nullptr);std::string utf(size,0);
                        WideCharToMultiByte(CP_UTF8,0,source.data(),int(source.size()),utf.data(),size,nullptr,nullptr);
                        value.assign(base.begin(),base.end());static const wchar_t* hex=L"0123456789abcdef";
                        for(unsigned char c:utf){value+=hex[c>>4];value+=hex[c&15];}value+=L"/media";break;
                    }
                }
            }
            Sleep(10);
        }
        DeleteFileW(ready.c_str());
    }
    ~Input(){if(process){if(WaitForSingleObject(process,0)==WAIT_TIMEOUT)TerminateProcess(process,0);WaitForSingleObject(process,1000);CloseHandle(process);}if(job)CloseHandle(job);if(!ready.empty()){DeleteFileW(ready.c_str());DeleteFileW((ready+L".pending").c_str());}}
    Input(const Input&)=delete;
    Input& operator=(const Input&)=delete;
    const std::wstring& path()const{return value;}
    bool replaced(const std::wstring& original)const{return !value.empty()&&value!=original;}
};
}
