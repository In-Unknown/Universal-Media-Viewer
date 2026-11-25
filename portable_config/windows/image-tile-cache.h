// Bounded source cache (RAM or persistent disk tiles) + GPU page cache. Included after Reader
// and socket helpers; transport packets contain only newly requested pages.
#include <unordered_map>
#include <numeric>
#include <chrono>
#include <list>
#include <unordered_set>

namespace image_tiles {
constexpr int edge=256,packetWidth=1024,packetHeight=1025,batch=16;
static double nowMs(){return double(GetTickCount64());}
#include "image-disk-store.h"
struct Layer {int w,h,cols,rows;uint64_t offset;int first;};
class Pyramid {
    void* memory=nullptr;
    std::unique_ptr<DiskStore> disk;
    Reader* vectorSource=nullptr;
    struct Cached {std::shared_ptr<Bytes> data;std::list<int>::iterator age;};
    std::unordered_map<int,Cached> tiles;
    std::list<int> ages;
    uint64_t cachedBytes=0;
    static constexpr uint64_t tileBudget=128ULL*1024*1024;
    std::shared_ptr<Bytes> tile(int id){
        auto it=tiles.find(id);
        if(it!=tiles.end()){ages.splice(ages.begin(),ages,it->second.age);return it->second.data;}
        auto data=std::make_shared<Bytes>(vectorSource?size_t(edge)*edge*4*sizeof(float):disk->tileBytes);
        if(vectorSource){
            size_t level=0;while(level+1<layers.size()&&id>=layers[level+1].first)++level;
            const auto& l=layers[level];int index=id-l.first;
            vectorSource->renderTile(int(level),index%l.cols,index/l.cols,edge,data->data());
        }else disk->read(id,data->data());
        while(cachedBytes+data->size()>tileBudget&&!ages.empty()){
            auto old=tiles.find(ages.back());cachedBytes-=old->second.data->size();tiles.erase(old);ages.pop_back();
        }
        ages.push_front(id);cachedBytes+=data->size();tiles.emplace(id,Cached{data,ages.begin()});return data;
    }
    template<class T> void buildDisk(Reader& r,const fs::path& status){
        const auto& original=layers[0];
        // Bound decoder staging even for unusually wide float/RGBA sources.
        int band=std::max(2,std::min(edge,int((64ULL*1024*1024)/(uint64_t(r.w)*channels*sizeof(T)))));
        band=1<<int(std::floor(std::log2(band)));
        std::vector<T> rows(size_t(r.w)*band*channels),block(size_t(edge)*band*channels);
        auto last=nowMs();
        for(int y=0;y<r.h&&!stopping;y+=band){
            int n=std::min(band,r.h-y);r.packedRows(y,n,rows.data());
            for(int x=0;x<original.cols;++x){
                for(int j=0;j<n;++j)for(int i=0;i<edge;++i)
                    memcpy(block.data()+(size_t(j)*edge+i)*channels,
                        rows.data()+(size_t(j)*r.w+std::min(x*edge+i,r.w-1))*channels,channels*sizeof(T));
                int id=original.first+(y/edge)*original.cols+x;
                disk->write(id,size_t(y%edge)*edge*channels*sizeof(T),block.data(),size_t(n)*edge*channels*sizeof(T));
            }
            if(nowMs()-last>500){atomicText(status,"{\"phase\":\"decode\",\"storage\":\"disk\",\"progress\":"+std::to_string(double(y+n)/r.h)+"}");last=nowMs();}
        }
        rows.clear();rows.shrink_to_fit();block.clear();block.shrink_to_fit();
        for(size_t level=1;level<layers.size()&&!stopping;++level){
            const auto& a=layers[level-1];const auto& b=layers[level];
            atomicText(status,"{\"phase\":\"cache-build\",\"level\":"+std::to_string(level)+"}");
            std::exception_ptr failure;std::mutex failureMutex;std::vector<std::thread> jobs;
            int count=std::max(1,std::min(8,int(std::thread::hardware_concurrency()/2)));
            for(int task=0;task<count;++task)jobs.emplace_back([&,task]{try{
                std::vector<T> inputs[4];for(auto& input:inputs)input.resize(size_t(edge)*edge*channels);
                std::vector<T> out(size_t(edge)*edge*channels);
                for(int index=task;index<b.cols*b.rows&&!stopping;index+=count){
                    int tx=index%b.cols,ty=index/b.cols;
                    for(int j=0;j<2;++j)for(int i=0;i<2;++i)
                        disk->read(a.first+std::min(ty*2+j,a.rows-1)*a.cols+std::min(tx*2+i,a.cols-1),inputs[j*2+i].data());
                    auto sample=[&](int x,int y,int c){
                        x=std::min(x,a.w-1);y=std::min(y,a.h-1);
                        return float(inputs[(y/edge-ty*2)*2+(x/edge-tx*2)][(size_t(y%edge)*edge+x%edge)*channels+c]);
                    };
                    for(int y=0;y<edge;++y)for(int x=0;x<edge;++x){
                        int xx=std::min(tx*edge+x,b.w-1)*2,yy=std::min(ty*edge+y,b.h-1)*2;
                        for(int c=0;c<channels;++c)out[(size_t(y)*edge+x)*channels+c]=T(
                            (sample(xx,yy,c)+sample(xx+1,yy,c)+sample(xx,yy+1,c)+sample(xx+1,yy+1,c))*.25f);
                    }
                    disk->write(b.first+index,0,out.data(),disk->tileBytes);
                }
            }catch(...){std::lock_guard<std::mutex> lock(failureMutex);if(!failure)failure=std::current_exception();}});
            for(auto& j:jobs)j.join();if(failure)std::rethrow_exception(failure);
        }
    }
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
    void allocate(const Reader& r,uint64_t residentLimit=512ULL*1024*1024){
        describe(r);
        MEMORYSTATUSEX mem{};mem.dwLength=sizeof(mem);
        require(GlobalMemoryStatusEx(&mem),"Cannot query available memory");
        // Small images keep their fast resident path; large ones never reserve
        // the full pyramid in RAM, regardless of temporarily available memory.
        if(bytes>residentLimit||bytes>mem.ullAvailPhys/4){disk=std::make_unique<DiskStore>();return;}
        auto deadline=nowMs()+2000;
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
        if(!memory)disk=std::make_unique<DiskStore>();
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
    bool diskBacked()const{return bool(disk)||vectorSource;}
    bool cacheHit()const{return disk&&disk->reused;}
    uint64_t cacheMemory()const{return (disk||vectorSource)?tileBudget:bytes;}
    void load(Reader& r,const fs::path& status,const fs::path& source={}){
        if(r.vector){vectorSource=&r;return;}
        if(!memory&&!disk)allocate(r);
        if(disk){
            auto identity=key(source);
            if(!disk->prepare(source,r.w,r.h,channels,half,pages,status)){
                if(half)buildDisk<Imath::half>(r,status);else buildDisk<float>(r,status);
                disk->publish(source,identity);
            }
            require(key(source)==identity,"Source changed while opening image cache");
            return;
        }
        auto last=nowMs();
        for(int y=0;y<r.h&&!stopping;y+=256){
            r.packedRows(y,std::min(256,r.h-y),(char*)memory+uint64_t(y)*r.w*channels*(half?2:4));
            if(nowMs()-last>500){atomicText(status,"{\"phase\":\"decode\",\"progress\":"+std::to_string(double(y)/r.h)+"}");last=nowMs();}
        }
        for(size_t i=1;i<layers.size()&&!stopping;++i){if(half)reduce<Imath::half>(int(i));else reduce<float>(int(i));}
    }
    struct TileView {
        std::shared_ptr<Bytes> data;
        bool half;int channels,w,h;
        Pixel pixel(int x,int y)const{
            x=std::min(x,w-1);y=std::min(y,h-1);size_t i=(size_t(y)*edge+x)*channels;
            if(half){auto p=(const Imath::half*)data->data()+i;return {float(p[0]),float(p[1]),float(p[2]),channels==4?float(p[3]):1.f};}
            auto p=(const float*)data->data()+i;return {p[0],p[1],p[2],channels==4?p[3]:1.f};
        }
    };
    TileView tileView(int level,int x,int y){
        const auto& l=layers[level];
        return {tile(l.first+y*l.cols+x),half,channels,std::min(edge,l.w-x*edge),std::min(edge,l.h-y*edge)};
    }
    Pixel pixel(int level,int x,int y){
        const auto& l=layers[level];x=std::clamp(x,0,l.w-1);y=std::clamp(y,0,l.h-1);
        if(disk||vectorSource)return tileView(level,x/edge,y/edge).pixel(x%edge,y%edge);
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
    uint32_t generation=0;
    std::vector<Slot> slots;
    std::unordered_map<int,int> resident;
    std::unordered_set<int> replay;
public:
    uint64_t sentBytes=0,packets=0,uploaded=0,hits=0;
    explicit Uploads(int count):planes(size_t(packetWidth)*packetHeight*4),slots(count){}
    void reconnect(){++generation;for(const auto& entry:resident)replay.insert(entry.first);}
    bool has(int id){if(replay.count(id))return false;auto i=resident.find(id);if(i==resident.end())return false;slots[i->second].used=++tick;return true;}
    void put(size_t i,Pixel p){size_t n=size_t(packetWidth)*packetHeight;planes[i]=p.g;planes[n+i]=p.b;planes[2*n+i]=p.r;planes[3*n+i]=p.a;}
    bool send(SOCKET client,Pyramid& source,const std::vector<Key>& keys,bool pin,bool clear=false,const std::unordered_set<int>& protectedPages={}){
        std::vector<std::pair<Key,int>> missing;
        for(const auto& k:keys){
            if(has(k.id)){++hits;continue;}
            auto prior=resident.find(k.id);
            auto best=prior==resident.end()?slots.end():slots.begin()+prior->second;
            if(prior==resident.end())for(auto it=slots.begin();it!=slots.end();++it)if(!it->pinned&&!protectedPages.count(it->id)&&(best==slots.end()||it->used<best->used))best=it;
            require(best!=slots.end(),"GPU tile cache contains no replaceable slot");
            int slot=int(best-slots.begin());if(best->id>=0)resident.erase(best->id);
            bool wasPinned=best->id==k.id&&best->pinned;
            *best={k.id,++tick,pin||wasPinned};resident[k.id]=slot;replay.erase(k.id);missing.push_back({k,slot});
            if(missing.size()==batch)break;
        }
        if(missing.empty()&&!clear)return true;
        ++sequence;put(0,{float(sequence%1024),float(sequence/1024),float(missing.size()),float(generation)});put(1,{877,319,0,1});
        // Three exactly representable half-float integers identify this source
        // instance. A retained packet from the previous file must not initialize
        // the next shader's storage before the new decoder supplies a frame.
        DWORD token=GetCurrentProcessId();
        put(34,{float(token&2047),float((token>>11)&2047),float(token>>22),1});
        // Read/cache tiles before launching conversion jobs: no per-pixel I/O
        // or LRU mutation on worker threads; shared views survive eviction.
        std::vector<Pyramid::TileView> views;
        if(source.diskBacked())for(auto& item:missing)views.push_back(source.tileView(item.first.level,item.first.x,item.first.y));
        const int threads=std::max(1,std::min(int(missing.size()),8));std::vector<std::thread> jobs;
        for(int t=0;t<threads;++t)jobs.emplace_back([&,t]{
            for(size_t i=t;i<missing.size();i+=threads){
                auto [k,slot]=missing[i];put(2+i*2,{float(k.level),float(k.x),float(k.y),1});put(3+i*2,{float(slot),0,0,1});
                for(int y=0;y<edge;++y)for(int x=0;x<edge;++x){
                    auto p=views.empty()?source.pixel(k.level,k.x*edge+x,k.y*edge+y):views[i].pixel(x,y);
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
    require(argc==8||argc==9,"Usage: image-worker --tiles source ready request status cache parent [prewarm]");
    fs::path path=argv[2],ready=argv[3],request=argv[4],status=argv[5];
    HANDLE parent=OpenProcess(SYNCHRONIZE,FALSE,_wtoi(argv[7]));require(parent,"Parent unavailable");
    auto sourceIdentity=key(path);auto r=reader(path);
    Pyramid pixels;pixels.describe(*r);
    const int sourceWidth=r->w,sourceHeight=r->h;const bool vector=r->vector;
    double decodeMs=0;
    int columns=vector?24:32,rows=std::min(columns,(pixels.pages+columns-1)/columns),count=columns*rows;
    bool full=pixels.pages<=count;
    int pinned=0;while(pinned+1<int(pixels.layers.size())&&pixels.pages-pixels.layers[pinned].first>count/4)++pinned;
    if(full)pinned=0;
    WSADATA ws{};require(WSAStartup(MAKEWORD(2,2),&ws)==0,"Socket startup failed");
    SOCKET server=socket(AF_INET,SOCK_STREAM,IPPROTO_TCP);sockaddr_in address{};address.sin_family=AF_INET;address.sin_addr.s_addr=htonl(INADDR_LOOPBACK);
    require(bind(server,(sockaddr*)&address,sizeof(address))==0&&listen(server,1)==0,"Cannot bind image stream");
    int size=sizeof(address);getsockname(server,(sockaddr*)&address,&size);auto token=key(path)+std::to_string(GetCurrentProcessId());
    atomicText(ready,"{\"protocol\":5,\"packet_token\":"+std::to_string(GetCurrentProcessId())+",\"kind\":\"tiles\",\"encoding\":\"extended-srgb-f32-premul\",\"primaries\":\""+r->primaries+"\",\"width\":"+std::to_string(sourceWidth)+",\"height\":"+std::to_string(sourceHeight)+
        ",\"vector\":"+(vector?"true":"false")+",\"logical_width\":"+std::to_string(vector?r->logicalWidth:sourceWidth)+",\"logical_height\":"+std::to_string(vector?r->logicalHeight:sourceHeight)+
        ",\"display_width\":"+std::to_string(r->displayWidth)+",\"display_height\":"+std::to_string(r->displayHeight)+",\"display_unit\":\""+r->displayUnit+"\""+
        ",\"atlas_width\":1024,\"atlas_height\":1025,\"frame_bytes\":16793600,\"cache_columns\":"+std::to_string(columns)+",\"cache_rows\":"+std::to_string(rows)+",\"page_count\":"+std::to_string(pixels.pages)+
        ",\"level_count\":"+std::to_string(pixels.layers.size())+",\"resident\":"+(full?"true":"false")+",\"source_cache_mib\":"+std::to_string(pixels.bytes/1048576.)+",\"decode_ms\":"+std::to_string(decodeMs)+",\"url\":\"http://127.0.0.1:"+std::to_string(ntohs(address.sin_port))+"/"+token+"\"}");
    std::thread watchdog([&]{while(!stopping&&WaitForSingleObject(parent,200)==WAIT_TIMEOUT){}stopping=true;closesocket(server);});
    struct Guard{std::thread& t;~Guard(){stopping=true;if(t.joinable())t.join();}} guard{watchdog};
    bool decoded=false;unsigned connections=0;
    Uploads uploads(count);std::vector<Key> base;
    for(int level=int(pixels.layers.size())-1;level>=pinned;--level){auto l=pixels.layers[level];for(int y=0;y<l.rows;++y)for(int x=0;x<l.cols;++x)base.push_back({level,x,y,l.first+y*l.cols+x});}
    if(argc==9){
        auto began=nowMs();pixels.load(*r,status,path);decodeMs=nowMs()-began;decoded=true;if(!vector)r.reset();
        atomicText(status,"{\"phase\":\"warm-ready\"}");
    }
    while(!stopping){
        SOCKET client=accept(server,nullptr,nullptr);require(client!=INVALID_SOCKET,"Image stream cancelled");
        try{
        DWORD timeout=5000;setsockopt(client,SOL_SOCKET,SO_RCVTIMEO,(char*)&timeout,sizeof(timeout));char http[4096]{};int got=recv(client,http,sizeof(http)-1,0);
        require(got>0&&std::string(http).find("GET /"+token+" ")!=std::string::npos,"Invalid image stream request");
        u_long nonblocking=1;ioctlsocket(client,FIONBIO,&nonblocking);
        std::string response="HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n";require(sendAll(client,response.data(),response.size()),"Image stream closed");
        const bool reused=decoded;uploads.reconnect();++connections;
        // The VO and camera shader are installed only after rawvideo starts. Do
        // not publish real pages before the consumer is ready: those frames could
        // otherwise be drawn by the ordinary video path and permanently lost.
        require(uploads.send(client,pixels,{},false,true),"Image stream closed");
        require(uploads.send(client,pixels,{},false,true),"Image stream closed");
        // Reuse a bounded float overview. Cold EXR sampling is bounded by rows,
        // not the full source size; small TIFFs go straight to their exact decode.
        auto previewStarted=nowMs();std::vector<Key> previewKeys;
        if(!decoded&&!vector)try{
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
        require(key(path)==sourceIdentity,"Source changed before image cache construction");
        auto decodeStarted=nowMs();if(!decoded){pixels.load(*r,status,path);decodeMs=nowMs()-decodeStarted;decoded=true;}if(stopping)return 0;
        // Replace provisional pages in place before any other uploads can evict
        // them. Geometry, alpha and color management are identical in both stages.
        if(!previewKeys.empty()){uploads.forget(previewKeys);require(uploads.send(client,pixels,previewKeys,true),"Image stream closed");}
        if(!reused&&!vector)try{
            image_preview::Overview p(*r);p.exact=true;p.pixels.resize(size_t(p.w)*p.h);
            for(int y=0;y<p.h;++y)for(int x=0;x<p.w;++x)p.pixels[size_t(y)*p.w+x]=pixels.pixel(p.level,x,y);
            image_preview::Lock lock(path);image_preview::write(path,p,sourceIdentity);
        }catch(const std::exception& e){fprintf(stderr,"preview cache: %s\n",e.what());}
        if(!vector)r.reset(); // SVG retains parsed geometry for future region renders.
        bool connected=true;
        // On a revisit, the same shader owns the previous GPU pages. Replay the
        // requested detail into the same slots before touching overview/prefetch data.
        if(reused){
            auto c=camera(request);
            int lod=std::clamp(int(std::floor(std::log2(std::max(1.,std::max(sourceWidth/(c.sx*c.w),sourceHeight/(c.sy*c.h)))))),0,int(pixels.layers.size())-1);
            auto keys=visible(pixels,c,lod);
            if(lod+1<int(pixels.layers.size())){auto next=visible(pixels,c,lod+1);keys.insert(keys.end(),next.begin(),next.end());}
            while(!stopping&&!uploads.complete(keys))if(!uploads.send(client,pixels,keys,full)){connected=false;break;}
        }
        bool first=true;
        while(connected&&!stopping&&!uploads.complete(base)){if(!uploads.send(client,pixels,base,true,first)){connected=false;break;}first=false;}
        uint64_t previous=0;
        while(connected&&!stopping){
            char probe;int peek=recv(client,&probe,1,MSG_PEEK);
            if(peek==0||(peek<0&&WSAGetLastError()!=WSAEWOULDBLOCK))break;
            auto c=camera(request);if(!c.id){Sleep(5);continue;}
            int lod=std::clamp(int(std::floor(std::log2(std::max(1.,std::max(sourceWidth/(c.sx*c.w),sourceHeight/(c.sy*c.h)))))),0,int(pixels.layers.size())-1);
            auto keys=visible(pixels,c,lod);
            // Both levels are visible during trilinear sampling, not optional
            // prefetch. Reporting completion early exposed the pinned overview.
            if(lod+1<int(pixels.layers.size())){auto next=visible(pixels,c,lod+1);keys.insert(keys.end(),next.begin(),next.end());}
            std::unordered_set<int> protectedPages;
            for(const auto& k:keys)protectedPages.insert(k.id);
            if(!uploads.complete(keys)){
                if(!uploads.send(client,pixels,keys,false,false,protectedPages)){connected=false;break;}
                continue;
            }
            if(previous!=c.id){
                PROCESS_MEMORY_COUNTERS m{};K32GetProcessMemoryInfo(GetCurrentProcess(),&m,sizeof(m));
                atomicText(status,"{\"phase\":\"viewport\",\"reused\":"+std::string(reused?"true":"false")+",\"connections\":"+std::to_string(connections)+",\"storage\":\""+std::string(pixels.diskBacked()?"disk":"memory")+"\",\"cache_hit\":"+(pixels.cacheHit()?"true":"false")+",\"source_ram_limit_mib\":"+std::to_string(pixels.cacheMemory()/1048576.)+",\"decode_ms\":"+std::to_string(decodeMs)+",\"id\":"+std::to_string(c.id)+",\"source_step\":"+std::to_string(1<<lod)+",\"lod\":"+std::to_string(lod)+",\"uploaded_tiles\":"+std::to_string(uploads.uploaded)+",\"upload_bytes\":"+std::to_string(uploads.sentBytes)+",\"packets\":"+std::to_string(uploads.packets)+",\"worker_peak_mib\":"+std::to_string(m.PeakWorkingSetSize/1048576.)+"}");previous=c.id;
            }
            // Adjacent zoom levels are prepared before the next wheel event. Source
            // pixels are decoded; disk-backed images fetch only requested tiles.
            bool extra=false;
            if(!full)for(int next:{lod+2,lod-1}){
                if(next<0||next>=int(pixels.layers.size()))continue;
                auto prefetch=visible(pixels,c,next,0);
                if(prefetch.size()+keys.size()+base.size()>size_t(count)*3/4)continue;
                if(!uploads.complete(prefetch)){if(!uploads.send(client,pixels,prefetch,false,false,protectedPages))connected=false;extra=true;break;}
            }
            if(!extra)Sleep(5);
        }
        }catch(const std::exception& e){
            if(std::string(e.what())!="Image stream closed")throw;
        }
        closesocket(client);
    }
    stopping=true;watchdog.join();CloseHandle(parent);WSACleanup();return 0;
}
} // namespace image_tiles
