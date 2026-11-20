// Shared bounded overview, in the Reader's premultiplied linear working space.
// A cold scanline EXR samples rows; the resident decoder replaces it with the
// exact area mip. Neither representation is ever used as full-resolution data.
#include "cover-common.h"
namespace image_preview {
struct Overview {
    int w=0,h=0,level=0;bool exact=false;
    std::vector<Pixel> pixels;
    explicit Overview(const Reader& r):w(r.w),h(r.h){
        while(w>512||h>512){w=(w+1)/2;h=(h+1)/2;++level;}
    }
};
static fs::path location(const fs::path& source){
    return viewer_paths::cacheRoot()/"image-previews-v1"/(key(source)+".rgba");
}
struct Lock {
    HANDLE handle=nullptr;bool owned=false;
    explicit Lock(const fs::path& source){
        auto name=L"Local\\mpv-image-preview-"+fs::path(key(source)).wstring();
        handle=CreateMutexW(nullptr,FALSE,name.c_str());require(handle,"Cannot lock preview");
        auto start=GetTickCount64();
        while(!stopping&&GetTickCount64()-start<15000){
            auto result=WaitForSingleObject(handle,50);
            if(result==WAIT_OBJECT_0||result==WAIT_ABANDONED){owned=true;break;}
        }
        if(!owned){CloseHandle(handle);handle=nullptr;throw std::runtime_error("Preview cancelled or busy");}
    }
    ~Lock(){if(owned)ReleaseMutex(handle);if(handle)CloseHandle(handle);}
};
static bool read(const fs::path& source,Overview& p){
    std::ifstream f(location(source),std::ios::binary);uint32_t header[5]{};
    f.read((char*)header,sizeof(header));
    if(!f||header[0]!=0x3156504d||header[1]!=unsigned(p.w)||header[2]!=unsigned(p.h)||header[3]!=unsigned(p.level))return false;
    std::vector<Pixel> data(size_t(p.w)*p.h);f.read((char*)data.data(),data.size()*sizeof(Pixel));
    if(!f||f.peek()!=EOF)return false;
    for(auto v:data)if(!std::isfinite(v.r)||!std::isfinite(v.g)||!std::isfinite(v.b)||!std::isfinite(v.a))return false;
    p.pixels=std::move(data);p.exact=header[4]==1;return true;
}
// Atomic publication and a small disk budget; no multi-gigabyte disk pyramid.
static void write(const fs::path& source,const Overview& p,const std::string& identity){
    require(key(source)==identity,"Source changed while decoding preview");
    auto target=location(source);fs::create_directories(target.parent_path());
    auto temp=target;temp+=L"."+std::to_wstring(GetCurrentProcessId())+L".pending";
    uint32_t header[]={0x3156504d,unsigned(p.w),unsigned(p.h),unsigned(p.level),unsigned(p.exact)};
    {std::ofstream f(temp,std::ios::binary);f.write((char*)header,sizeof(header));f.write((char*)p.pixels.data(),p.pixels.size()*sizeof(Pixel));require(bool(f),"Cannot write preview");}
    bool moved=false;
    for(int i=0;i<50&&!moved;++i){moved=MoveFileExW(temp.c_str(),target.c_str(),MOVEFILE_REPLACE_EXISTING)!=0;if(!moved)Sleep(2);}
    if(!moved){DeleteFileW(temp.c_str());return;}
    struct Entry{fs::path path;uint64_t bytes;fs::file_time_type time;};
    std::error_code ec;std::vector<Entry> entries;uint64_t total=0;
    for(auto& e:fs::directory_iterator(target.parent_path(),ec))if(e.path().extension()==L".rgba"){
        auto size=e.file_size(ec);if(ec)continue;auto time=e.last_write_time(ec);if(ec)continue;
        total+=size;entries.push_back({e.path(),size,time});
    }
    // Snapshot metadata before sorting: another process may trim concurrently.
    std::sort(entries.begin(),entries.end(),[](const auto& a,const auto& b){return a.time<b.time;});
    for(auto& e:entries){if(total<=256ULL*1024*1024)break;if(e.path==target)continue;if(fs::remove(e.path,ec))total-=e.bytes;}
}
static Overview get(const fs::path& source,Reader& r){
    auto identity=key(source);Overview p(r);Lock lock(source);if(read(source,p))return p;
    p.pixels.resize(size_t(p.w)*p.h);std::vector<Pixel> row;
    // Read one scanline per overview row, average horizontally in linear light.
    // This deliberately provisional cold preview has bounded RAM, including
    // for the 64K EXR. Complete mip generation later supplies exact filtering.
    int step=1<<p.level;
    for(int y=0;y<p.h&&!stopping;++y){
        r.rows(std::min(r.h-1,y*step+step/2),1,row);
        for(int x=0;x<p.w;++x){Pixel v{0,0,0,0};int end=std::min(r.w,(x+1)*step);
            for(int i=x*step;i<end;++i){v.r+=row[i].r;v.g+=row[i].g;v.b+=row[i].b;v.a+=row[i].a;}
            float n=float(end-x*step);p.pixels[size_t(y)*p.w+x]={v.r/n,v.g/n,v.b/n,v.a/n};
        }
    }
    require(!stopping,"Preview cancelled");
    // A read-only/full cache must not discard a successfully decoded preview.
    try{write(source,p,identity);}catch(const std::exception& e){fprintf(stderr,"preview cache: %s\n",e.what());}
    return p;
}
static int exportPNG(const fs::path& source,const fs::path& output){
    auto r=reader(source);auto p=get(source,*r);
    // Shell icons are SDR sRGB. Player previews retain the float working gamut
    // and go through the same output color management as the exact image.
    cmsCIExyY white{.3127,.3290,1};cmsCIExyYTRIPLE prim{{.64,.33,1},{.30,.60,1},{.15,.06,1}};
    if(r->primaries=="display-p3")prim={{.68,.32,1},{.265,.69,1},{.15,.06,1}};
    else if(r->primaries=="adobe")prim={{.64,.33,1},{.21,.71,1},{.15,.06,1}};
    else if(r->primaries=="bt.2020")prim={{.708,.292,1},{.170,.797,1},{.131,.046,1}};
    auto curve=cmsBuildGamma(nullptr,1);cmsToneCurve* curves[]={curve,curve,curve};
    auto from=cmsCreateRGBProfile(&white,&prim,curves),to=cmsCreate_sRGBProfile();
    auto transform=cmsCreateTransform(from,TYPE_RGBA_FLT,to,TYPE_RGBA_FLT,INTENT_RELATIVE_COLORIMETRIC,cmsFLAGS_COPY_ALPHA|cmsFLAGS_NOOPTIMIZE);
    require(transform,"Cannot create preview color transform");
    for(auto& v:p.pixels)if(v.a>0){v.r/=v.a;v.g/=v.a;v.b/=v.a;}
    cmsDoTransform(transform,p.pixels.data(),p.pixels.data(),DWORD(p.pixels.size()));
    cmsDeleteTransform(transform);cmsCloseProfile(from);cmsCloseProfile(to);cmsFreeToneCurve(curve);
    cover::Pixels image;image.w=p.w;image.h=p.h;image.data.resize(p.pixels.size()*4);
    for(size_t i=0;i<p.pixels.size();++i){auto v=p.pixels[i];float c[]={v.b,v.g,v.r,v.a};for(int j=0;j<4;++j)image.data[i*4+j]=BYTE(std::lround(std::clamp(c[j],0.f,1.f)*255));}
    CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED);bool ok=cover::save(output.wstring(),image);CoUninitialize();
    require(ok,"Cannot save preview PNG");return 0;
}
}
