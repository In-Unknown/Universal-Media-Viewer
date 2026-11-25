// Native merged/scanline image readers. Production uses bounded RAM/disk pyramids
// and GPU page transport in image-tile-cache.h; legacy ROI code remains below.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <winsock2.h>
#include <windows.h>
#include <bcrypt.h>
#include <psapi.h>
#include <OpenEXR/ImfInputFile.h>
#include <OpenEXR/ImfHeader.h>
#include <OpenEXR/ImfChannelList.h>
#include <OpenEXR/ImfFrameBuffer.h>
#include <OpenEXR/ImfChromaticitiesAttribute.h>
#include <OpenEXR/ImfChromaticities.h>
#include <OpenEXR/ImfStandardAttributes.h>
#include <OpenEXR/ImfThreading.h>
#include <tiffio.h>
#include <lcms2.h>
#include <Imath/half.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <functional>
#include <memory>
#include <mutex>
#include <sstream>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>
using Bytes=std::vector<unsigned char>;
namespace fs=std::filesystem;
static void require(bool ok,const char* why){if(!ok)throw std::runtime_error(why);}
class File {
    std::ifstream f;std::mutex mutex;
public:
    uint64_t size;
    explicit File(const std::wstring& p):f(fs::path(p),std::ios::binary),size(fs::file_size(p)){require(bool(f),"Cannot open image");}
    Bytes read(uint64_t offset,size_t n){
        require(offset<=size&&n<=size-offset,"Truncated source");
        std::lock_guard<std::mutex> lock(mutex);Bytes b(n);
        f.clear();f.seekg(offset);f.read((char*)b.data(),n);require(bool(f),"Image read failed");return b;
    }
};
class MediaSource {
public:
    std::string format,contentType;virtual ~MediaSource()=default;
    virtual uint64_t size()const=0;virtual size_t metadataSize()const=0;
    virtual Bytes read(uint64_t,size_t)=0;
};
#include "image-composite-source.h"
struct Pixel {float r=0,g=0,b=0,a=1;};
static_assert(sizeof(Pixel)==16);
// Float working pixels are premultiplied linear RGB in declared primaries.
// Retain standard ICC source gamuts, avoiding negative Rec.709 components for
// P3 colors before mpv's input transfer and preserving its source gamut mapping.
// carries extended sRGB, not an ambiguously tagged linear video. Negative and
// >1 values remain representable; no gamut clamp, exposure or output transform.
static float encodeSRGB(float v){
    float a=std::abs(v);return std::copysign(a<=.0031308f?12.92f*a:1.055f*std::pow(a,1.f/2.4f)-.055f,v);
}
static Pixel displayPixel(Pixel p){
    if(p.a<=0)return {0,0,0,0};
    p.r=p.a*encodeSRGB(p.r/p.a);p.g=p.a*encodeSRGB(p.g/p.a);p.b=p.a*encodeSRGB(p.b/p.a);return p;
}
static int AW=4096,PH=2560,PY=2561,AH=3073;
static constexpr int PW=1024;
static std::atomic<bool> stopping{false};
static std::mutex statusMutex;
static std::string utf8(const std::wstring& s){
    int n=WideCharToMultiByte(CP_UTF8,0,s.data(),int(s.size()),nullptr,0,nullptr,nullptr);
    std::string r(n,0);WideCharToMultiByte(CP_UTF8,0,s.data(),int(s.size()),r.data(),n,nullptr,nullptr);return r;
}
static void atomicText(const fs::path& path,const std::string& text){
    std::lock_guard<std::mutex> lock(statusMutex);
    auto tmp=path;tmp+=L".pending";
    {std::ofstream f(tmp,std::ios::binary);f<<text;require(bool(f),"Cannot write image status");}
    for(int attempt=0;;++attempt){
        if(MoveFileExW(tmp.c_str(),path.c_str(),MOVEFILE_REPLACE_EXISTING))break;
        auto error=GetLastError();
        require(attempt<50&&(error==ERROR_SHARING_VIOLATION||error==ERROR_ACCESS_DENIED),"Cannot publish image status");
        Sleep(2); // Lua may hold the old status briefly; never publish partial JSON.
    }
}
class Reader {
public:
    int w=0,h=0;bool hdr=false,hasAlpha=false,nativeHalf=false;std::string primaries="bt.709";virtual ~Reader()=default;
    bool vector=false;double logicalWidth=0,logicalHeight=0;
    double displayWidth=0,displayHeight=0;std::string displayUnit;
    virtual void renderTile(int,int,int,int,void*){throw std::runtime_error("Not a vector reader");}
    virtual void rows(int y,int n,std::vector<Pixel>& out)=0;
    virtual void packedRows(int y,int n,void* dst){
        std::vector<Pixel> p;rows(y,n,p);auto f=(float*)dst;int channels=hasAlpha?4:3;
        for(size_t i=0;i<p.size();++i)memcpy(f+i*channels,&p[i],channels*sizeof(float));
    }
};
#ifdef VIEWER_VECTOR
#include "image-vector-reader.h"
#endif
class ExrReader:public Reader {
    Imf::InputFile input;Imath::Box2i box;Imath::M44f matrix;bool transform=false;
public:
    explicit ExrReader(const fs::path& path):input(utf8(path.wstring()).c_str(),std::max(1u,std::min(12u,std::thread::hardware_concurrency()/2))){
        box=input.header().dataWindow();w=box.max.x-box.min.x+1;h=box.max.y-box.min.y+1;hdr=true;
        require(w>0&&h>0&&w<=300000&&h<=300000,"EXR dimensions unsupported");
        for(auto name:{"R","G","B"}){auto c=input.header().channels().findChannel(name);require(c&&c->xSampling==1&&c->ySampling==1,"EXR requires full-resolution RGB");}
        if(Imf::hasChromaticities(input.header())){matrix=Imf::RGBtoXYZ(Imf::chromaticities(input.header()),1)*Imf::XYZtoRGB(Imf::Chromaticities(),1);transform=true;}
        hasAlpha=input.header().channels().findChannel("A")!=nullptr;
        nativeHalf=!transform;
        for(auto name:{"R","G","B","A"})if(auto c=input.header().channels().findChannel(name))nativeHalf=nativeHalf&&c->type==Imf::HALF;
    }
    void packedRows(int y,int n,void* dst)override{
        if(!nativeHalf){Reader::packedRows(y,n,dst);return;}
        Imf::FrameBuffer fb;int channels=hasAlpha?4:3;const char* names[]={"R","G","B","A"};
        for(int c=0;c<channels;++c)fb.insert(names[c],Imf::Slice::Make(Imf::HALF,(char*)dst+2*c,Imath::V2i(box.min.x,box.min.y+y),w,n,size_t(2)*channels,size_t(2)*channels*w,1,1,0,false,false));
        input.setFrameBuffer(fb);input.readPixels(y+box.min.y,y+n-1+box.min.y);
    }
    void rows(int y,int n,std::vector<Pixel>& out)override{
        out.resize(size_t(w)*n);Imf::FrameBuffer fb;
        for(int c=0;c<4;++c){
            const char* names[]={"R","G","B","A"};
            fb.insert(names[c],Imf::Slice::Make(Imf::FLOAT,(char*)out.data()+4*c,Imath::V2i(box.min.x,box.min.y+y),w,n,sizeof(Pixel),sizeof(Pixel)*w,1,1,c==3?1:0));
        }
        input.setFrameBuffer(fb);input.readPixels(y+box.min.y,y+n-1+box.min.y);
        if(transform)for(auto& p:out){Imath::V3f v(p.r,p.g,p.b);v=v*matrix;p.r=v.x;p.g=v.y;p.b=v.z;}
    }
};
struct TiffIO {TiffCompositeSource source;uint64_t pos=0;explicit TiffIO(const fs::path& p):source(p.wstring()){}};
class TiffReader:public Reader {
    TiffIO io;TIFF* t=nullptr;uint16_t bits=0,samples=0;bool associated=false;cmsHTRANSFORM transform=nullptr;Bytes scan;std::vector<float> srgb;
public:
    explicit TiffReader(const fs::path& path):io(path){
        t=TIFFClientOpen("merged","rm",&io,
            [](thandle_t h,void* p,tmsize_t n)->tmsize_t{try{auto& x=*(TiffIO*)h;auto b=x.source.read(x.pos,size_t(n));memcpy(p,b.data(),b.size());x.pos+=b.size();return b.size();}catch(...){return -1;}},
            [](thandle_t,void*,tmsize_t)->tmsize_t{return -1;},
            [](thandle_t h,toff_t p,int whence)->toff_t{auto& x=*(TiffIO*)h;x.pos=(whence==SEEK_SET?0:whence==SEEK_CUR?x.pos:x.source.size())+p;return x.pos;},
            [](thandle_t)->int{return 0;},[](thandle_t h)->toff_t{return ((TiffIO*)h)->source.size();},
            [](thandle_t,void**,toff_t*)->int{return 0;},[](thandle_t,void*,toff_t){});
        require(t,"Cannot open merged TIFF");
        uint32_t width,height;TIFFGetField(t,TIFFTAG_IMAGEWIDTH,&width);TIFFGetField(t,TIFFTAG_IMAGELENGTH,&height);w=width;h=height;
        uint16_t photo,planar,orientation=1,sampleFormat=SAMPLEFORMAT_UINT;
        TIFFGetFieldDefaulted(t,TIFFTAG_BITSPERSAMPLE,&bits);TIFFGetFieldDefaulted(t,TIFFTAG_SAMPLESPERPIXEL,&samples);
        TIFFGetFieldDefaulted(t,TIFFTAG_PHOTOMETRIC,&photo);TIFFGetFieldDefaulted(t,TIFFTAG_PLANARCONFIG,&planar);TIFFGetFieldDefaulted(t,TIFFTAG_ORIENTATION,&orientation);
        TIFFGetFieldDefaulted(t,TIFFTAG_SAMPLEFORMAT,&sampleFormat);
        require(w>0&&h>0&&w<=300000&&h<=300000,"TIFF dimensions unsupported");
        require(sampleFormat==SAMPLEFORMAT_UINT&&photo==PHOTOMETRIC_RGB&&planar==PLANARCONFIG_CONTIG&&(bits==8||bits==16)&&(samples==3||samples==4)&&!TIFFIsTiled(t)&&orientation==1,
            "Large TIFF requires top-left scanline RGB/RGBA, 8 or 16 bit");
        hasAlpha=samples==4;
        uint16_t extra=0;uint16_t* kinds=nullptr;
        if(TIFFGetField(t,TIFFTAG_EXTRASAMPLES,&extra,&kinds)&&extra)associated=kinds[0]==EXTRASAMPLE_ASSOCALPHA;
        scan.resize(size_t(TIFFScanlineSize64(t)));
        cmsHPROFILE profile=nullptr;uint32_t length=0;void* icc=nullptr;
        bool tagged=TIFFGetField(t,TIFFTAG_ICCPROFILE,&length,&icc);
        if(tagged){profile=cmsOpenProfileFromMem(icc,length);require(profile,"Invalid TIFF ICC profile");}
        else profile=cmsCreate_sRGBProfile();
        cmsCIExyY white{.3127,.3290,1};cmsCIExyYTRIPLE prim{{.64,.33,1},{.30,.60,1},{.15,.06,1}};
        auto curve=cmsBuildGamma(nullptr,1);cmsToneCurve* curves[]={curve,curve,curve};
        if(tagged){
            // Retain known source gamuts through the renderer's gamut mapping.
            // Matching PCS colorants also works for a different input TRC; the
            // ICC transform below is still responsible for the actual encoding.
            struct Space{const char* name;cmsCIExyYTRIPLE prim;};
            Space spaces[]={
                {"bt.709",{{.64,.33,1},{.30,.60,1},{.15,.06,1}}},
                {"display-p3",{{.68,.32,1},{.265,.69,1},{.15,.06,1}}},
                {"adobe",{{.64,.33,1},{.21,.71,1},{.15,.06,1}}},
                {"bt.2020",{{.708,.292,1},{.170,.797,1},{.131,.046,1}}}
            };
            prim=spaces[3].prim;primaries="bt.2020";
            for(const auto& s:spaces){
                auto candidate=cmsCreateRGBProfile(&white,&s.prim,curves);bool match=true;
                for(auto tag:{cmsSigRedColorantTag,cmsSigGreenColorantTag,cmsSigBlueColorantTag}){
                    auto a=(const cmsCIEXYZ*)cmsReadTag(profile,tag),b=(const cmsCIEXYZ*)cmsReadTag(candidate,tag);
                    if(!a||!b||std::abs(a->X-b->X)>.0002||std::abs(a->Y-b->Y)>.0002||std::abs(a->Z-b->Z)>.0002)match=false;
                }
                cmsCloseProfile(candidate);
                if(match){prim=s.prim;primaries=s.name;break;}
            }
        }
        auto linear=cmsCreateRGBProfile(&white,&prim,curves);
        if(tagged||associated)transform=cmsCreateTransform(profile,TYPE_RGBA_FLT,linear,TYPE_RGBA_FLT,INTENT_RELATIVE_COLORIMETRIC,cmsFLAGS_COPY_ALPHA|cmsFLAGS_NOOPTIMIZE);
        else {srgb.resize(1u<<bits);for(size_t i=0;i<srgb.size();++i){float v=float(i)/(srgb.size()-1);srgb[i]=v<=.04045f?v/12.92f:std::pow((v+.055f)/1.055f,2.4f);}}
        cmsCloseProfile(profile);cmsCloseProfile(linear);cmsFreeToneCurve(curve);require(transform||!srgb.empty(),"TIFF color transform failed");
    }
    ~TiffReader(){if(t)TIFFClose(t);if(transform)cmsDeleteTransform(transform);}
    void rows(int y,int n,std::vector<Pixel>& out)override{
        out.resize(size_t(w)*n);
        for(int row=0;row<n;++row){
            require(TIFFReadScanline(t,scan.data(),y+row,0)>=0,"TIFF scanline decode failed");auto p=out.data()+size_t(row)*w;
            for(int x=0;x<w;++x){float v[4]={0,0,0,1};for(int c=0;c<samples;++c){unsigned code=bits==8?scan[size_t(x)*samples+c]:((uint16_t*)scan.data())[size_t(x)*samples+c];v[c]=!srgb.empty()&&c<3?srgb[code]:code/(bits==8?255.f:65535.f);}if(associated&&v[3]>0)for(int c=0;c<3;++c)v[c]/=v[3];p[x]={v[0],v[1],v[2],v[3]};}
            if(transform)cmsDoTransform(transform,p,p,w);
            for(int x=0;x<w;++x){p[x].r*=p[x].a;p[x].g*=p[x].a;p[x].b*=p[x].a;}
        }
    }
};
static std::unique_ptr<Reader> reader(const fs::path& p){
    std::ifstream f(p,std::ios::binary);unsigned char magic[4]{};f.read((char*)magic,4);
    if(magic[0]==0x76&&magic[1]==0x2f&&magic[2]==0x31&&magic[3]==1)return std::make_unique<ExrReader>(p);
    if((magic[0]=='I'&&magic[1]=='I'&&(magic[2]==42||magic[2]==43)&&magic[3]==0)||
       (magic[0]=='M'&&magic[1]=='M'&&magic[2]==0&&(magic[3]==42||magic[3]==43)))return std::make_unique<TiffReader>(p);
#ifdef VIEWER_VECTOR
    auto extension=p.extension().wstring();for(auto& c:extension)c=towlower(c);
    if(extension==L".ai"&&magic[0]=='%'&&magic[1]=='P'&&magic[2]=='D'&&magic[3]=='F')return std::make_unique<IllustratorPdfReader>(p);
    return std::make_unique<SvgReader>(p);
#else
    throw std::runtime_error("Image content is neither EXR nor TIFF");
#endif
}
struct Level {int w,h,step;fs::path path;};
struct CacheLease {
    std::vector<HANDLE> handles;
    void acquire(const std::vector<Level>& levels){
        if(!handles.empty())return;
        for(const auto& l:levels){
            HANDLE h=CreateFileW(l.path.c_str(),GENERIC_READ,FILE_SHARE_READ|FILE_SHARE_WRITE,nullptr,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,nullptr);
            require(h!=INVALID_HANDLE_VALUE,"Cannot retain pyramid cache");handles.push_back(h);
        }
    }
    ~CacheLease(){for(auto h:handles)CloseHandle(h);}
};
static CacheLease lease;
static std::vector<Level> levels;static std::atomic<bool> pyramidReady{false};
static std::string key(const fs::path& path){
    auto text=fs::absolute(path).wstring()+L"|"+std::to_wstring(fs::file_size(path))+L"|"+std::to_wstring(fs::last_write_time(path).time_since_epoch().count())+L"|linear-pyramid-v4-source-gamut-premultiplied";
    BYTE digest[32];BCRYPT_ALG_HANDLE alg=nullptr;BCRYPT_HASH_HANDLE hash=nullptr;
    require(BCryptOpenAlgorithmProvider(&alg,BCRYPT_SHA256_ALGORITHM,nullptr,0)>=0,"Hash failed");
    BCryptCreateHash(alg,&hash,nullptr,0,nullptr,0,0);BCryptHashData(hash,(PUCHAR)text.data(),ULONG(text.size()*2),0);BCryptFinishHash(hash,digest,32,0);BCryptDestroyHash(hash);BCryptCloseAlgorithmProvider(alg,0);
    std::string result;for(auto c:digest){result+="0123456789abcdef"[c>>4];result+="0123456789abcdef"[c&15];}return result;
}
static bool cachedLevels(){
    for(const auto& l:levels)if(!fs::exists(l.path)||fs::file_size(l.path)!=uint64_t(l.w)*l.h*sizeof(Pixel))return false;
    return true;
}
static void buildPyramid(Reader& r,const fs::path& status){
    auto l=levels[0];std::vector<Pixel> block,acc(l.w,Pixel{0,0,0,0});
    auto tmp=l.path;tmp+=L".pending";std::ofstream f(tmp,std::ios::binary);int accumulated=0;auto last=GetTickCount64();
    for(int y=0;y<r.h&&!stopping;y+=16){
        int n=std::min(16,r.h-y);r.rows(y,n,block);
        for(int row=0;row<n;++row){
            for(int x=0;x<r.w;++x){auto& a=acc[x/l.step];auto p=block[size_t(row)*r.w+x];a.r+=p.r;a.g+=p.g;a.b+=p.b;a.a+=p.a;}
            ++accumulated;
            if(accumulated==l.step||y+row+1==r.h){
                for(int x=0;x<l.w;++x){float d=float(accumulated*std::min(l.step,r.w-x*l.step));acc[x].r/=d;acc[x].g/=d;acc[x].b/=d;acc[x].a/=d;}
                f.write((char*)acc.data(),acc.size()*sizeof(Pixel));require(bool(f),"Mip write failed");std::fill(acc.begin(),acc.end(),Pixel{0,0,0,0});accumulated=0;
            }
        }
        if(GetTickCount64()-last>500){atomicText(status,"{\"phase\":\"pyramid\",\"progress\":"+std::to_string(double(y+n)/r.h)+"}");last=GetTickCount64();}
    }
    f.close();if(stopping){fs::remove(tmp);return;}require(MoveFileExW(tmp.c_str(),l.path.c_str(),MOVEFILE_REPLACE_EXISTING)!=0,"Cannot publish mip");
    for(size_t i=1;i<levels.size();++i){
        auto prev=levels[i-1],next=levels[i];std::ifstream in(prev.path,std::ios::binary);
        tmp=next.path;tmp+=L".pending";std::ofstream output(tmp,std::ios::binary);
        std::vector<Pixel> rows(size_t(prev.w)*2),dest(next.w);
        for(int y=0;y<prev.h;y+=2){
            if(stopping){output.close();fs::remove(tmp);return;}
            int n=std::min(2,prev.h-y);in.read((char*)rows.data(),size_t(prev.w)*n*sizeof(Pixel));require(bool(in),"Mip read failed");
            for(int x=0;x<next.w;++x){Pixel p{0,0,0,0};int count=0;for(int dy=0;dy<n;++dy)for(int dx=x*2;dx<std::min(prev.w,x*2+2);++dx){auto a=rows[dy*prev.w+dx];p.r+=a.r;p.g+=a.g;p.b+=a.b;p.a+=a.a;++count;}dest[x]={p.r/count,p.g/count,p.b/count,p.a/count};}
            output.write((char*)dest.data(),dest.size()*sizeof(Pixel));
        }
        output.close();require(MoveFileExW(tmp.c_str(),next.path.c_str(),MOVEFILE_REPLACE_EXISTING)!=0,"Cannot publish mip");
    }
    lease.acquire(levels);pyramidReady=true;atomicText(status,"{\"phase\":\"ready\",\"progress\":1}");
}
struct View {double x=0,y=0,w=0,h=0;int width=0,height=0;uint64_t id=0;};
// Do not keep an unbounded collection of old image pyramids. Active readers
// keep their files open; Windows prevents deletion while another view uses them.
static void pruneCache(const fs::path& cache,const std::string& current){
    struct Entry{fs::path path;fs::file_time_type time;uint64_t bytes;};
    std::vector<Entry> entries;uint64_t total=0;std::error_code ec;
    for(const auto& e:fs::directory_iterator(cache)){
        if(e.is_regular_file()&&e.path().extension()==L".pending"&&fs::file_time_type::clock::now()-e.last_write_time()>std::chrono::hours(24))fs::remove(e.path(),ec);
        if(e.is_regular_file()&&e.path().extension()==L".rgba"){
        auto bytes=e.file_size();total+=bytes;
        if(e.path().filename().string().find(current)!=0)entries.push_back({e.path(),e.last_write_time(),bytes});
    }
    }
    std::sort(entries.begin(),entries.end(),[](const Entry& a,const Entry& b){return a.time<b.time;});
    for(const auto& e:entries){if(total<=uint64_t(4)*1024*1024*1024)break;if(fs::remove(e.path,ec))total-=e.bytes;}
}
static View readView(const fs::path& path,int w,int h){
    std::ifstream f(path);View v;double cx,cy,sx,sy,cw,ch;
    if(f>>v.id>>cx>>cy>>sx>>sy>>cw>>ch&&std::isfinite(cx)&&std::isfinite(cy)&&std::isfinite(sx)&&std::isfinite(sy)&&sx>0&&sy>0&&cw>0&&ch>0&&cw<=32768&&ch<=32768){
        double step=std::max(1.0,std::max(w/(sx*cw),h/(sy*ch)));
        double x0=(0-cx)/sx+.5,y0=(0-cy)/sy+.5,x1=(1-cx)/sx+.5,y1=(1-cy)/sy+.5;
        v.x=std::clamp(std::floor(x0*w-32*step),0.,double(w-1));v.y=std::clamp(std::floor(y0*h-32*step),0.,double(h-1));
        v.w=std::max(1.,std::min(double(w),std::ceil(x1*w+32*step))-v.x);
        v.h=std::max(1.,std::min(double(h),std::ceil(y1*h+32*step))-v.y);
        step=std::max(step,std::max(v.w/AW,v.h/PH));
        v.width=std::max(1,std::min(AW,int(std::ceil(v.w/step))));v.height=std::max(1,std::min(PH,int(std::ceil(v.h/step))));
    }
    return v;
}
static void region(Reader& r,const View& v,std::vector<Pixel>& dst,const std::function<bool()>& cancelled){
    double step=std::min(v.w/v.width,v.h/v.height);const Level* level=nullptr;
    if(pyramidReady)for(const auto& l:levels)if(l.step<=step)level=&l;
    int sourceW=level?level->w:r.w,sourceH=level?level->h:r.h,scale=level?level->step:1;
    std::ifstream in;if(level)in.open(level->path,std::ios::binary);
    std::vector<Pixel> block,acc(v.width);int loaded=-1;
    auto rowAt=[&](int y)->const Pixel*{
        y=std::clamp(y,0,sourceH-1);int start=y/16*16;
        if(start!=loaded){
            if(cancelled())throw std::runtime_error("superseded");int n=std::min(16,sourceH-start);
            if(level){block.resize(size_t(sourceW)*n);in.seekg(uint64_t(start)*sourceW*sizeof(Pixel));in.read((char*)block.data(),block.size()*sizeof(Pixel));require(bool(in),"Mip read failed");}
            else r.rows(start,n,block);loaded=start;
        }return block.data()+size_t(y-loaded)*sourceW;
    };
    for(int y=0;y<v.height;++y){
        if(cancelled())throw std::runtime_error("superseded");std::fill(acc.begin(),acc.end(),Pixel{0,0,0,0});
        double ya=(v.y+y*v.h/v.height)/scale,yb=(v.y+(y+1)*v.h/v.height)/scale;
        for(int iy=int(std::floor(ya));iy<int(std::ceil(yb));++iy){
            auto row=rowAt(iy);double wy=std::max(0.,std::min(yb,iy+1.)-std::max(ya,double(iy)));
            for(int x=0;x<v.width;++x){
                double xa=(v.x+x*v.w/v.width)/scale,xb=(v.x+(x+1)*v.w/v.width)/scale;
                for(int ix=int(std::floor(xa));ix<int(std::ceil(xb));++ix){
                    float weight=float(wy*std::max(0.,std::min(xb,ix+1.)-std::max(xa,double(ix)))/((xb-xa)*(yb-ya)));
                    auto p=row[std::clamp(ix,0,sourceW-1)];auto& a=acc[x];a.r+=p.r*weight;a.g+=p.g*weight;a.b+=p.b*weight;a.a+=p.a*weight;
                }
            }
        }std::transform(acc.begin(),acc.end(),dst.begin()+size_t(y+1)*AW,displayPixel);
    }
}
static bool sendAll(SOCKET socket,const void* ptr,size_t size){
    auto p=(const char*)ptr;while(size&&!stopping){fd_set writable;FD_ZERO(&writable);FD_SET(socket,&writable);timeval wait{0,100000};
        int ready=select(0,nullptr,&writable,nullptr,&wait);if(ready==0)continue;if(ready<0)return false;
        int n=send(socket,p,int(std::min<size_t>(size,65536)),0);if(n<0&&WSAGetLastError()==WSAEWOULDBLOCK)continue;if(n<=0)return false;p+=n;size-=n;}return size==0;
}
static bool sendFrame(SOCKET socket,const std::vector<Pixel>& atlas,bool rebuild){
    // Use standard planar float32. Packed 128-bpp RGBA is decoded by FFmpeg,
    // but this mpv build's pixel descriptor/upload conversion rejects it.
    static std::vector<float> planes(atlas.size()*4);
    if(rebuild)for(size_t i=0,n=atlas.size();i<n;++i){
        planes[i]=atlas[i].g;planes[n+i]=atlas[i].b;
        planes[2*n+i]=atlas[i].r;planes[3*n+i]=atlas[i].a;
    }
    if(rebuild){
        // libplacebo uses half-float intermediate FBOs even with float input.
        // Encode geometry as hi+lo pairs, independent of image color precision.
        size_t n=atlas.size();
        for(size_t i=0;i<4;++i){
            planes[i]=float(Imath::half(atlas[i].g));
            planes[4+i]=(atlas[i].g-planes[i])*4096.f;
            planes[n+i]=float(Imath::half(atlas[i].b));
            planes[n+4+i]=(atlas[i].b-planes[n+i])*4096.f;
            planes[2*n+i]=float(Imath::half(atlas[i].r));
            planes[2*n+4+i]=(atlas[i].r-planes[2*n+i])*4096.f;
            planes[3*n+4+i]=1;
        }
    }
    return sendAll(socket,planes.data(),planes.size()*sizeof(float));
}
#include "image-preview.h"
#include "image-tile-cache.h"
int wmain(int argc,wchar_t** argv){
    try{
        Imf::setGlobalThreadCount(std::max(1u,std::min(12u,std::thread::hardware_concurrency()/2)));
        if(argc==4&&std::wstring(argv[1])==L"--preview")return image_preview::exportPNG(argv[2],argv[3]);
        if(argc>1&&std::wstring(argv[1])==L"--tiles")return image_tiles::run(argc,argv);
        if(argc==8&&std::wstring(argv[1])==L"--reference"){
            auto r=reader(argv[2]);int x=_wtoi(argv[3]),y=_wtoi(argv[4]),w=_wtoi(argv[5]),h=_wtoi(argv[6]);
            require(x>=0&&y>=0&&w>0&&h>0&&x+w<=r->w&&y+h<=r->h,"Reference bounds");
            std::ofstream f(fs::path(argv[7]),std::ios::binary);std::vector<Pixel> rows;
            for(int row=y;row<y+h;row+=16){int n=std::min(16,y+h-row);r->rows(row,n,rows);for(int j=0;j<n;++j)f.write((char*)(rows.data()+size_t(j)*r->w+x),size_t(w)*sizeof(Pixel));}
            require(bool(f),"Reference write failed");return 0;
        }
        require(argc==7,"Usage: viewer-large-image source ready request status cache parent");
        fs::path source=argv[1],ready=argv[2],request=argv[3],status=argv[4],cache=argv[5];
        HANDLE parent=OpenProcess(SYNCHRONIZE,FALSE,_wtoi(argv[6]));require(parent,"Parent unavailable");
        auto r=reader(source);
        // A narrow document never needs a 4096-wide transport or GPU allocation.
        AW=std::max(8,std::min(4096,r->w));PH=std::min(2560,r->h);PY=PH+1;AH=PY+512;
        fs::create_directories(cache);auto id=key(source);
        int step=1;while((r->w+step-1)/step>4096||(r->h+step-1)/step>4096)step*=2;
        for(int s=step;;s*=2){int w=(r->w+s-1)/s,h=(r->h+s-1)/s;levels.push_back({w,h,s,cache/(id+"-"+std::to_string(s)+".rgba")});if(w<=512&&h<=512)break;}
        bool cached=cachedLevels();
        if(cached)for(auto& l:levels)fs::last_write_time(l.path,fs::file_time_type::clock::now());
        pruneCache(cache,id);
        if(cached)lease.acquire(levels);
        pyramidReady=cached;
        std::vector<Pixel> atlas(size_t(AW)*AH,Pixel{0,0,0,0}),rows;
        int previewW=std::min(PW,r->w),previewH=std::max(1,int(double(previewW)*r->h/r->w));
        if(previewH>512){previewW=std::max(1,int(double(previewW)*512/previewH));previewH=512;}
        // Provisional overview. A full area-averaged pyramid refines it.
        for(int y=0;y<previewH;++y){
            int sy=std::min(r->h-1,int((y+.5)*r->h/previewH));
            if(cached){auto l=levels.back();std::ifstream f(l.path,std::ios::binary);rows.resize(l.w);f.seekg(uint64_t(std::min(l.h-1,sy/l.step))*l.w*sizeof(Pixel));f.read((char*)rows.data(),rows.size()*sizeof(Pixel));for(int x=0;x<previewW;++x)atlas[size_t(PY+y)*AW+x]=displayPixel(rows[std::min(l.w-1,int((x+.5)*l.w/previewW))]);}
            else{r->rows(sy,1,rows);for(int x=0;x<previewW;++x)atlas[size_t(PY+y)*AW+x]=displayPixel(rows[std::min(r->w-1,int((x+.5)*r->w/previewW))]);}
        }
        atlas[0]={0,0,0,1};atlas[1]={0,0,0,1};atlas[2]={float(previewW),float(previewH),float(PY),1};atlas[3]={float(r->w)/1048576.f,float(r->h)/1048576.f,3,1};
        WSADATA ws{};require(WSAStartup(MAKEWORD(2,2),&ws)==0,"Socket startup failed");
        SOCKET server=socket(AF_INET,SOCK_STREAM,IPPROTO_TCP);sockaddr_in address{};address.sin_family=AF_INET;address.sin_addr.s_addr=htonl(INADDR_LOOPBACK);
        require(bind(server,(sockaddr*)&address,sizeof(address))==0&&listen(server,1)==0,"Cannot bind image stream");
        int size=sizeof(address);getsockname(server,(sockaddr*)&address,&size);auto token=id+std::to_string(GetCurrentProcessId());
        atomicText(ready,"{\"primaries\":\""+r->primaries+"\",\"protocol\":3,\"encoding\":\"extended-srgb-f32-premul\",\"frame_bytes\":"+std::to_string(uint64_t(AW)*AH*sizeof(Pixel))+",\"width\":"+std::to_string(r->w)+",\"height\":"+std::to_string(r->h)+",\"atlas_width\":"+std::to_string(AW)+",\"atlas_height\":"+std::to_string(AH)+",\"url\":\"http://127.0.0.1:"+std::to_string(ntohs(address.sin_port))+"/"+token+"\",\"hdr\":"+(r->hdr?"true":"false")+"}");
        std::atomic<bool> buildFailed{false};
        std::thread builder([&]{
            auto name=L"Local\\mpv-viewer-pyramid-"+fs::path(id).wstring();
            HANDLE lock=CreateMutexW(nullptr,FALSE,name.c_str());
            bool owns=false;
            try{
                require(lock!=nullptr,"Cannot lock pyramid cache");
                while(!stopping){auto result=WaitForSingleObject(lock,100);if(result==WAIT_OBJECT_0||result==WAIT_ABANDONED){owns=true;break;}}
                if(owns&&!stopping){if(cachedLevels()){lease.acquire(levels);pyramidReady=true;}else {auto b=reader(source);buildPyramid(*b,status);}}
            }catch(const std::exception& e){fprintf(stderr,"pyramid: %s\n",e.what());buildFailed=true;}
            if(owns)ReleaseMutex(lock);if(lock)CloseHandle(lock);
        });
        std::thread watchdog([&]{while(!stopping&&WaitForSingleObject(parent,200)==WAIT_TIMEOUT){}stopping=true;closesocket(server);});
        struct Join {
            std::thread& builder;std::thread& watchdog;SOCKET server;
            ~Join(){stopping=true;if(builder.joinable())builder.join();if(watchdog.joinable())watchdog.join();}
        } join{builder,watchdog,server};
        SOCKET client=accept(server,nullptr,nullptr);
        if(client!=INVALID_SOCKET){
            DWORD timeout=5000;setsockopt(client,SOL_SOCKET,SO_SNDTIMEO,(char*)&timeout,sizeof(timeout));
            setsockopt(client,SOL_SOCKET,SO_RCVTIMEO,(char*)&timeout,sizeof(timeout));
            char http[4096]{};int got=recv(client,http,sizeof(http)-1,0);
            if(got>0&&std::string(http).find("GET /"+token+" ")!=std::string::npos){
                u_long nonblocking=1;ioctlsocket(client,FIONBIO,&nonblocking);
                std::string response="HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n";sendAll(client,response.data(),response.size());
                for(int i=0;i<3;++i)if(!sendFrame(client,atlas,i==0)){stopping=true;break;}
                uint64_t last=0;bool refined=false;
                while(!stopping){
                    auto v=readView(request,r->w,r->h);
                    if(buildFailed){atomicText(status,"{\"phase\":\"error\",\"message\":\"Pyramid construction failed\"}");break;}
                    bool detailed=v.width&&std::max(v.w/v.width,v.h/v.height)<=4;
                    if(v.width&&(pyramidReady||detailed)&&(v.id!=last||(!refined&&pyramidReady))){
                        try{
                            if(pyramidReady&&!refined){
                                auto l=levels.back();std::ifstream f(l.path,std::ios::binary);std::vector<Pixel> pixels(size_t(l.w)*l.h);
                                f.read((char*)pixels.data(),pixels.size()*sizeof(Pixel));require(bool(f),"Cannot read overview mip");
                                for(int y=0;y<previewH;++y)for(int x=0;x<previewW;++x)
                                    atlas[size_t(PY+y)*AW+x]=displayPixel(pixels[size_t(std::min(l.h-1,int((y+.5)*l.h/previewH)))*l.w+std::min(l.w-1,int((x+.5)*l.w/previewW))]);
                            }
                            region(*r,v,atlas,[&]{return stopping||readView(request,r->w,r->h).id!=v.id;});
                            atlas[0]={float(v.x/r->w),float(v.y/r->h),float(v.w/r->w),1};
                            atlas[1]={float(v.h/r->h),float(v.width),float(v.height),1};
                            for(int i=0;i<2;++i)if(!sendFrame(client,atlas,i==0)){stopping=true;break;}
                            PROCESS_MEMORY_COUNTERS memory{};K32GetProcessMemoryInfo(GetCurrentProcess(),&memory,sizeof(memory));
                            last=v.id;refined=pyramidReady;atomicText(status,"{\"phase\":\"viewport\",\"id\":"+std::to_string(v.id)+",\"source_step\":"+std::to_string(std::max(v.w/v.width,v.h/v.height))+",\"x\":"+std::to_string(v.x)+",\"y\":"+std::to_string(v.y)+",\"width\":"+std::to_string(v.width)+",\"height\":"+std::to_string(v.height)+",\"worker_peak_mib\":"+std::to_string(memory.PeakWorkingSetSize/1048576.)+"}");
                        }catch(const std::exception& e){if(std::string(e.what())!="superseded"){fprintf(stderr,"viewport: %s\n",e.what());stopping=true;}}
                    }else Sleep(30);
                }
            }closesocket(client);
        }
        stopping=true;builder.join();watchdog.join();CloseHandle(parent);WSACleanup();return 0;
    }catch(const std::exception& e){fprintf(stderr,"large image: %s\n",e.what());return 1;}
}
