// Persistent source pyramid + bounded GPU page cache. Included after Reader
// and socket helpers; transport packets contain only newly requested pages.
#include <unordered_map>
#include <numeric>
#include <chrono>

namespace image_tiles {
constexpr int edge=256,packetWidth=1024,packetHeight=1025,batch=16;
static double nowMs(){return double(GetTickCount64());}
struct Layer {int w,h,cols,rows;uint64_t offset;int first;};
class Pyramid {
    void* memory=nullptr;
public:
    std::vector<Layer> layers;
    std::unique_ptr<image_preview::Overview> preview;
    bool half=false;int channels=3,pages=0;uint64_t bytes=0;
    ~Pyramid(){if(memory)VirtualFree(memory,0,MEM_RELEASE);}
    void describe(const Reader& r){
        if(!layers.empty())return;
        half=r.nativeHalf;channels=r.hasAlpha?4:3;
        for(int w=r.w,h=r.h;;w=(w+1)/2,h=(h+1)/2){
            int cols=(w+edge-1)/edge,rows=(h+edge-1)/edge;
            layers.push_back({w,h,cols,rows,bytes,pages});pages+=cols*rows;
            bytes+=uint64_t(w)*h*channels*(half?2:4);
            if(w==1&&h==1)break;
        }
    }
    void allocate(const Reader& r){
        describe(r);
        MEMORYSTATUSEX mem{};mem.dwLength=sizeof(mem);
        require(GlobalMemoryStatusEx(&mem),"Cannot query available memory");
        // A just-closed player's asynchronous worker termination may still be
        // releasing its source cache. Bound this wait; never loosen the budget.
        auto deadline=nowMs()+2000;
        while(!stopping&&bytes>=mem.ullAvailPhys*7/10&&nowMs()<deadline){
            Sleep(25);GlobalMemoryStatusEx(&mem);
        }
        require(bytes<mem.ullAvailPhys*7/10&&bytes<mem.ullTotalPhys/2,
            "Insufficient memory for lossless resident source pyramid; close other large documents and retry");
        memory=VirtualAlloc(nullptr,size_t(bytes),MEM_RESERVE|MEM_COMMIT,PAGE_READWRITE);
        // Physical availability is not Windows' commit availability. Driver and
        // process teardown can release commit later than their working sets.
        DWORD allocationError=memory?ERROR_SUCCESS:GetLastError();
        while(!memory&&!stopping&&nowMs()<deadline&&
              (allocationError==ERROR_COMMITMENT_LIMIT||allocationError==ERROR_NOT_ENOUGH_MEMORY)){
            Sleep(50);
            memory=VirtualAlloc(nullptr,size_t(bytes),MEM_RESERVE|MEM_COMMIT,PAGE_READWRITE);
            allocationError=memory?ERROR_SUCCESS:GetLastError();
        }
        require(memory,("Cannot allocate source pixel cache (Windows error "+std::to_string(allocationError)+")").c_str());
    }
    template<class T> void reduce(int level){
        const auto& a=layers[level-1];const auto& b=layers[level];
        auto src=(const T*)((char*)memory+a.offset);auto dst=(T*)((char*)memory+b.offset);
        const int threads=std::max(1,std::min(12,std::min(b.h/32,int(std::thread::hardware_concurrency()/2))));
        std::vector<std::thread> jobs;
        for(int task=0;task<threads;++task)jobs.emplace_back([&,task]{
            for(int y=b.h*task/threads;y<b.h*(task+1)/threads&&!stopping;++y){
                int y0=y*2,y1=std::min(y0+1,a.h-1);
                for(int x=0;x<b.w;++x){int x0=x*2,x1=std::min(x0+1,a.w-1);
                    for(int c=0;c<channels;++c){
                        float v=float(src[(size_t(y0)*a.w+x0)*channels+c])+float(src[(size_t(y0)*a.w+x1)*channels+c])+
                                float(src[(size_t(y1)*a.w+x0)*channels+c])+float(src[(size_t(y1)*a.w+x1)*channels+c]);
                        dst[(size_t(y)*b.w+x)*channels+c]=T(v*.25f);
                    }
                }
            }
        });
        for(auto& j:jobs)j.join();
    }
    void load(Reader& r,const fs::path& status){
        if(!memory)allocate(r);
        auto last=nowMs();
        for(int y=0;y<r.h&&!stopping;y+=256){
            r.packedRows(y,std::min(256,r.h-y),(char*)memory+uint64_t(y)*r.w*channels*(half?2:4));
            if(nowMs()-last>500){atomicText(status,"{\"phase\":\"decode\",\"progress\":"+std::to_string(double(y)/r.h)+"}");last=nowMs();}
        }
        for(size_t i=1;i<layers.size()&&!stopping;++i){if(half)reduce<Imath::half>(int(i));else reduce<float>(int(i));}
    }
    Pixel pixel(int level,int x,int y)const{
        const auto& l=layers[level];x=std::clamp(x,0,l.w-1);y=std::clamp(y,0,l.h-1);
        if(!memory){require(preview&&level==preview->level,"Preview level unavailable");return preview->pixels[size_t(y)*l.w+x];}
        size_t i=(size_t(y)*l.w+x)*channels;Pixel p;
        if(half){auto d=(const Imath::half*)((const char*)memory+l.offset)+i;p={float(d[0]),float(d[1]),float(d[2]),channels==4?float(d[3]):1.f};}
        else {auto d=(const float*)((const char*)memory+l.offset)+i;p={d[0],d[1],d[2],channels==4?d[3]:1.f};}
        return p;
    }
};

// A transfer-function LUT with interpolation avoids tens of millions of pow()
// calls during first upload. Outside [0,1] retain the analytic extended function.
static float encoded(float v){
    static const auto lut=[](){std::vector<float> a(65537);for(int i=0;i<=65536;++i)a[i]=encodeSRGB(float(i)/65536);return a;}();
    float a=std::abs(v);if(a>=1)return encodeSRGB(v);
    float t=a*65536;int i=int(t);return std::copysign(lut[i]+(lut[i+1]-lut[i])*(t-i),v);
}
struct Key {int level,x,y,id;};
struct Camera {uint64_t id=0;double cx=.5,cy=.5,sx=1,sy=1,w=800,h=600;};
static Camera camera(const fs::path& path){
    // Permit atomic replacement while reading the previous request. CRT file
    // streams deny FILE_SHARE_DELETE and intermittently break fast pan writes.
    Camera c;char data[512]{};DWORD bytes=0;
    HANDLE file=CreateFileW(path.c_str(),GENERIC_READ,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,
        nullptr,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,nullptr);
    if(file==INVALID_HANDLE_VALUE)return c;
    bool ok=ReadFile(file,data,sizeof(data)-1,&bytes,nullptr);CloseHandle(file);
    if(!ok)return c;
    std::istringstream f(std::string(data,bytes));
    if(!(f>>c.id>>c.cx>>c.cy>>c.sx>>c.sy>>c.w>>c.h)||!std::isfinite(c.cx)||!std::isfinite(c.cy)||
       !std::isfinite(c.sx)||!std::isfinite(c.sy)||c.sx<=0||c.sy<=0||c.w<=0||c.h<=0||c.w>32768||c.h>32768)c.id=0;
    return c;
}
static std::vector<Key> visible(const Pyramid& p,const Camera& c,int level,int margin=1){
    auto l=p.layers[level];
    int x0=std::clamp(int(std::floor(((0-c.cx)/c.sx+.5)*l.w/edge))-margin,0,l.cols-1);
    int y0=std::clamp(int(std::floor(((0-c.cy)/c.sy+.5)*l.h/edge))-margin,0,l.rows-1);
    int x1=std::clamp(int(std::floor(((1-c.cx)/c.sx+.5)*l.w/edge))+margin,0,l.cols-1);
    int y1=std::clamp(int(std::floor(((1-c.cy)/c.sy+.5)*l.h/edge))+margin,0,l.rows-1);
    std::vector<Key> keys;
    for(int y=y0;y<=y1;++y)for(int x=x0;x<=x1;++x)keys.push_back({level,x,y,l.first+y*l.cols+x});
    double mx=(x0+x1)*.5,my=(y0+y1)*.5;
    std::stable_sort(keys.begin(),keys.end(),[&](const Key&a,const Key&b){return std::hypot(a.x-mx,a.y-my)<std::hypot(b.x-mx,b.y-my);});
    return keys;
}
struct Slot {int id=-1;uint64_t used=0;bool pinned=false;};
class Uploads {
    std::vector<float> planes;
    uint64_t sequence=0,tick=0;
    std::vector<Slot> slots;
    std::unordered_map<int,int> resident;
public:
    uint64_t sentBytes=0,packets=0,uploaded=0,hits=0;
    explicit Uploads(int count):planes(size_t(packetWidth)*packetHeight*4),slots(count){}
    bool has(int id){auto i=resident.find(id);if(i==resident.end())return false;slots[i->second].used=++tick;return true;}
    void put(size_t i,Pixel p){size_t n=size_t(packetWidth)*packetHeight;planes[i]=p.g;planes[n+i]=p.b;planes[2*n+i]=p.r;planes[3*n+i]=p.a;}
    bool send(SOCKET client,const Pyramid& source,const std::vector<Key>& keys,bool pin,bool clear=false){
        std::vector<std::pair<Key,int>> missing;
        for(const auto& k:keys){
            if(has(k.id)){++hits;continue;}
            auto best=slots.end();
            for(auto it=slots.begin();it!=slots.end();++it)if(!it->pinned&&(best==slots.end()||it->used<best->used))best=it;
            require(best!=slots.end(),"GPU tile cache contains no replaceable slot");
            int slot=int(best-slots.begin());if(best->id>=0)resident.erase(best->id);
            *best={k.id,++tick,pin};resident[k.id]=slot;missing.push_back({k,slot});
            if(missing.size()==batch)break;
        }
        if(missing.empty()&&!clear)return true;
        ++sequence;put(0,{float(sequence%1024),float(sequence/1024),float(missing.size()),1});put(1,{877,319,0,1});
        // Three exactly representable half-float integers identify this source
        // instance. A retained packet from the previous file must not initialize
        // the next shader's storage before the new decoder supplies a frame.
        DWORD token=GetCurrentProcessId();
        put(34,{float(token&2047),float((token>>11)&2047),float(token>>22),1});
        const int threads=std::max(1,std::min(int(missing.size()),8));std::vector<std::thread> jobs;
        for(int t=0;t<threads;++t)jobs.emplace_back([&,t]{
            for(size_t i=t;i<missing.size();i+=threads){
                auto [k,slot]=missing[i];put(2+i*2,{float(k.level),float(k.x),float(k.y),1});put(3+i*2,{float(slot),0,0,1});
                for(int y=0;y<edge;++y)for(int x=0;x<edge;++x){
                    auto p=source.pixel(k.level,k.x*edge+x,k.y*edge+y);
                    if(p.a>0){p.r=p.a*encoded(p.r/p.a);p.g=p.a*encoded(p.g/p.a);p.b=p.a*encoded(p.b/p.a);}else p={0,0,0,0};
                    put(size_t(1+(i/4)*edge+y)*packetWidth+(i%4)*edge+x,p);
                }
            }
        });
        for(auto& j:jobs)j.join();
        if(!sendAll(client,planes.data(),planes.size()*sizeof(float)))return false;
        sentBytes+=planes.size()*sizeof(float);++packets;uploaded+=missing.size();return true;
    }
    bool complete(const std::vector<Key>& keys){for(const auto& k:keys)if(!has(k.id))return false;return true;}
    void forget(const std::vector<Key>& keys){for(auto k:keys){auto i=resident.find(k.id);if(i!=resident.end()){slots[i->second]={};resident.erase(i);}}}
};

static int run(int argc,wchar_t** argv){
    require(argc==8,"Usage: image-worker --tiles source ready request status cache parent");
    fs::path path=argv[2],ready=argv[3],request=argv[4],status=argv[5];
    HANDLE parent=OpenProcess(SYNCHRONIZE,FALSE,_wtoi(argv[7]));require(parent,"Parent unavailable");
    auto sourceIdentity=key(path);auto r=reader(path);
    Pyramid pixels;pixels.describe(*r);
    double decodeMs=0;
    int columns=32,rows=std::min(32,(pixels.pages+columns-1)/columns),count=columns*rows;
    bool full=pixels.pages<=count;
    int pinned=0;while(pinned+1<int(pixels.layers.size())&&pixels.pages-pixels.layers[pinned].first>count/4)++pinned;
    if(full)pinned=0;
    WSADATA ws{};require(WSAStartup(MAKEWORD(2,2),&ws)==0,"Socket startup failed");
    SOCKET server=socket(AF_INET,SOCK_STREAM,IPPROTO_TCP);sockaddr_in address{};address.sin_family=AF_INET;address.sin_addr.s_addr=htonl(INADDR_LOOPBACK);
    require(bind(server,(sockaddr*)&address,sizeof(address))==0&&listen(server,1)==0,"Cannot bind image stream");
    int size=sizeof(address);getsockname(server,(sockaddr*)&address,&size);auto token=key(path)+std::to_string(GetCurrentProcessId());
    atomicText(ready,"{\"protocol\":5,\"packet_token\":"+std::to_string(GetCurrentProcessId())+",\"kind\":\"tiles\",\"encoding\":\"extended-srgb-f32-premul\",\"primaries\":\""+r->primaries+"\",\"width\":"+std::to_string(r->w)+",\"height\":"+std::to_string(r->h)+
        ",\"atlas_width\":1024,\"atlas_height\":1025,\"frame_bytes\":16793600,\"cache_columns\":"+std::to_string(columns)+",\"cache_rows\":"+std::to_string(rows)+",\"page_count\":"+std::to_string(pixels.pages)+
        ",\"level_count\":"+std::to_string(pixels.layers.size())+",\"resident\":"+(full?"true":"false")+",\"source_cache_mib\":"+std::to_string(pixels.bytes/1048576.)+",\"decode_ms\":"+std::to_string(decodeMs)+",\"url\":\"http://127.0.0.1:"+std::to_string(ntohs(address.sin_port))+"/"+token+"\"}");
    std::thread watchdog([&]{while(!stopping&&WaitForSingleObject(parent,200)==WAIT_TIMEOUT){}stopping=true;closesocket(server);});
    struct Guard{std::thread& t;~Guard(){stopping=true;if(t.joinable())t.join();}} guard{watchdog};
    SOCKET client=accept(server,nullptr,nullptr);require(client!=INVALID_SOCKET,"Image stream cancelled");
    DWORD timeout=5000;setsockopt(client,SOL_SOCKET,SO_RCVTIMEO,(char*)&timeout,sizeof(timeout));char http[4096]{};int got=recv(client,http,sizeof(http)-1,0);
    require(got>0&&std::string(http).find("GET /"+token+" ")!=std::string::npos,"Invalid image stream request");
    u_long nonblocking=1;ioctlsocket(client,FIONBIO,&nonblocking);
    std::string response="HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n";require(sendAll(client,response.data(),response.size()),"Image stream closed");
    Uploads uploads(count);std::vector<Key> base;
    // The VO and camera shader are installed only after rawvideo starts. Do
    // not publish real pages before the consumer is ready: those frames could
    // otherwise be drawn by the ordinary video path and permanently lost.
    require(uploads.send(client,pixels,{},false,true),"Image stream closed");
    require(uploads.send(client,pixels,{},false,true),"Image stream closed");
    // Reuse a bounded float overview. Cold EXR sampling is bounded by rows,
    // not the full source size; small TIFFs go straight to their exact decode.
    auto previewStarted=nowMs();std::vector<Key> previewKeys;
    try{
        auto p=std::make_unique<image_preview::Overview>(*r);
        if(image_preview::read(path,*p)||dynamic_cast<ExrReader*>(r.get())){
            if(p->pixels.empty())*p=image_preview::get(path,*r);
            pixels.preview=std::move(p);auto l=pixels.layers[pixels.preview->level];
            for(int y=0;y<l.rows;++y)for(int x=0;x<l.cols;++x)previewKeys.push_back({pixels.preview->level,x,y,l.first+y*l.cols+x});
        }
    }catch(const std::exception& e){fprintf(stderr,"preview: %s\n",e.what());}
    // Keep the consumer clock alive until its installed shader has executed.
    // A finite set of bootstrap frames can all precede VO initialization or
    // minimization and leave both sides waiting forever for the other side.
    auto waiting=nowMs();
    while(!stopping&&!camera(request).id){
        require(nowMs()-waiting<60000,"Image renderer did not become ready");
        require(uploads.send(client,pixels,{},false,true),"Image stream closed");
        Sleep(50);
    }
    if(stopping)return 0;
    if(!previewKeys.empty()){
        require(uploads.send(client,pixels,previewKeys,true),"Image stream closed");
        atomicText(status,"{\"phase\":\"preview\",\"preview_ms\":"+std::to_string(nowMs()-previewStarted)+"}");
    }
    auto decodeStarted=nowMs();pixels.load(*r,status);if(stopping)return 0;
    decodeMs=nowMs()-decodeStarted;
    // Replace provisional pages in place before any other uploads can evict
    // them. Geometry, alpha and color management are identical in both stages.
    if(!previewKeys.empty()){uploads.forget(previewKeys);require(uploads.send(client,pixels,previewKeys,true),"Image stream closed");}
    try{
        image_preview::Overview p(*r);p.exact=true;p.pixels.resize(size_t(p.w)*p.h);
        for(int y=0;y<p.h;++y)for(int x=0;x<p.w;++x)p.pixels[size_t(y)*p.w+x]=pixels.pixel(p.level,x,y);
        image_preview::Lock lock(path);image_preview::write(path,p,sourceIdentity);
    }catch(const std::exception& e){fprintf(stderr,"preview cache: %s\n",e.what());}
    for(int level=int(pixels.layers.size())-1;level>=pinned;--level){auto l=pixels.layers[level];for(int y=0;y<l.rows;++y)for(int x=0;x<l.cols;++x)base.push_back({level,x,y,l.first+y*l.cols+x});}
    bool first=true;
    while(!stopping&&!uploads.complete(base)){if(!uploads.send(client,pixels,base,true,first)){stopping=true;break;}first=false;}
    uint64_t previous=0;
    while(!stopping){
        auto c=camera(request);if(!c.id){Sleep(5);continue;}
        int lod=std::clamp(int(std::floor(std::log2(std::max(1.,std::max(r->w/(c.sx*c.w),r->h/(c.sy*c.h)))))),0,int(pixels.layers.size())-1);
        auto keys=visible(pixels,c,lod);
        if(!uploads.complete(keys)){
            if(!uploads.send(client,pixels,keys,false)){stopping=true;break;}
            continue;
        }
        if(previous!=c.id){
            PROCESS_MEMORY_COUNTERS m{};K32GetProcessMemoryInfo(GetCurrentProcess(),&m,sizeof(m));
            atomicText(status,"{\"phase\":\"viewport\",\"decode_ms\":"+std::to_string(decodeMs)+",\"id\":"+std::to_string(c.id)+",\"source_step\":"+std::to_string(1<<lod)+",\"lod\":"+std::to_string(lod)+",\"uploaded_tiles\":"+std::to_string(uploads.uploaded)+",\"upload_bytes\":"+std::to_string(uploads.sentBytes)+",\"packets\":"+std::to_string(uploads.packets)+",\"worker_peak_mib\":"+std::to_string(m.PeakWorkingSetSize/1048576.)+"}");previous=c.id;
        }
        // Adjacent zoom levels are prepared before the next wheel event. Source
        // pixels are already decoded; this performs only tile copies/uploads.
        bool extra=false;
        if(!full)for(int next:{lod+1,lod-1}){
            if(next<0||next>=int(pixels.layers.size()))continue;
            auto prefetch=visible(pixels,c,next,0);
            if(prefetch.size()+keys.size()+base.size()>size_t(count)*3/4)continue;
            if(!uploads.complete(prefetch)){if(!uploads.send(client,pixels,prefetch,false))stopping=true;extra=true;break;}
        }
        if(!extra)Sleep(5);
    }
    closesocket(client);stopping=true;watchdog.join();CloseHandle(parent);WSACleanup();return 0;
}
} // namespace image_tiles
