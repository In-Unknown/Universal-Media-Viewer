// An out-of-process decoder isolates legacy codecs from the byte server. The
// temporary output belongs to the source object and disappears after eviction.
class LegacyImageSource final:public MediaSource {
    std::filesystem::path output;
    std::unique_ptr<File> decoded;
    static std::wstring quote(const std::wstring& s){
        std::wstring out=L"\"";size_t slashes=0;
        for(auto c:s){if(c==L'\\'){++slashes;continue;}
            if(c==L'"')out.append(slashes*2+1,L'\\');else out.append(slashes,L'\\');
            slashes=0;out+=c;
        }out.append(slashes*2,L'\\');return out+L"\"";
    }
public:
    explicit LegacyImageSource(const std::wstring& path,bool document=false){
        wchar_t executable[32768];DWORD n=GetModuleFileNameW(nullptr,executable,32768);
        require(n&&n<32768,"Cannot locate image codec helper");
        auto directory=std::filesystem::path(std::wstring(executable,n)).parent_path();
        auto helper=document?directory/L"document-codecs"/L"viewer-document-codecs.exe":directory/L"image-codecs"/L"viewer-image-codecs.exe";
        auto cache=directory.parent_path()/L"cache"/L"runtime";std::filesystem::create_directories(cache);
        static std::atomic<unsigned> serial{0};
        output=cache/(L"legacy-image-"+std::to_wstring(GetCurrentProcessId())+L"-"+std::to_wstring(++serial)+L".tif");
        std::wstring command=quote(helper.wstring())+L" --decode "+quote(path)+L" "+quote(output.wstring());
        STARTUPINFOW startup{};startup.cb=sizeof(startup);PROCESS_INFORMATION process{};
        HANDLE job=CreateJobObjectW(nullptr,nullptr);require(job!=nullptr,"Cannot isolate image decoder");
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
        limits.BasicLimitInformation.LimitFlags=JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE|JOB_OBJECT_LIMIT_PROCESS_MEMORY;
        limits.ProcessMemoryLimit=size_t(2)*1024*1024*1024;
        if(!SetInformationJobObject(job,JobObjectExtendedLimitInformation,&limits,sizeof(limits))){CloseHandle(job);throw std::runtime_error("Cannot constrain image decoder");}
        if(!CreateProcessW(helper.c_str(),command.data(),nullptr,nullptr,FALSE,CREATE_NO_WINDOW|CREATE_SUSPENDED,
            nullptr,helper.parent_path().c_str(),&startup,&process)){CloseHandle(job);throw std::runtime_error("Image codec helper unavailable");}
        if(!AssignProcessToJobObject(job,process.hProcess)){
            TerminateProcess(process.hProcess,1);CloseHandle(process.hThread);CloseHandle(process.hProcess);CloseHandle(job);
            throw std::runtime_error("Cannot constrain image decoder");
        }
        ResumeThread(process.hThread);CloseHandle(process.hThread);
        DWORD wait=WaitForSingleObject(process.hProcess,60000),code=1;
        if(wait==WAIT_OBJECT_0)GetExitCodeProcess(process.hProcess,&code);
        CloseHandle(job);WaitForSingleObject(process.hProcess,2000);CloseHandle(process.hProcess);
        // The isolated renderer can still hold a scratch handle while it
        // publishes the TIFF. Once its process has exited, remove any staging
        // copy of the source instead of retaining private input in cache.
        for(int attempt=0;attempt<10;++attempt){
            std::error_code cleanup;
            std::filesystem::remove_all(output.wstring()+L".work",cleanup);
            if(!cleanup)break;
            Sleep(20);
        }
        if(wait!=WAIT_OBJECT_0||code){
            std::error_code ignored;std::filesystem::remove(output,ignored);std::filesystem::remove(output.wstring()+L".pending",ignored);
            std::filesystem::remove_all(output.wstring()+L".work",ignored);
            throw std::runtime_error(wait!=WAIT_OBJECT_0?"Image decoding timed out":"Image encoding unsupported or decoder rejected source");
        }
        decoded=std::make_unique<File>(output.wstring());format="tiff";contentType="image/tiff";
    }
    ~LegacyImageSource(){decoded.reset();std::error_code ignored;std::filesystem::remove(output,ignored);}
    uint64_t size()const override{return decoded->size;}
    size_t metadataSize()const override{return 0;}
    Bytes read(uint64_t offset,size_t count)override{return decoded->read(offset,count);}
};
