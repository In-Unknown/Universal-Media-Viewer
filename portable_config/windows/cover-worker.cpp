// Decode only in killable helper processes, never inside Explorer's icon call.
#include "cover-common.h"
#include <thumbcache.h>
#include <propsys.h>
#include <cmath>
using namespace cover;
static std::wstring base;
static bool skipNative=false; // Diagnostic mode exercises the recovery path.
static std::wstring executable(const wchar_t *name){wchar_t value[32768];DWORD bytes=sizeof(value);if(RegGetValueW(HKEY_CURRENT_USER,L"Software\\mpv-viewer",name,RRF_RT_REG_SZ,nullptr,value,&bytes)==ERROR_SUCCESS&&exists(value))return value;return L"";}
static bool native(const std::wstring &file,const std::wstring &out){
    Pixels p;if(kind(file)==L"image"&&load(file,p))return save(out,p);
    CLSID id;CLSIDFromString(!_wcsicmp(PathFindExtensionW(file.c_str()),L".svg")?L"{4432C229-DFD0-4B18-8C4D-F58932AF6105}":L"{c5aec3ec-e812-4677-a9a7-4fee1f9aa000}",&id);
    IThumbnailProvider *provider=nullptr;IInitializeWithStream *init=nullptr;IStream *stream=nullptr;HBITMAP bmp=nullptr;WTS_ALPHATYPE alpha=WTSAT_UNKNOWN;bool ok=false;
    if(SUCCEEDED(CoCreateInstance(id,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&provider)))&&SUCCEEDED(provider->QueryInterface(IID_PPV_ARGS(&init)))&&SUCCEEDED(SHCreateStreamOnFileEx(file.c_str(),STGM_READ|STGM_SHARE_DENY_NONE,FILE_ATTRIBUTE_NORMAL,FALSE,nullptr,&stream))&&SUCCEEDED(init->Initialize(stream,STGM_READ))&&SUCCEEDED(provider->GetThumbnail(512,&bmp,&alpha))&&bmp&&fromBitmap(bmp,p)){
        for(size_t i=0;i<p.data.size();i+=4){if(alpha!=WTSAT_ARGB)p.data[i+3]=255;else if(p.data[i+3])for(int c=0;c<3;c++)p.data[i+c]=BYTE(std::min(255U,unsigned(p.data[i+c])*255/p.data[i+3]));}
        ok=save(out,p);
    }
    if(bmp)DeleteObject(bmp);if(stream)stream->Release();if(init)init->Release();if(provider)provider->Release();return ok;
}
static double score(const Pixels &p){double sum=0,sq=0,n=0;for(size_t i=0;i<p.data.size();i+=4*13){double v=(p.data[i]+p.data[i+1]+p.data[i+2])/3.;sum+=v;sq+=v*v;n++;}return n?std::sqrt(std::max(0.,sq/n-(sum/n)*(sum/n))):0.;}
static bool generate(const std::wstring &file){
    auto id=key(file);if(id.empty())return false;auto stem=cache()+L"\\"+id;
    if(exists(stem+L".ico")&&exists(stem+L".png"))return true;
    if(exists(stem+L".fail")&&age(stem+L".fail")<300)return false;
    HANDLE lock=CreateMutexW(nullptr,FALSE,(L"Local\\mpv-cover-"+id).c_str());if(!lock)return false;
    DWORD acquired=WaitForSingleObject(lock,25000);if(acquired!=WAIT_OBJECT_0&&acquired!=WAIT_ABANDONED){CloseHandle(lock);return false;}
    if(exists(stem+L".ico")){ReleaseMutex(lock);CloseHandle(lock);return true;}
    HANDLE slots=CreateSemaphoreW(nullptr,2,2,L"Local\\mpv-cover-decode-slots-v2");
    if(!slots||WaitForSingleObject(slots,10000)!=WAIT_OBJECT_0){if(slots)CloseHandle(slots);ReleaseMutex(lock);CloseHandle(lock);return false;}
    ULONGLONG started=GetTickCount64();auto candidate=stem+L".candidate.png",best=stem+L".best.png";std::wstring method;double bestScore=-1;bool video=kind(file)==L"video";
    auto accept=[&](const wchar_t *label){Pixels p;if(!load(candidate,p))return false;double value=score(p);if(value>bestScore){CopyFileW(candidate.c_str(),best.c_str(),FALSE);bestScore=value;method=label;}DeleteFileW(candidate.c_str());return !video||value>12;};
    bool satisfied=false;
    if(!skipNative&&run(base+L"\\cover-worker.exe",{L"--native",file,candidate},4000)==0)satisfied=accept(L"native");
    double duration=0;auto ffmpeg=executable(L"ffmpeg"),ffprobe=executable(L"ffprobe");
    if(!satisfied&&video&&!ffprobe.empty()){
        auto durationFile=stem+L".duration";
        if(run(ffprobe,{L"-v",L"error",L"-show_entries",L"format=duration",L"-of",L"default=nw=1:nk=1",file},2000,durationFile)==0){FILE *f=_wfopen(durationFile.c_str(),L"rb");if(f){char text[128]{};fread(text,1,127,f);fclose(f);duration=strtod(text,nullptr);if(!std::isfinite(duration)||duration<0)duration=0;}}
        DeleteFileW(durationFile.c_str());
    }
    const double fractions[]={.1,0,.5,.9};
    if(!satisfied&&!ffmpeg.empty())for(double fraction:fractions){
        if(!video&&fraction!=0)continue;
        if(GetTickCount64()-started>16000)break;
        std::vector<std::wstring> args={L"-v",L"error",L"-nostdin",L"-y",L"-threads",L"2",L"-err_detect",L"ignore_err",L"-fflags",L"+discardcorrupt+genpts"};
        double offset=duration>0?duration*fraction:(fraction==0?0:2);
        if(offset>0){args.push_back(L"-ss");args.push_back(std::to_wstring(offset));}
        std::vector<std::wstring> rest={L"-i",file,L"-map",L"0:v:0",L"-an",L"-sn",L"-dn",L"-vf",L"scale=512:512:force_original_aspect_ratio=decrease",L"-frames:v",L"1",L"-threads",L"1",L"-update",L"1",candidate};args.insert(args.end(),rest.begin(),rest.end());
        run(ffmpeg,args,3500);
        if(accept(offset==0?L"ffmpeg-sequential":L"ffmpeg-seek")){satisfied=true;break;}
    }
    if(!satisfied&&bestScore<0){
        auto temp=stem+L".mpv";CreateDirectoryW(temp.c_str(),nullptr);
        auto mpv=base+L"\\..\\..\\mpv.exe";
        run(mpv,{L"--no-config",L"--load-scripts=no",L"--no-audio",L"--cover-art-auto=no",L"--audio-file-auto=no",L"--sub-auto=no",L"--autocreate-playlist=no",L"--hwdec=no",L"--vo=image",L"--vo-image-format=png",L"--vo-image-outdir="+temp,L"--frames=1",L"--image-display-duration=0",L"--",file},4000);
        auto generated=temp+L"\\00000001.png";if(exists(generated)){MoveFileExW(generated.c_str(),candidate.c_str(),MOVEFILE_REPLACE_EXISTING);accept(L"mpv-software");}RemoveDirectoryW(temp.c_str());
    }
    bool ok=false;
    if(bestScore>=0&&id==key(file)){
        auto icon=stem+L".pending.ico";
        if(icons(best,icon)&&MoveFileExW(best.c_str(),(stem+L".png").c_str(),MOVEFILE_REPLACE_EXISTING)&&MoveFileExW(icon.c_str(),(stem+L".ico").c_str(),MOVEFILE_REPLACE_EXISTING)){
            DeleteFileW((stem+L".fail").c_str());ok=true;
            auto info=method+L" elapsed_ms="+std::to_wstring(GetTickCount64()-started);write(stem+L".info",info.data(),DWORD(info.size()*2));
        }else DeleteFileW(icon.c_str());
    }
    if(!ok)write(stem+L".fail",L"",0);
    DeleteFileW(candidate.c_str());DeleteFileW(best.c_str());ReleaseSemaphore(slots,1,nullptr);CloseHandle(slots);ReleaseMutex(lock);CloseHandle(lock);
    if(ok)SHChangeNotify(SHCNE_UPDATEITEM,SHCNF_PATHW|SHCNF_FLUSHNOWAIT,file.c_str(),nullptr);
    return ok;
}
static std::vector<std::wstring> jobs(){std::vector<std::wstring> result;WIN32_FIND_DATAW d;auto root=cache();HANDLE f=FindFirstFileW((root+L"\\*.job").c_str(),&d);if(f!=INVALID_HANDLE_VALUE){do{if(!(d.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY))result.push_back(root+L"\\"+d.cFileName);}while(FindNextFileW(f,&d));FindClose(f);}return result;}
static void prune(){
    struct Item{std::wstring stem;ULONGLONG time,size;};std::vector<Item> items;ULONGLONG total=0;auto root=cache();WIN32_FIND_DATAW d;HANDLE f=FindFirstFileW((root+L"\\*.ico").c_str(),&d);
    if(f==INVALID_HANDLE_VALUE)return;
    do{std::wstring name=d.cFileName;if(name.size()!=68||name.substr(64)!=L".ico")continue;ULONGLONG size=(ULONGLONG(d.nFileSizeHigh)<<32)|d.nFileSizeLow;WIN32_FILE_ATTRIBUTE_DATA png;if(GetFileAttributesExW((root+L"\\"+name.substr(0,64)+L".png").c_str(),GetFileExInfoStandard,&png))size+=(ULONGLONG(png.nFileSizeHigh)<<32)|png.nFileSizeLow;items.push_back({root+L"\\"+name.substr(0,64),(ULONGLONG(d.ftLastWriteTime.dwHighDateTime)<<32)|d.ftLastWriteTime.dwLowDateTime,size});total+=size;}while(FindNextFileW(f,&d));FindClose(f);
    std::sort(items.begin(),items.end(),[](const Item&a,const Item&b){return a.time<b.time;});
    for(auto &item:items){if(total<=512ULL*1024*1024)break;for(auto suffix:{L".ico",L".png",L".info"})DeleteFileW((item.stem+suffix).c_str());total-=item.size;}
}
int wmain(int argc,wchar_t **argv){
    if(argc<2)return 2;base=directory();CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED);int code=1;
    if(!wcscmp(argv[1],L"--native")&&argc==4)code=native(argv[2],argv[3])?0:1;
    else if(!wcscmp(argv[1],L"--ensure")&&argc==3)code=generate(argv[2])?0:1;
    else if(!wcscmp(argv[1],L"--icon")&&argc==3){
        code=generate(argv[2])?0:1;
        if(!code){auto path=cache()+L"\\"+key(argv[2])+L".ico";int length=WideCharToMultiByte(CP_UTF8,0,path.c_str(),-1,nullptr,0,nullptr,nullptr);std::vector<char> utf8(length);WideCharToMultiByte(CP_UTF8,0,path.c_str(),-1,utf8.data(),length,nullptr,nullptr);fwrite(utf8.data(),1,length-1,stdout);}
    }
    else if(!wcscmp(argv[1],L"--fallback")&&argc==3){skipNative=true;code=generate(argv[2])?0:1;}
    else if(!wcscmp(argv[1],L"--queue")){
        HANDLE mutex=CreateMutexW(nullptr,FALSE,L"Local\\mpv-viewer-cover-worker-v2");DWORD acquired=WaitForSingleObject(mutex,0);
        if(acquired==WAIT_OBJECT_0||acquired==WAIT_ABANDONED){
            prune();ULONGLONG start=GetTickCount64();
            while(GetTickCount64()-start<120000){auto list=jobs();if(list.empty()){Sleep(500);list=jobs();if(list.empty())break;}for(auto &job:list){auto path=readJob(job);if(!path.empty())generate(path);DeleteFileW(job.c_str());if(GetTickCount64()-start>=120000)break;}}
            DeleteFileW((cache()+L"\\worker.launch").c_str());ReleaseMutex(mutex);CloseHandle(mutex);mutex=nullptr;if(!jobs().empty())kick(base);code=0;
        }
        if(mutex)CloseHandle(mutex);
    }
    if(wcscmp(argv[1],L"--native")&&age(cache()+L"\\trim.marker")>60){prune();write(cache()+L"\\trim.marker",L"",0);}
    CoUninitialize();return code;
}
