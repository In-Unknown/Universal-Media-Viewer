// Seekable, read-only media adapters shared by mpv, ffprobe and ffmpeg.
// NCM key schedule and envelope layout: taurusxin/ncmdump (MIT), see ncmdump/.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <bcrypt.h>
#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <deque>
#include <filesystem>
#include <fstream>
#include <map>
#include <memory>
#include <mutex>
#include <sstream>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>
#include "media-source-registry.h"
#include "media-content.h"
#include "ncmdump/aes.h"
#include "third-party/cjson/cJSON.h"
using Bytes = std::vector<unsigned char>;
using Clock = std::chrono::steady_clock;
static std::atomic<bool> stopping{false};
static void require(bool ok, const char* why) { if (!ok) throw std::runtime_error(why); }
static std::wstring wide(const std::string& s) {
    int n=MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,s.data(),int(s.size()),nullptr,0);
    require(n>0,"Invalid UTF-8 path"); std::wstring r(n,0);
    MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,s.data(),int(s.size()),r.data(),n); return r;
}
static void append(Bytes& b,const std::string& s) { b.insert(b.end(),s.begin(),s.end()); }
static void append(Bytes& b,const Bytes& s) { b.insert(b.end(),s.begin(),s.end()); }
static uint32_t le32(const unsigned char* p) {return uint32_t(p[0])|(uint32_t(p[1])<<8)|(uint32_t(p[2])<<16)|(uint32_t(p[3])<<24);}
static void put32(Bytes& b,uint32_t n) {for(int i=3;i>=0;--i)b.push_back((n>>(i*8))&255);}
static void putle32(Bytes& b,uint32_t n) {for(int i=0;i<4;++i)b.push_back((n>>(i*8))&255);}
static void sync32(Bytes& b,uint32_t n) {require(n<0x10000000,"ID3 block too large");for(int i=3;i>=0;--i)b.push_back((n>>(i*7))&127);}
class File {
    std::wstring path;
    BY_HANDLE_FILE_INFORMATION identity{};
    struct Handle{HANDLE value=INVALID_HANDLE_VALUE;~Handle(){if(value!=INVALID_HANDLE_VALUE)CloseHandle(value);}};
    HANDLE open()const{
        auto handle=CreateFileW(path.c_str(),GENERIC_READ,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,
            nullptr,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,nullptr);
        require(handle!=INVALID_HANDLE_VALUE,"Cannot open source file");return handle;
    }
public:
    uint64_t size=0;
    explicit File(const std::wstring& filename):path(filename){
        Handle handle{open()};
        require(GetFileInformationByHandle(handle.value,&identity),"Cannot stat source file");
        size=(uint64_t(identity.nFileSizeHigh)<<32)|identity.nFileSizeLow;
    }
    Bytes read(uint64_t offset,size_t count){
        require(offset<=size&&count<=size-offset,"Truncated source block");
        Bytes b(count);if(!count)return b;
        // Cached readers must not keep editors from replacing their originals.
        // Each cache miss opens briefly and verifies the captured source identity.
        Handle handle{open()};BY_HANDLE_FILE_INFORMATION now{};
        require(GetFileInformationByHandle(handle.value,&now)&&
            now.dwVolumeSerialNumber==identity.dwVolumeSerialNumber&&now.nFileIndexHigh==identity.nFileIndexHigh&&now.nFileIndexLow==identity.nFileIndexLow&&
            now.nFileSizeHigh==identity.nFileSizeHigh&&now.nFileSizeLow==identity.nFileSizeLow&&
            CompareFileTime(&now.ftLastWriteTime,&identity.ftLastWriteTime)==0,"Source changed during read");
        LARGE_INTEGER pos{};pos.QuadPart=offset;
        require(SetFilePointerEx(handle.value,pos,nullptr,FILE_BEGIN),"Cannot seek source file");
        DWORD got=0;require(count<=MAXDWORD&&ReadFile(handle.value,b.data(),DWORD(count),&got,nullptr)&&got==count,"Cannot read source file");return b;
    }
};

