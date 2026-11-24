// Decode only in killable helper processes, never inside Explorer's icon call.
#include "cover-common.h"
#include "media-source-client.h"
#include <thumbcache.h>
#include <propsys.h>
#include <cmath>
#include <map>
#include "folder-preview.h"
using namespace cover;
static std::wstring base;
static bool skipNative=false; // Diagnostic mode exercises the recovery path.
static const std::wstring validationVersion=L"content-routing-v2";
static bool validated(const std::wstring& stem){
    return readJob(stem+L".validated")==validationVersion&&exists(stem+L".ico")&&exists(stem+L".png")&&exists(stem+L".kind");
}
static std::wstring executable(const wchar_t *name){auto path=base+L"\\ffmpeg\\bin\\"+name+L".exe";return exists(path)?path:L"";}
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
// Probe actual streams once in the worker, never in Explorer's icon callback.
static bool classify(const std::wstring &file,const std::wstring &stem,const std::wstring &input){
    auto tool=executable(L"ffprobe");if(tool.empty())return false;
    auto output=stem+L".streams";
    DWORD code=run(tool,{L"-v",L"error",L"-show_entries",L"stream=codec_type,codec_name,width,height:stream_disposition=attached_pic:format=format_name",L"-of",L"compact=p=0",input},2500,output);
    bool audio=false,video=false,image=false;FILE *f=_wfopen(output.c_str(),L"rb");
    if(f){char line[2048];while(fgets(line,sizeof(line),f)){
        if(strstr(line,"codec_type=audio"))audio=true;
        if(strstr(line,"codec_type=video")&&!strstr(line,"codec_name=unknown")&&!strstr(line,"attached_pic=1"))video=true;
        if(strstr(line,"format_name=")){
            std::string format=strstr(line,"format_name=")+12;
            format.erase(format.find_last_not_of("\r\n")+1);
            image=format=="image2"||format=="image2pipe"||format=="gif"||format=="apng"||
                format=="ico"||format=="jpegxl_anim"||
                (format.size()>5&&format.substr(format.size()-5)=="_pipe");
        }
    }fclose(f);}DeleteFileW(output.c_str());
    if(code!=0||(!audio&&!video))return false;
    std::wstring value=video?(image?L"image":L"video"):L"audio";
    auto pending=stem+L".kind.pending";
    return write(pending,value.data(),DWORD(value.size()*2))&&MoveFileExW(pending.c_str(),(stem+L".kind").c_str(),MOVEFILE_REPLACE_EXISTING);
}
static void refresh(const std::wstring &file){
    auto id=key(file),target=shellIcon(id),source=cache()+L"\\"+id+L".ico";
    if(!exists(source))source=base+L"\\..\\icons\\"+kind(file)+L".ico";
    // UPDATEITEM alone leaves Explorer's small-image-list entry unchanged.
    // Resolve the old entry before replacing its pixels, then invalidate that
    // exact filename/index through the documented Shell image update API.
    SHFILEINFOW info{};
    bool indexed=SHGetFileInfoW(file.c_str(),0,&info,sizeof(info),SHGFI_SYSICONINDEX)!=0;
    if(publishIcon(source,target,true)&&indexed)SHUpdateImageW(target.c_str(),0,GIL_PERINSTANCE,info.iIcon);
    SHChangeNotify(SHCNE_UPDATEITEM,SHCNF_PATHW|SHCNF_FLUSHNOWAIT,file.c_str(),nullptr);
    // Folder thumbnails have their own cache, including nested ancestors.
    wchar_t parent[32768];wcsncpy_s(parent,file.c_str(),_TRUNCATE);
    for(int i=0;i<8&&PathRemoveFileSpecW(parent)&&!PathIsRootW(parent);i++){
        SHChangeNotify(SHCNE_UPDATEITEM,SHCNF_PATHW|SHCNF_FLUSHNOWAIT,parent,nullptr);
    }
}
static bool generate(const std::wstring &file){
    auto id=key(file);if(id.empty()||viewer_paths::ensure(cache()).empty())return false;auto stem=cache()+L"\\"+id;
    if(validated(stem))return true;
    if(exists(stem+L".fail")&&age(stem+L".fail")<300)return false;
    HANDLE lock=CreateMutexW(nullptr,FALSE,(L"Local\\mpv-cover-"+id).c_str());if(!lock)return false;
    DWORD acquired=WaitForSingleObject(lock,25000);if(acquired!=WAIT_OBJECT_0&&acquired!=WAIT_ABANDONED){CloseHandle(lock);return false;}
    if(validated(stem)){ReleaseMutex(lock);CloseHandle(lock);return true;}
    HANDLE slots=CreateSemaphoreW(nullptr,2,2,L"Local\\mpv-cover-decode-slots-v2");
    if(!slots||WaitForSingleObject(slots,10000)!=WAIT_OBJECT_0){if(slots)CloseHandle(slots);ReleaseMutex(lock);CloseHandle(lock);return false;}
    media_source::Input media(base,file);
    if(media.path().empty()){ReleaseSemaphore(slots,1,nullptr);CloseHandle(slots);ReleaseMutex(lock);CloseHandle(lock);return false;}
    const auto& input=media.path();
    bool classified=classify(file,stem,input);
    // A generic Shell provider may return a document preview. Do not accept
    // that as media when no actual stream has been identified.
    if(!classified){
        DeleteFileW((stem+L".ico").c_str());DeleteFileW((stem+L".png").c_str());
        DeleteFileW((stem+L".shell.ico").c_str());DeleteFileW((stem+L".kind").c_str());
        write(stem+L".fail",L"",0);
        ReleaseSemaphore(slots,1,nullptr);CloseHandle(slots);ReleaseMutex(lock);CloseHandle(lock);
        return false;
    }
    ULONGLONG started=GetTickCount64();auto candidate=stem+L".candidate.png",best=stem+L".best.png";std::wstring method;double bestScore=-1;bool video=kind(file)==L"video";
    auto accept=[&](const wchar_t *label){Pixels p;if(!load(candidate,p))return false;double value=score(p);if(value>bestScore){CopyFileW(candidate.c_str(),best.c_str(),FALSE);bestScore=value;method=label;}DeleteFileW(candidate.c_str());return !video||value>12;};
    bool satisfied=false;
    // Content-probed images only. The native reader validates EXR/TIFF headers;
    // it shares a bounded overview with the player, avoiding full-frame EXR
    // allocation inside a generic FFmpeg/WIC thumbnail decode.
    auto detected=media_content::probe(base,file);
    if((detected.format=="exr"||detected.format=="tif")&&run(base+L"\\viewer-image-worker-v4.exe",{L"--preview",file,candidate},12000)==0)satisfied=accept(L"image-preview");
    if(!satisfied&&!skipNative&&!media_source::adapted(base,file)&&run(base+L"\\cover-worker.exe",{L"--native",file,candidate},4000)==0)satisfied=accept(L"native");
    double duration=0;auto ffmpeg=executable(L"ffmpeg"),ffprobe=executable(L"ffprobe");
    if(!satisfied&&video&&!ffprobe.empty()){
        auto durationFile=stem+L".duration";
        if(run(ffprobe,{L"-v",L"error",L"-show_entries",L"format=duration",L"-of",L"default=nw=1:nk=1",input},2000,durationFile)==0){FILE *f=_wfopen(durationFile.c_str(),L"rb");if(f){char text[128]{};fread(text,1,127,f);fclose(f);duration=strtod(text,nullptr);if(!std::isfinite(duration)||duration<0)duration=0;}}
        DeleteFileW(durationFile.c_str());
    }
    const double fractions[]={.1,0,.5,.9};
    if(!satisfied&&!ffmpeg.empty())for(double fraction:fractions){
        if(!video&&fraction!=0)continue;
        if(GetTickCount64()-started>16000)break;
        std::vector<std::wstring> args={L"-v",L"error",L"-nostdin",L"-y",L"-threads",L"2",L"-err_detect",L"ignore_err",L"-fflags",L"+discardcorrupt+genpts"};
        double offset=duration>0?duration*fraction:(fraction==0?0:2);
        if(offset>0){args.push_back(L"-ss");args.push_back(std::to_wstring(offset));}
        std::vector<std::wstring> rest={L"-i",input,L"-map",L"0:v:0",L"-an",L"-sn",L"-dn",L"-vf",L"scale=512:512:force_original_aspect_ratio=decrease",L"-frames:v",L"1",L"-threads",L"1",L"-update",L"1",candidate};args.insert(args.end(),rest.begin(),rest.end());
        run(ffmpeg,args,3500);
        if(accept(offset==0?L"ffmpeg-sequential":L"ffmpeg-seek")){satisfied=true;break;}
    }
    if(!satisfied&&bestScore<0){
        auto temp=stem+L".mpv";CreateDirectoryW(temp.c_str(),nullptr);
        auto mpv=base+L"\\..\\..\\mpv.exe";
        run(mpv,{L"--no-config",L"--load-scripts=no",L"--no-audio",L"--cover-art-auto=no",L"--audio-file-auto=no",L"--sub-auto=no",L"--autocreate-playlist=no",L"--hwdec=no",L"--vo=image",L"--vo-image-format=png",L"--vo-image-outdir="+temp,L"--frames=1",L"--image-display-duration=0",L"--",input},4000);
        auto generated=temp+L"\\00000001.png";if(exists(generated)){MoveFileExW(generated.c_str(),candidate.c_str(),MOVEFILE_REPLACE_EXISTING);accept(L"mpv-software");}RemoveDirectoryW(temp.c_str());
    }
    bool ok=false;
    if(bestScore>=0&&id==key(file)){
        auto icon=stem+L".pending.ico";
        if(icons(best,icon,kind(file)!=L"image")&&MoveFileExW(best.c_str(),(stem+L".png").c_str(),MOVEFILE_REPLACE_EXISTING)&&MoveFileExW(icon.c_str(),(stem+L".ico").c_str(),MOVEFILE_REPLACE_EXISTING)){
            DeleteFileW((stem+L".fail").c_str());ok=write(stem+L".validated",validationVersion.data(),DWORD(validationVersion.size()*sizeof(wchar_t)));
            auto info=method+L" elapsed_ms="+std::to_wstring(GetTickCount64()-started);write(stem+L".info",info.data(),DWORD(info.size()*2));
        }else DeleteFileW(icon.c_str());
    }
    if(!ok)write(stem+L".fail",L"",0);
    DeleteFileW(candidate.c_str());DeleteFileW(best.c_str());ReleaseSemaphore(slots,1,nullptr);CloseHandle(slots);ReleaseMutex(lock);CloseHandle(lock);
    if(ok||classified)refresh(file);
    return ok;
}
static std::vector<std::wstring> jobs(){std::vector<std::wstring> result;WIN32_FIND_DATAW d;auto root=cache();HANDLE f=FindFirstFileW((root+L"\\*.job").c_str(),&d);if(f!=INVALID_HANDLE_VALUE){do{if(!(d.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY))result.push_back(root+L"\\"+d.cFileName);}while(FindNextFileW(f,&d));FindClose(f);}return result;}
static void prune(){
    struct Item{std::wstring stem;ULONGLONG time=0,size=0;};std::vector<Item> items;std::map<std::wstring,Item> grouped;ULONGLONG total=0;auto root=cache();WIN32_FIND_DATAW d;HANDLE f=FindFirstFileW((root+L"\\*.ico").c_str(),&d);
    if(f==INVALID_HANDLE_VALUE)return;
    do{
        std::wstring name=d.cFileName;if(name.size()<68||(name.substr(64)!=L".ico"&&name.substr(64)!=L".shell.ico"))continue;
        auto &item=grouped[name.substr(0,64)];item.stem=root+L"\\"+name.substr(0,64);
        item.time=std::max(item.time,(ULONGLONG(d.ftLastWriteTime.dwHighDateTime)<<32)|d.ftLastWriteTime.dwLowDateTime);
        item.size+=(ULONGLONG(d.nFileSizeHigh)<<32)|d.nFileSizeLow;
    }while(FindNextFileW(f,&d));FindClose(f);
    for(auto &entry:grouped){auto &item=entry.second;WIN32_FILE_ATTRIBUTE_DATA png;if(GetFileAttributesExW((item.stem+L".png").c_str(),GetFileExInfoStandard,&png))item.size+=(ULONGLONG(png.nFileSizeHigh)<<32)|png.nFileSizeLow;total+=item.size;items.push_back(item);}
    std::sort(items.begin(),items.end(),[](const Item&a,const Item&b){return a.time<b.time;});
    for(auto &item:items){
        if(total<=512ULL*1024*1024)break;
        // A parallel worker may have regenerated an entry since this snapshot.
        // Never delete its content identity while it publishes or returns it.
        auto id=std::filesystem::path(item.stem).filename().wstring();
        HANDLE lock=CreateMutexW(nullptr,FALSE,(L"Local\\mpv-cover-"+id).c_str());if(!lock)continue;
        DWORD acquired=WaitForSingleObject(lock,0);
        if(acquired!=WAIT_OBJECT_0&&acquired!=WAIT_ABANDONED){CloseHandle(lock);continue;}
        if(age(item.stem+L".ico")>=60){
            DeleteFileW((item.stem+L".validated").c_str());
            for(auto suffix:{L".ico",L".shell.ico",L".png",L".info",L".kind",L".fail"})DeleteFileW((item.stem+suffix).c_str());
            total-=item.size;
        }
        ReleaseMutex(lock);CloseHandle(lock);
    }
}
// Upgrade only validated image ICOs from their unmodified PNG previews. This
// does not reopen large originals or invalidate unrelated Windows thumbnails.
static int repairImageIcons(){
    unsigned repaired=0,failed=0;WIN32_FIND_DATAW d;auto root=cache();
    HANDLE find=FindFirstFileW((root+L"\\*.kind").c_str(),&d);
    if(find==INVALID_HANDLE_VALUE){auto error=GetLastError();return error==ERROR_FILE_NOT_FOUND||error==ERROR_PATH_NOT_FOUND?0:1;}
    do{
        std::wstring name=d.cFileName;
        if(name.size()!=69||name.substr(64)!=L".kind"||name.substr(0,64).find_first_not_of(L"0123456789abcdef")!=std::wstring::npos)continue;
        auto id=name.substr(0,64),stem=root+L"\\"+id;
        if(readJob(stem+L".kind")!=L"image"||!exists(stem+L".validated")||!exists(stem+L".png"))continue;
        HANDLE lock=CreateMutexW(nullptr,FALSE,(L"Local\\mpv-cover-"+id).c_str());
        if(!lock){++failed;continue;}
        DWORD acquired=WaitForSingleObject(lock,25000);
        if(acquired!=WAIT_OBJECT_0&&acquired!=WAIT_ABANDONED){CloseHandle(lock);++failed;continue;}
        auto pending=stem+L".rectangular.pending.ico";
        bool ok=icons(stem+L".png",pending,false)&&MoveFileExW(pending.c_str(),(stem+L".ico").c_str(),MOVEFILE_REPLACE_EXISTING);
        if(ok)ok=publishIcon(stem+L".ico",shellIcon(id),true);
        DeleteFileW(pending.c_str());ReleaseMutex(lock);CloseHandle(lock);
        if(ok)++repaired;else ++failed;
    }while(FindNextFileW(find,&d));FindClose(find);
    // Existing Explorer image lists may still hold the old ICO pixels.
    if(repaired)SHChangeNotify(SHCNE_ASSOCCHANGED,SHCNF_IDLIST,nullptr,nullptr);
    printf("Image icons rebuilt: %u; failed: %u\n",repaired,failed);
    return failed?1:0;
}
// Retire obsolete success/failure markers, not source files or Windows caches.
// Each visited file is then reprobed through the filename-neutral byte source.
static int repairContentCache(){
    unsigned invalidated=0;WIN32_FIND_DATAW d;auto root=cache();
    HANDLE find=FindFirstFileW((root+L"\\*").c_str(),&d);if(find==INVALID_HANDLE_VALUE)return 0;
    do{
        std::wstring name=d.cFileName;
        if(name.size()<65||name.substr(0,64).find_first_not_of(L"0123456789abcdef")!=std::wstring::npos)continue;
        auto suffix=name.substr(64);if(suffix!=L".validated"&&suffix!=L".fail")continue;
        auto id=name.substr(0,64),stem=root+L"\\"+id;
        HANDLE lock=CreateMutexW(nullptr,FALSE,(L"Local\\mpv-cover-"+id).c_str());if(!lock)continue;
        DWORD acquired=WaitForSingleObject(lock,0);
        if(acquired!=WAIT_OBJECT_0&&acquired!=WAIT_ABANDONED){CloseHandle(lock);continue;}
        if(suffix==L".fail"||!validated(stem))if(DeleteFileW((stem+suffix).c_str()))++invalidated;
        ReleaseMutex(lock);CloseHandle(lock);
    }while(FindNextFileW(find,&d));FindClose(find);
    if(invalidated)SHChangeNotify(SHCNE_ASSOCCHANGED,SHCNF_IDLIST,nullptr,nullptr);
    printf("Obsolete content validation/failure markers retired: %u\n",invalidated);return 0;
}
int wmain(int argc,wchar_t **argv){
    if(argc<2)return 2;
    if(argc>=3&&wcscmp(argv[1],L"--queue")&&viewer_paths::internal(argv[2]))return ERROR_NOT_SUPPORTED;
    base=directory();CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED);int code=1;
    if(argc==2&&!wcscmp(argv[1],L"--repair-content-cache")){
        code=repairContentCache();CoUninitialize();return code;
    }
    if(argc==2&&!wcscmp(argv[1],L"--repair-image-icons")){
        code=repairImageIcons();CoUninitialize();return code;
    }
    if(argc==3&&!wcscmp(argv[1],L"--refresh-thumbnail")){
        auto result=folder_preview::extract(argv[2]);CoUninitialize();return result==S_FALSE?2:FAILED(result)?1:0;
    }
    if(argc==3&&!wcscmp(argv[1],L"--refresh-video-folders")){
        code=folder_preview::onVideoOpen(base,argv[2]);CoUninitialize();return code;
    }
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
