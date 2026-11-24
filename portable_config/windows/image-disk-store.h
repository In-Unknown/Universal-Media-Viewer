// Included inside image_tiles. Fixed-size, lossless tiles, versioned by source
// identity and reader semantics. Never map the whole file into process memory.
class DiskStore {
    HANDLE file=INVALID_HANDLE_VALUE,gate=nullptr;
    bool owned=false;
    fs::path pending,target;
    std::mutex io;
    uint64_t length=0,budget;
    std::string header;
    void close(){if(file!=INVALID_HANDLE_VALUE){CloseHandle(file);file=INVALID_HANDLE_VALUE;}}
    void unlock(){if(owned){ReleaseMutex(gate);owned=false;}if(gate){CloseHandle(gate);gate=nullptr;}}
    bool openReady(){
        file=CreateFileW(target.c_str(),GENERIC_READ|FILE_WRITE_ATTRIBUTES,FILE_SHARE_READ|FILE_SHARE_WRITE,
            nullptr,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,nullptr);
        if(file==INVALID_HANDLE_VALUE)return false;
        LARGE_INTEGER size{};char actual[4096]{};DWORD got=0;
        bool ok=GetFileSizeEx(file,&size)&&uint64_t(size.QuadPart)==length&&
            ReadFile(file,actual,sizeof(actual),&got,nullptr)&&got==sizeof(actual)&&
            !memcmp(actual,header.data(),header.size());
        if(!ok){close();return false;}
        FILETIME now;GetSystemTimeAsFileTime(&now);SetFileTime(file,nullptr,nullptr,&now);
        return true;
    }
public:
    static constexpr uint64_t diskLimit=32ULL*1024*1024*1024;
    explicit DiskStore(uint64_t limit=diskLimit):budget(limit){}
    bool reused=false;
    size_t tileBytes=0;
    ~DiskStore(){close();if(!pending.empty())DeleteFileW(pending.c_str());unlock();}
    void transfer(uint64_t offset,void* data,size_t bytes,bool writing){
        require(offset<=length&&bytes<=length-offset&&bytes<=MAXDWORD,"Invalid image cache range");
        std::lock_guard<std::mutex> lock(io);LARGE_INTEGER pos;pos.QuadPart=offset;DWORD done=0;
        require(SetFilePointerEx(file,pos,nullptr,FILE_BEGIN),"Cannot seek image disk cache");
        bool ok=writing?WriteFile(file,data,DWORD(bytes),&done,nullptr):ReadFile(file,data,DWORD(bytes),&done,nullptr);
        require(ok&&done==bytes,writing?"Cannot write image disk cache; check free disk space":"Cannot read image disk cache");
    }
    bool prepare(const fs::path& source,int w,int h,int channels,bool half,int pages,const fs::path& status){
        tileBytes=size_t(edge)*edge*channels*(half?2:4);length=4096+uint64_t(pages)*tileBytes;
        require(length<=budget,"Image disk cache exceeds the 32 GiB per-installation limit");
        auto root=viewer_paths::cacheRoot()/"image-tiles-v1";fs::create_directories(root);
        auto identity=key(source);target=root/(identity+".tiles");
        header="mpv-lossless-tiles-v1|"+identity+"|"+std::to_string(w)+"|"+std::to_string(h)+"|"+
            std::to_string(channels)+"|"+std::to_string(half)+"|"+std::to_string(pages);
        header.resize(4096,0);
        if(openReady()){reused=true;return true;}
        // Serial construction prevents separate players oversubscribing disk.
        // Completed readers stay concurrent; active handles deny deletion.
        auto gateName=L"Local\\mpv-image-tile-build-"+root.wstring();
        std::replace(gateName.begin()+6,gateName.end(),L'\\',L'_');
        gate=CreateMutexW(nullptr,FALSE,gateName.c_str());require(gate,"Cannot lock image disk cache");
        atomicText(status,"{\"phase\":\"cache-wait\"}");
        while(!stopping){auto result=WaitForSingleObject(gate,100);
            if(result==WAIT_OBJECT_0||result==WAIT_ABANDONED){owned=true;break;}
            require(result==WAIT_TIMEOUT,"Cannot wait for image disk cache");}
        require(!stopping,"Image cache cancelled");
        if(openReady()){reused=true;unlock();return true;}
        struct Entry{fs::path path;uint64_t bytes;fs::file_time_type time;};
        std::vector<Entry> old;uint64_t total=0;std::error_code ec;
        for(auto& entry:fs::directory_iterator(root)){
            if(entry.path().extension()==L".pending"){DeleteFileW(entry.path().c_str());continue;}
            if(entry.path().extension()!=L".tiles")continue;
            auto bytes=entry.file_size(ec);if(ec)continue;auto time=entry.last_write_time(ec);if(ec)continue;
            total+=bytes;old.push_back({entry.path(),bytes,time});
        }
        std::sort(old.begin(),old.end(),[](const Entry& a,const Entry& b){return a.time<b.time;});
        ULARGE_INTEGER available{};
        require(GetDiskFreeSpaceExW(root.c_str(),&available,nullptr,nullptr),"Cannot query image cache disk space");
        for(auto& entry:old){
            if(total+length<=budget&&available.QuadPart>=length+512ULL*1024*1024)break;
            if(DeleteFileW(entry.path.c_str())){total-=entry.bytes;available.QuadPart+=entry.bytes;}
        }
        require(total+length<=budget,"Image disk cache is busy or full (32 GiB limit); close other large images");
        require(available.QuadPart>=length+512ULL*1024*1024,"Insufficient disk space for lossless image cache");
        pending=target;pending+=L".pending";
        file=CreateFileW(pending.c_str(),GENERIC_READ|GENERIC_WRITE,FILE_SHARE_READ,nullptr,CREATE_ALWAYS,FILE_ATTRIBUTE_NORMAL,nullptr);
        require(file!=INVALID_HANDLE_VALUE,"Cannot create image disk cache");
        LARGE_INTEGER end;end.QuadPart=length;
        require(SetFilePointerEx(file,end,nullptr,FILE_BEGIN)&&SetEndOfFile(file),"Cannot reserve image cache disk space");
        return false;
    }
    void read(int id,void* data){transfer(4096+uint64_t(id)*tileBytes,data,tileBytes,false);}
    void write(int id,size_t offset,void* data,size_t bytes){transfer(4096+uint64_t(id)*tileBytes+offset,data,bytes,true);}
    void publish(const fs::path& source,const std::string& identity){
        require(!stopping&&key(source)==identity,"Source changed or image cache cancelled");
        transfer(0,header.data(),header.size(),true);
        require(FlushFileBuffers(file),"Cannot flush image disk cache");close();
        require(MoveFileExW(pending.c_str(),target.c_str(),MOVEFILE_REPLACE_EXISTING|MOVEFILE_WRITE_THROUGH),"Cannot publish image disk cache");
        pending.clear();require(openReady(),"Cannot reopen image disk cache");unlock();
    }
};