static Bytes decrypt(Bytes cipher,const unsigned char* key) {
    require(!cipher.empty() && cipher.size()%16==0,"Invalid AES block length");
    AES aes(key);Bytes plain(cipher.size());
    for(size_t i=0;i<cipher.size();i+=16)aes.decrypt(cipher.data()+i,plain.data()+i);
    unsigned pad=plain.back();require(pad>0 && pad<=16,"Invalid AES padding");
    for(size_t i=plain.size()-pad;i<plain.size();++i)require(plain[i]==pad,"Invalid AES padding");
    plain.resize(plain.size()-pad);return plain;
}
static Bytes base64(const std::string& text) {
    static const std::string alphabet="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    Bytes out;uint32_t bits=0;int count=0;bool ended=false;
    for(unsigned char c:text){if(c=='='){ended=true;continue;}require(!ended,"Invalid base64 padding");
        auto v=alphabet.find(c);require(v!=std::string::npos,"Invalid base64 metadata");
        bits=(bits<<6)|uint32_t(v);count+=6;if(count>=8){count-=8;out.push_back((bits>>count)&255);}}
    return out;
}
static std::string jsonString(cJSON* j,const char* key) {
    auto* v=cJSON_GetObjectItemCaseSensitive(j,key);return cJSON_IsString(v)&&v->valuestring?v->valuestring:"";
}
static void id3frame(Bytes& tag,const char* name,const Bytes& data){append(tag,std::string(name,4));sync32(tag,uint32_t(data.size()));tag.push_back(0);tag.push_back(0);append(tag,data);}
static Bytes picture(const Bytes& cover,const std::string& mime) {
    Bytes b;put32(b,3);put32(b,uint32_t(mime.size()));append(b,mime);put32(b,0);
    // Dimensions are optional here; the image decoder supplies the actual size.
    put32(b,0);put32(b,0);put32(b,0);put32(b,0);put32(b,uint32_t(cover.size()));append(b,cover);return b;
}
class MediaSource {
public:
    std::string format,contentType;
    virtual ~MediaSource()=default;
    virtual uint64_t size()const=0;
    virtual size_t metadataSize()const=0;
    virtual Bytes read(uint64_t offset,size_t count)=0;
};
class NcmSource final:public MediaSource {
    File file;
    uint64_t audioOffset=0,audioSkip=0;
    std::array<unsigned char,256> mask{};
    Bytes prefix;
    std::map<std::string,std::string> tags;
    Bytes cover;
    std::string mime;
    uint32_t integer(uint64_t& pos){auto b=file.read(pos,4);pos+=4;return le32(b.data());}
    Bytes block(uint64_t& pos,uint32_t limit){uint32_t n=integer(pos);require(n<=limit,"NCM block exceeds limit");auto b=file.read(pos,n);pos+=n;return b;}
    Bytes audio(uint64_t offset,size_t count){auto b=file.read(audioOffset+offset,count);for(size_t i=0;i<b.size();++i)b[i]^=mask[(offset+i)&255];return b;}
    void mp3() {
        Bytes frames;
        for(auto& pair:tags){const char* id=pair.first=="TITLE"?"TIT2":pair.first=="ARTIST"?"TPE1":pair.first=="ALBUM"?"TALB":nullptr;
            if(id&&!pair.second.empty()){Bytes b{3};append(b,pair.second);id3frame(frames,id,b);}}
        if(!cover.empty()){Bytes b{3};append(b,mime);b.push_back(0);b.push_back(3);b.push_back(0);append(b,cover);id3frame(frames,"APIC",b);}
        if(!frames.empty()){append(prefix,"ID3");prefix.insert(prefix.end(),{4,0,0});sync32(prefix,uint32_t(frames.size()));append(prefix,frames);}
        // Original ID3 tags remain byte-for-byte intact. libavformat reads consecutive
        // ID3v2 tags, retaining fields not supplied by the outer NCM metadata.
    }
    void flac() {
        std::vector<std::pair<unsigned,Bytes>> blocks;uint64_t pos=4;bool last=false;bool comments=false;
        while(!last){require(blocks.size()<256 && pos<64*1024*1024,"Excessive FLAC metadata");auto h=audio(pos,4);pos+=4;last=(h[0]&128)!=0;unsigned type=h[0]&127;
            size_t n=(size_t(h[1])<<16)|(size_t(h[2])<<8)|h[3];auto b=audio(pos,n);pos+=n;
            if(type==4){comments=true;std::vector<std::string> values;size_t p=0;
                auto word=[&](){require(p+4<=b.size(),"Truncated Vorbis comment");auto v=le32(b.data()+p);p+=4;return v;};
                uint32_t vendor=word();require(vendor<=b.size()-p,"Invalid Vorbis vendor");std::string v(b.begin()+p,b.begin()+p+vendor);p+=vendor;
                uint32_t count=word();require(count<=65536,"Too many Vorbis comments");
                for(uint32_t i=0;i<count;++i){uint32_t len=word();require(len<=b.size()-p,"Invalid Vorbis comment");std::string s(b.begin()+p,b.begin()+p+len);p+=len;
                    auto key=s.substr(0,s.find('='));std::transform(key.begin(),key.end(),key.begin(),[](unsigned char c){return char(toupper(c));});if(!tags.count(key)||tags[key].empty())values.push_back(s);}
                for(auto& t:tags)if(!t.second.empty())values.push_back(t.first+"="+t.second);
                b.clear();putle32(b,uint32_t(v.size()));append(b,v);putle32(b,uint32_t(values.size()));for(auto& s:values){putle32(b,uint32_t(s.size()));append(b,s);}
            }
            if(type!=1 && !(type==6&&!cover.empty()))blocks.push_back({type,std::move(b)});
        }
        require(!blocks.empty()&&blocks[0].first==0&&blocks[0].second.size()==34,"Missing FLAC STREAMINFO");
        if(!comments){Bytes b;std::string vendor="mpv media source";putle32(b,uint32_t(vendor.size()));append(b,vendor);uint32_t count=0;for(auto& t:tags)if(!t.second.empty())++count;putle32(b,count);
            for(auto& t:tags)if(!t.second.empty()){auto s=t.first+"="+t.second;putle32(b,uint32_t(s.size()));append(b,s);}
            blocks.push_back({4,std::move(b)});}
        if(!cover.empty())blocks.push_back({6,picture(cover,mime)});
        append(prefix,"fLaC");for(size_t i=0;i<blocks.size();++i){auto& b=blocks[i].second;require(b.size()<0x1000000,"FLAC metadata block too large");prefix.push_back(blocks[i].first|(i+1==blocks.size()?128:0));prefix.push_back((b.size()>>16)&255);prefix.push_back((b.size()>>8)&255);prefix.push_back(b.size()&255);append(prefix,b);}audioSkip=pos;
    }
public:
    explicit NcmSource(const std::wstring& path):file(path) {
        auto magic=file.read(0,10);require(std::string(magic.begin(),magic.begin()+8)=="CTENFDAM","Not an NCM file");uint64_t pos=10;
        auto key=block(pos,65536);for(auto& b:key)b^=0x64;
        static const unsigned char core[]="hzHRAmso5kInbaxW";
        auto plain=decrypt(key,core);require(plain.size()>17&&std::string(plain.begin(),plain.begin()+17)=="neteasecloudmusic","Invalid NCM audio key");
        std::array<unsigned char,256> box{};for(unsigned i=0;i<256;++i)box[i]=i;unsigned last=0,k=17;
        for(unsigned i=0;i<256;++i){unsigned c=(box[i]+last+plain[k++])&255;if(k==plain.size())k=17;std::swap(box[i],box[c]);last=c;}
        for(unsigned i=0;i<256;++i){unsigned j=(i+1)&255;mask[i]=box[(box[j]+box[(box[j]+j)&255])&255];}
        auto meta=block(pos,4*1024*1024);
        if(!meta.empty()){for(auto& b:meta)b^=0x63;require(meta.size()>=22,"Invalid NCM metadata prefix");
            auto encrypted=base64(std::string(meta.begin()+22,meta.end()));
            static const unsigned char mk[]={0x23,0x31,0x34,0x6c,0x6a,0x6b,0x5f,0x21,0x5c,0x5d,0x26,0x30,0x55,0x3c,0x27,0x28};
            auto raw=decrypt(encrypted,mk);require(raw.size()>=6&&std::string(raw.begin(),raw.begin()+6)=="music:","Invalid NCM metadata");raw.push_back(0);
            std::unique_ptr<cJSON,decltype(&cJSON_Delete)> json(cJSON_Parse(reinterpret_cast<char*>(raw.data()+6)),cJSON_Delete);require(json!=nullptr,"Invalid NCM JSON");
            tags["TITLE"]=jsonString(json.get(),"musicName");tags["ALBUM"]=jsonString(json.get(),"album");
            auto* artists=cJSON_GetObjectItemCaseSensitive(json.get(),"artist");for(int i=0;i<cJSON_GetArraySize(artists);++i){auto* a=cJSON_GetArrayItem(cJSON_GetArrayItem(artists,i),0);if(cJSON_IsString(a)&&a->valuestring){if(!tags["ARTIST"].empty())tags["ARTIST"]+="/";tags["ARTIST"]+=a->valuestring;}}
        }
        pos+=5;uint32_t frame=integer(pos),image=integer(pos);require(image<=frame&&frame<=file.size-pos&&image<=16*1024*1024,"Invalid NCM cover length");
        cover=file.read(pos,image);audioOffset=pos+frame;require(audioOffset+4<=file.size,"Missing NCM audio");
        mime=cover.size()>=8&&cover[0]==137&&cover[1]=='P'?"image/png":"image/jpeg";
        auto head=audio(0,4);if(std::string(head.begin(),head.end())=="fLaC"){format="flac";contentType="audio/flac";flac();}
        else {require((head[0]=='I'&&head[1]=='D'&&head[2]=='3')||(head[0]==255&&(head[1]&224)==224),"Unsupported NCM audio payload");format="mp3";contentType="audio/mpeg";mp3();}
        cover.clear();cover.shrink_to_fit();
    }
    uint64_t size()const override{return prefix.size()+file.size-audioOffset-audioSkip;}
    size_t metadataSize()const override{return prefix.size();}
    Bytes read(uint64_t pos,size_t count) override{require(pos<=size()&&count<=size()-pos,"Read beyond virtual file");Bytes b;
        if(pos<prefix.size()){size_t n=std::min<uint64_t>(count,prefix.size()-pos);b.insert(b.end(),prefix.begin()+pos,prefix.begin()+pos+n);pos+=n;count-=n;}
        if(count){auto rest=audio(audioSkip+pos-prefix.size(),count);append(b,rest);}return b;}
};
// New wrappers implement MediaSource and are selected here. Transport and all
// consuming features remain independent of the source's envelope format.
#include "image-composite-source.h"
// Factories are format-specific; transport and clients remain media-neutral.
#ifdef VIEWER_SOURCE_TEST_ADAPTER
class FixtureSource final:public MediaSource {
    File file;
public:
    explicit FixtureSource(const std::wstring& path):file(path){require(file.size>=8,"Truncated fixture");format="fixture";contentType="application/octet-stream";}
    uint64_t size()const override{return file.size-8;}
    size_t metadataSize()const override{return 0;}
    Bytes read(uint64_t offset,size_t count)override{return file.read(offset+8,count);}
};
#endif
class RawSource final:public MediaSource {
    File file;
public:
    explicit RawSource(const std::wstring& path):file(path){format="raw";contentType="application/octet-stream";}
    uint64_t size()const override{return file.size;}
    size_t metadataSize()const override{return 0;}
    Bytes read(uint64_t offset,size_t count)override{return file.read(offset,count);}
};
#include "image-codec-source.h"
static std::shared_ptr<MediaSource> openSource(const std::wstring& path){
    static const auto directory=[]{
        wchar_t exe[32768];auto n=GetModuleFileNameW(nullptr,exe,32768);
        require(n>0&&n<32768,"Cannot locate adapter registry");
        return std::filesystem::path(std::wstring(exe,n)).parent_path();
    }();
    static const auto adapters=media_source::registry(directory);
    using Factory=std::shared_ptr<MediaSource>(*)(const std::wstring&);
    static const std::map<std::string,Factory> factories={
        {"ncm",[](const std::wstring& p)->std::shared_ptr<MediaSource>{return std::make_shared<NcmSource>(p);}},
        {"tiff",[](const std::wstring& p)->std::shared_ptr<MediaSource>{return std::make_shared<TiffCompositeSource>(p);}},
        {"photoshop",[](const std::wstring& p)->std::shared_ptr<MediaSource>{return std::make_shared<PhotoshopCompositeSource>(p);}},
        {"native-image",[](const std::wstring& p)->std::shared_ptr<MediaSource>{return std::make_shared<RawSource>(p);}},
        {"document-image",[](const std::wstring& p)->std::shared_ptr<MediaSource>{return std::make_shared<LegacyImageSource>(p,true);}},
        {"legacy-image",[](const std::wstring& p)->std::shared_ptr<MediaSource>{return std::make_shared<LegacyImageSource>(p);}},
#ifdef VIEWER_SOURCE_TEST_ADAPTER
        {"fixture",[](const std::wstring& p)->std::shared_ptr<MediaSource>{return std::make_shared<FixtureSource>(p);}},
#endif
    };
    auto detected=media_content::probe(directory,path);
    auto adapter=adapters.find(detected.format);
    if(detected.format.empty()){
        auto hint=adapters.find(media_source::extension(path));
        if(hint!=adapters.end()&&(hint->second.decoder=="legacy-image"||hint->second.decoder=="document-image"||hint->second.decoder=="native-image"))adapter=hint;
    }
    if(adapter==adapters.end())return std::make_shared<RawSource>(path);
    auto factory=factories.find(adapter->second.decoder);require(factory!=factories.end(),"Media adapter decoder is not implemented");
    return factory->second(path);
}
// Compressed source-byte LRU. Local decoders keep their native paths; the
// session input used for comparison revisits can retain a bounded time window
// without transcoding or changing codec/color metadata.
class BufferedSource final:public MediaSource {
    std::shared_ptr<MediaSource> source;
    struct Block{Bytes bytes;uint64_t age;};
    std::map<uint64_t,Block> blocks;
    inline static std::mutex mutex;
    inline static uint64_t tick=0,total=0;
    inline static std::vector<BufferedSource*> buffers;
    uint64_t bytes=0,hits=0,misses=0;
    static constexpr uint64_t edge=256*1024,budget=48ULL*1024*1024,totalBudget=144ULL*1024*1024;
public:
    explicit BufferedSource(std::shared_ptr<MediaSource> src):source(std::move(src)){
        format=source->format;contentType=source->contentType;
        std::lock_guard<std::mutex> guard(mutex);buffers.push_back(this);
    }
    ~BufferedSource(){std::lock_guard<std::mutex> guard(mutex);total-=bytes;buffers.erase(std::remove(buffers.begin(),buffers.end(),this),buffers.end());}
    std::string stats(){std::lock_guard<std::mutex> guard(mutex);return "{\"bytes\":"+std::to_string(bytes)+",\"total_bytes\":"+std::to_string(total)+",\"hits\":"+std::to_string(hits)+",\"misses\":"+std::to_string(misses)+"}";}
    uint64_t size()const override{return source->size();}
    size_t metadataSize()const override{return source->metadataSize();}
    Bytes read(uint64_t offset,size_t count)override{
        require(offset<=size()&&count<=size()-offset,"Read beyond buffered source");
        std::unique_lock<std::mutex> guard(mutex);Bytes result;result.reserve(count);
        while(count){
            auto id=offset/edge;auto it=blocks.find(id);
            if(it==blocks.end()){
                // Disk/decryption/adapter reads must not hold the global LRU
                // lock: a slow neighbor or analysis miss would stall cached
                // playback on every other source. Source readers are immutable
                // and use independent file handles, so misses can run in parallel.
                guard.unlock();
                auto data=source->read(id*edge,size_t(std::min(edge,size()-id*edge)));
                guard.lock();
                ++misses;
                // Another request may have filled the same block while I/O ran.
                it=blocks.find(id);
                if(it==blocks.end()){
                    while(bytes+data.size()>budget||total+data.size()>totalBudget){
                        BufferedSource* victim=nullptr;uint64_t oldest=UINT64_MAX,block=0;
                        for(auto* candidate:buffers){
                            if(bytes+data.size()>budget&&candidate!=this)continue;
                            for(auto& item:candidate->blocks)if(item.second.age<oldest){oldest=item.second.age;block=item.first;victim=candidate;}
                        }
                        require(victim!=nullptr,"Invalid byte cache budget");
                        auto old=victim->blocks.find(block);total-=old->second.bytes.size();victim->bytes-=old->second.bytes.size();victim->blocks.erase(old);
                    }
                    bytes+=data.size();total+=data.size();it=blocks.emplace(id,Block{std::move(data),++tick}).first;
                }
            }else ++hits;
            it->second.age=++tick;size_t skip=size_t(offset%edge),n=std::min(count,it->second.bytes.size()-skip);
            result.insert(result.end(),it->second.bytes.begin()+skip,it->second.bytes.begin()+skip+n);offset+=n;count-=n;
        }
        return result;
    }
};
struct Cached {std::shared_ptr<MediaSource> source;Clock::time_point touched;uint64_t size,stamp;};
static std::map<std::wstring,Cached> cache;
static std::mutex cacheMutex;
static std::shared_ptr<MediaSource> acquire(const std::wstring& path) {
    WIN32_FILE_ATTRIBUTE_DATA info{};require(GetFileAttributesExW(path.c_str(),GetFileExInfoStandard,&info),"Source is unavailable");
    uint64_t size=(uint64_t(info.nFileSizeHigh)<<32)|info.nFileSizeLow,stamp=(uint64_t(info.ftLastWriteTime.dwHighDateTime)<<32)|info.ftLastWriteTime.dwLowDateTime;
    std::unique_lock<std::mutex> guard(cacheMutex);auto it=cache.find(path);
    if(it!=cache.end()&&it->second.size==size&&it->second.stamp==stamp){it->second.touched=Clock::now();return it->second.source;}
    // Opening an adapter can read/decrypt headers too. Do not serialize a
    // playback reconnect behind an unrelated metadata/neighbor construction.
    guard.unlock();
    auto src=std::make_shared<BufferedSource>(openSource(path));
    guard.lock();
    it=cache.find(path);
    if(it!=cache.end()&&it->second.size==size&&it->second.stamp==stamp){it->second.touched=Clock::now();return it->second.source;}
    while(cache.size()>=3){auto oldest=std::min_element(cache.begin(),cache.end(),[](auto& a,auto& b){return a.second.touched<b.second.touched;});cache.erase(oldest);}
    cache[path]={src,Clock::now(),size,stamp};return src;
}
static void expire(){std::lock_guard<std::mutex> guard(cacheMutex);for(auto it=cache.begin();it!=cache.end();){if(it->second.source.use_count()==1&&Clock::now()-it->second.touched>std::chrono::seconds(120))it=cache.erase(it);else ++it;}}
static std::string hex(const Bytes& b){static const char* chars="0123456789abcdef";std::string s;for(auto c:b){s+=chars[c>>4];s+=chars[c&15];}return s;}
static std::string unhex(const std::string& s){require(s.size()%2==0&&s.size()<131072,"Invalid source path");std::string out;for(size_t i=0;i<s.size();i+=2){auto nib=[](char c){if(c>='0'&&c<='9')return c-'0';if(c>='a'&&c<='f')return c-'a'+10;throw std::runtime_error("Invalid hex path");};char c=char((nib(s[i])<<4)|nib(s[i+1]));require(c!=0,"Invalid source path");out+=c;}return out;}
static bool sendAll(SOCKET s,const void* data,size_t count){auto p=static_cast<const char*>(data);while(count&&!stopping){int n=send(s,p,int(std::min<size_t>(count,65536)),0);if(n<=0)return false;p+=n;count-=n;}return count==0;}
static bool sendText(SOCKET s,const std::string& text){return sendAll(s,text.data(),text.size());}
static uint64_t number(const std::string& s){require(!s.empty()&&s.size()<21,"Invalid range");uint64_t n=0;for(char c:s){require(c>='0'&&c<='9'&&n<=(UINT64_MAX-(c-'0'))/10,"Invalid range");n=n*10+(c-'0');}return n;}
static void respond(SOCKET sock,const std::string& token) {
    bool started=false;
    try {
        std::string request;char buf[4096];while(request.find("\r\n\r\n")==std::string::npos){int n=recv(sock,buf,sizeof(buf),0);if(n<=0)return;request.append(buf,n);require(request.size()<131072,"Request too large");}
        auto first=request.find("\r\n");std::istringstream line(request.substr(0,first));std::string method,target,version;line>>method>>target>>version;
        require(method=="GET"||method=="HEAD","Unsupported method");std::string route="/"+token+"/";require(target.rfind(route,0)==0,"Unknown resource");
        auto end=target.find('/',route.size());require(end!=std::string::npos,"Invalid resource");auto sourcePath=wide(unhex(target.substr(route.size(),end-route.size())));
        require(sourcePath.size()>3&&sourcePath[1]==L':'&&(sourcePath[2]==L'\\'||sourcePath[2]==L'/'),"Only local absolute paths are supported");
        auto src=acquire(sourcePath);
        if(target.substr(end)=="/cache-stats"){
            auto buffered=dynamic_cast<BufferedSource*>(src.get());require(buffered,"Missing byte cache");auto body=buffered->stats();
            sendText(sock,"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: "+std::to_string(body.size())+"\r\nConnection: close\r\n\r\n"+body);return;
        }
        uint64_t total=src->size(),begin=0,finish=total-1;bool partial=false;
        std::istringstream headers(request.substr(first+2));std::string header;
        while(std::getline(headers,header)){if(!header.empty()&&header.back()=='\r')header.pop_back();auto colon=header.find(':');if(colon==std::string::npos)continue;auto name=header.substr(0,colon);std::transform(name.begin(),name.end(),name.begin(),[](unsigned char c){return char(tolower(c));});
            if(name=="range"){auto value=header.substr(colon+1);value.erase(0,value.find_first_not_of(" \t"));require(!partial&&value.rfind("bytes=",0)==0,"Invalid range");value=value.substr(6);auto dash=value.find('-');require(dash!=std::string::npos&&value.find(',')==std::string::npos,"Unsupported range");
                if(dash==0){auto suffix=number(value.substr(1));require(suffix>0,"Empty range");begin=total-std::min(total,suffix);}else{begin=number(value.substr(0,dash));if(dash+1<value.size())finish=std::min(total-1,number(value.substr(dash+1)));}partial=true;}}
        if(begin>=total||finish<begin){sendText(sock,"HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */"+std::to_string(total)+"\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");return;}
        std::ostringstream response;response<<"HTTP/1.1 "<<(partial?"206 Partial Content":"200 OK")<<"\r\nAccept-Ranges: bytes\r\nCache-Control: no-store\r\nContent-Type: "<<src->contentType<<"\r\nContent-Length: "<<(finish-begin+1)<<"\r\n";
        if(partial)response<<"Content-Range: bytes "<<begin<<"-"<<finish<<"/"<<total<<"\r\n";
        response<<"Connection: close\r\n\r\n";started=true;if(!sendText(sock,response.str())||method=="HEAD")return;
        for(uint64_t pos=begin;pos<=finish&&!stopping;){size_t count=size_t(std::min<uint64_t>(65536,finish-pos+1));auto b=src->read(pos,count);if(!sendAll(sock,b.data(),b.size()))return;pos+=count;}
    } catch(const std::exception& e){if(!started){std::string body=e.what();sendText(sock,"HTTP/1.1 422 Unprocessable Content\r\nContent-Type: text/plain\r\nContent-Length: "+std::to_string(body.size())+"\r\nConnection: close\r\n\r\n"+body);}}
}
int wmain(int argc,wchar_t** argv) {
    try {
        if(argc==3&&std::wstring(argv[1])==L"--inspect"){auto source=openSource(argv[2]);printf("{\"format\":\"%s\",\"bytes\":%llu,\"metadata_bytes\":%llu}\n",source->format.c_str(),(unsigned long long)source->size(),(unsigned long long)source->metadataSize());return 0;}
        require(argc==4&&std::wstring(argv[1])==L"--serve","Usage: media-source --serve parent-pid ready-file");
        DWORD pid=DWORD(std::stoul(argv[2]));HANDLE parent=OpenProcess(SYNCHRONIZE,FALSE,pid);require(parent!=nullptr,"Cannot monitor player process");
        WSADATA data{};require(WSAStartup(MAKEWORD(2,2),&data)==0,"Cannot initialize sockets");
        SOCKET listener=socket(AF_INET,SOCK_STREAM,IPPROTO_TCP);require(listener!=INVALID_SOCKET,"Cannot create listener");BOOL exclusive=TRUE;setsockopt(listener,SOL_SOCKET,SO_EXCLUSIVEADDRUSE,reinterpret_cast<char*>(&exclusive),sizeof(exclusive));
        sockaddr_in addr{};addr.sin_family=AF_INET;addr.sin_addr.s_addr=htonl(INADDR_LOOPBACK);addr.sin_port=0;
        require(bind(listener,reinterpret_cast<sockaddr*>(&addr),sizeof(addr))==0&&listen(listener,16)==0,"Cannot bind local media source");int addrSize=sizeof(addr);getsockname(listener,reinterpret_cast<sockaddr*>(&addr),&addrSize);
        Bytes nonce(24);require(BCryptGenRandom(nullptr,nonce.data(),ULONG(nonce.size()),BCRYPT_USE_SYSTEM_PREFERRED_RNG)==0,"Cannot create session token");auto token=hex(nonce);
        std::filesystem::path ready(argv[3]),pending=ready;pending+=L".pending";
        {std::ofstream f(pending,std::ios::binary);require(bool(f),"Cannot publish media source");f<<"{\"base\":\"http://127.0.0.1:"<<ntohs(addr.sin_port)<<"/"<<token<<"/\",\"pid\":"<<GetCurrentProcessId()<<"}";f.flush();require(bool(f),"Cannot write media source handshake");}
        require(MoveFileExW(pending.c_str(),ready.c_str(),MOVEFILE_REPLACE_EXISTING),"Cannot publish media source handshake");
        std::mutex mutex;std::condition_variable wake;std::deque<SOCKET> sockets;std::vector<std::thread> workers;
        for(int i=0;i<8;++i)workers.emplace_back([&](){while(true){SOCKET s;{std::unique_lock<std::mutex> guard(mutex);wake.wait(guard,[&](){return stopping||!sockets.empty();});if(sockets.empty())return;s=sockets.front();sockets.pop_front();}respond(s,token);closesocket(s);}});
        while(WaitForSingleObject(parent,0)==WAIT_TIMEOUT){fd_set set;FD_ZERO(&set);FD_SET(listener,&set);timeval timeout{0,250000};int n=select(0,&set,nullptr,nullptr,&timeout);expire();if(n<=0)continue;
            SOCKET s=accept(listener,nullptr,nullptr);if(s==INVALID_SOCKET)continue;DWORD receive=3000,sendTimeout=3000;setsockopt(s,SOL_SOCKET,SO_RCVTIMEO,reinterpret_cast<char*>(&receive),sizeof(receive));setsockopt(s,SOL_SOCKET,SO_SNDTIMEO,reinterpret_cast<char*>(&sendTimeout),sizeof(sendTimeout));
            {std::lock_guard<std::mutex> guard(mutex);if(sockets.size()>=16){closesocket(s);continue;}sockets.push_back(s);}wake.notify_one();}
        stopping=true;closesocket(listener);{std::lock_guard<std::mutex> guard(mutex);for(auto s:sockets)closesocket(s);sockets.clear();}wake.notify_all();for(auto& worker:workers)worker.join();
        DeleteFileW(ready.c_str());CloseHandle(parent);WSACleanup();return 0;
    }catch(const std::exception& e){fprintf(stderr,"media-source: %s\n",e.what());return 1;}
}
