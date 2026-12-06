#pragma once
#ifndef UNICODE
#define UNICODE
#endif
#include <windows.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <wincodec.h>
#include <bcrypt.h>
#include <string>
#include <vector>
#include <algorithm>
#include <cstdio>
#include <cmath>
#include "viewer-paths.h"
namespace cover {
inline constexpr wchar_t validationVersion[]=L"content-routing-v3";
inline std::wstring directory(HMODULE module=nullptr){wchar_t p[32768];GetModuleFileNameW(module,p,32768);PathRemoveFileSpecW(p);return p;}
inline std::wstring cache(){return (viewer_paths::cacheRoot()/L"covers-v2").wstring();}
inline bool exists(const std::wstring &p){return GetFileAttributesW(p.c_str())!=INVALID_FILE_ATTRIBUTES;}
inline ULONGLONG now(){FILETIME t;GetSystemTimeAsFileTime(&t);return (ULONGLONG(t.dwHighDateTime)<<32)|t.dwLowDateTime;}
inline double age(const std::wstring &p){WIN32_FILE_ATTRIBUTE_DATA a;if(!GetFileAttributesExW(p.c_str(),GetFileExInfoStandard,&a))return 1e12;auto t=(ULONGLONG(a.ftLastWriteTime.dwHighDateTime)<<32)|a.ftLastWriteTime.dwLowDateTime;return double(now()-t)/1e7;}
inline std::wstring key(const std::wstring &file,std::string *prefix=nullptr){
    if(viewer_paths::internal(file))return L"";
    wchar_t full[32768];DWORD n=GetFullPathNameW(file.c_str(),32768,full,nullptr);if(!n||n>=32768)return L"";
    WIN32_FILE_ATTRIBUTE_DATA a;if(!GetFileAttributesExW(full,GetFileExInfoStandard,&a)||(a.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY))return L"";
    BYTE head[4096];DWORD headSize=0;
    HANDLE source=CreateFileW(full,GENERIC_READ,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,nullptr,OPEN_EXISTING,FILE_FLAG_SEQUENTIAL_SCAN,nullptr);
    if(source==INVALID_HANDLE_VALUE)return L"";
    bool read=ReadFile(source,head,sizeof(head),&headSize,nullptr)!=0;CloseHandle(source);
    if(!read)return L"";
    if(prefix)prefix->assign(reinterpret_cast<const char*>(head),headSize);
    CharLowerBuffW(full,n);std::wstring text=L"internal-content-v5|";text+=full;text+=L"|"+std::to_wstring(a.nFileSizeHigh)+L"|"+std::to_wstring(a.nFileSizeLow)+L"|"+std::to_wstring(a.ftLastWriteTime.dwHighDateTime)+L"|"+std::to_wstring(a.ftLastWriteTime.dwLowDateTime);
    BCRYPT_ALG_HANDLE algorithm=nullptr;BYTE digest[32];
    if(BCryptOpenAlgorithmProvider(&algorithm,BCRYPT_SHA256_ALGORITHM,nullptr,0)<0)return L"";
    BCRYPT_HASH_HANDLE hash=nullptr;NTSTATUS s=BCryptCreateHash(algorithm,&hash,nullptr,0,nullptr,0,0);
    if(s>=0)s=BCryptHashData(hash,(PUCHAR)text.data(),ULONG(text.size()*2),0);if(s>=0)s=BCryptHashData(hash,head,headSize,0);if(s>=0)s=BCryptFinishHash(hash,digest,32,0);if(hash)BCryptDestroyHash(hash);BCryptCloseAlgorithmProvider(algorithm,0);if(s<0)return L"";
    std::wstring out;const wchar_t *hex=L"0123456789abcdef";for(auto b:digest){out+=hex[b>>4];out+=hex[b&15];}return out;
}
inline std::wstring extensionKind(const std::wstring &file){wchar_t value[16]=L"video";DWORD size=sizeof(value);std::wstring p=L"Software\\Classes\\";p+=PathFindExtensionW(file.c_str());RegGetValueW(HKEY_CURRENT_USER,p.c_str(),L"mpv-viewer-kind",RRF_RT_REG_SZ,nullptr,value,&size);return !wcscmp(value,L"image")?L"image":!wcscmp(value,L"audio")?L"audio":L"video";}
inline std::wstring kind(const std::wstring &file){
    auto id=key(file);if(!id.empty()){
        FILE *f=_wfopen((cache()+L"\\"+id+L".kind").c_str(),L"rb");
        if(f){wchar_t value[16]{};fread(value,sizeof(wchar_t),15,f);fclose(f);
            if(!wcscmp(value,L"audio")||!wcscmp(value,L"video")||!wcscmp(value,L"image"))return value;}
    }
    return extensionKind(file);
}
inline std::wstring quote(const std::wstring &s){std::wstring r=L"\"";unsigned slashes=0;for(auto c:s){if(c==L'\\'){++slashes;continue;}r.append(slashes*(c==L'"'?2:1),L'\\');slashes=0;if(c==L'"')r+=L'\\';r+=c;}r.append(slashes*2,L'\\');return r+L"\"";}
inline DWORD run(const std::wstring &exe,const std::vector<std::wstring> &args,DWORD ms,const std::wstring &output=L""){
    std::wstring line=quote(exe);for(auto &a:args)line+=L" "+quote(a);
    SECURITY_ATTRIBUTES sa{sizeof(sa),nullptr,TRUE};HANDLE input=CreateFileW(L"NUL",GENERIC_READ,FILE_SHARE_READ|FILE_SHARE_WRITE,&sa,OPEN_EXISTING,0,nullptr);
    HANDLE error=CreateFileW(L"NUL",GENERIC_WRITE,FILE_SHARE_READ|FILE_SHARE_WRITE,&sa,OPEN_EXISTING,0,nullptr);
    HANDLE out=output.empty()?error:CreateFileW(output.c_str(),GENERIC_WRITE,FILE_SHARE_READ,&sa,CREATE_ALWAYS,0,nullptr);
    STARTUPINFOW si{sizeof(si)};si.dwFlags=STARTF_USESTDHANDLES;si.hStdInput=input;si.hStdOutput=out;si.hStdError=error;PROCESS_INFORMATION pi{};
    HANDLE job=CreateJobObjectW(nullptr,nullptr);JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};limits.BasicLimitInformation.LimitFlags=JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;if(job)SetInformationJobObject(job,JobObjectExtendedLimitInformation,&limits,sizeof(limits));
    DWORD code=DWORD(-1);
    if(CreateProcessW(exe.c_str(),line.data(),nullptr,nullptr,TRUE,CREATE_NO_WINDOW|CREATE_SUSPENDED|BELOW_NORMAL_PRIORITY_CLASS,nullptr,nullptr,&si,&pi)){
        if(job)AssignProcessToJobObject(job,pi.hProcess);ResumeThread(pi.hThread);
        if(WaitForSingleObject(pi.hProcess,ms)==WAIT_TIMEOUT){if(job)TerminateJobObject(job,1);else TerminateProcess(pi.hProcess,1);WaitForSingleObject(pi.hProcess,1000);}else GetExitCodeProcess(pi.hProcess,&code);
        CloseHandle(pi.hThread);CloseHandle(pi.hProcess);
    }
    if(job)CloseHandle(job);CloseHandle(input);if(out!=error)CloseHandle(out);CloseHandle(error);return code;
}
inline bool write(const std::wstring &p,const void *data,DWORD bytes,bool exclusive=false){HANDLE f=CreateFileW(p.c_str(),GENERIC_WRITE,FILE_SHARE_READ,nullptr,exclusive?CREATE_NEW:CREATE_ALWAYS,0,nullptr);if(f==INVALID_HANDLE_VALUE)return false;DWORD done=0;bool ok=WriteFile(f,data,bytes,&done,nullptr)&&done==bytes;CloseHandle(f);return ok;}
// The Shell image list needs a stable, real filename per source file. Publish
// whole ICOs atomically; fallback icons must never overwrite a finished cover.
inline std::wstring shellIcon(const std::wstring &id){return cache()+L"\\"+id+L".shell.ico";}
inline bool publishIcon(const std::wstring &source,const std::wstring &target,bool replace){
    auto temp=target+L"."+std::to_wstring(GetCurrentProcessId())+L"."+std::to_wstring(GetCurrentThreadId())+L".tmp";
    if(!CopyFileW(source.c_str(),temp.c_str(),FALSE))return false;
    bool ok=MoveFileExW(temp.c_str(),target.c_str(),replace?MOVEFILE_REPLACE_EXISTING:0)!=0;
    if(!ok)DeleteFileW(temp.c_str());return ok;
}
inline std::wstring readJob(const std::wstring &p){HANDLE f=CreateFileW(p.c_str(),GENERIC_READ,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,nullptr,OPEN_EXISTING,0,nullptr);if(f==INVALID_HANDLE_VALUE)return L"";DWORD size=GetFileSize(f,nullptr),got=0;std::wstring text;if(size>0&&size<65536&&size%2==0){text.resize(size/2);if(!ReadFile(f,text.data(),size,&got,nullptr)||got!=size)text.clear();}CloseHandle(f);return text;}
inline bool validated(const std::wstring &stem){return readJob(stem+L".validated")==validationVersion&&exists(stem+L".ico")&&exists(stem+L".png")&&exists(stem+L".kind");}
inline void kick(const std::wstring &base){
    auto marker=cache()+L"\\worker.launch";
    HANDLE active=OpenMutexW(SYNCHRONIZE,FALSE,L"Local\\mpv-viewer-cover-worker-v2");if(active){CloseHandle(active);return;}
    if(exists(marker)&&age(marker)>30)DeleteFileW(marker.c_str());
    if(!write(marker,L"",0,true))return;
    std::wstring exe=base+L"\\cover-worker.exe",line=quote(exe)+L" --queue";
    STARTUPINFOW si{sizeof(si)};PROCESS_INFORMATION pi{};
    if(CreateProcessW(exe.c_str(),line.data(),nullptr,nullptr,FALSE,CREATE_NO_WINDOW|BELOW_NORMAL_PRIORITY_CLASS,nullptr,nullptr,&si,&pi)){CloseHandle(pi.hThread);CloseHandle(pi.hProcess);}else DeleteFileW(marker.c_str());
}
inline void enqueue(const std::wstring &base,const std::wstring &file,const std::wstring &id){
    if(id.empty()||viewer_paths::internal(file)||viewer_paths::ensure(cache()).empty())return;auto stem=cache()+L"\\"+id;
    if(validated(stem)||(exists(stem+L".fail")&&age(stem+L".fail")<300))return;
    auto tmp=stem+L"."+std::to_wstring(GetCurrentProcessId())+L".pending";
    if(write(tmp,file.data(),DWORD(file.size()*2)))MoveFileExW(tmp.c_str(),(stem+L".job").c_str(),MOVEFILE_REPLACE_EXISTING);
    kick(base);
}
struct Pixels {UINT w=0,h=0;std::vector<BYTE> data;};
inline bool load(const std::wstring &path,Pixels &pixels,UINT edge=512){
    IWICImagingFactory *f=nullptr;IWICBitmapDecoder *d=nullptr;IWICBitmapFrameDecode *frame=nullptr;IWICBitmapScaler *scale=nullptr;IWICFormatConverter *convert=nullptr;bool ok=false;
    if(SUCCEEDED(CoCreateInstance(CLSID_WICImagingFactory,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&f)))&&SUCCEEDED(f->CreateDecoderFromFilename(path.c_str(),nullptr,GENERIC_READ,WICDecodeMetadataCacheOnLoad,&d))&&SUCCEEDED(d->GetFrame(0,&frame))){
        UINT w,h;frame->GetSize(&w,&h);if(w&&h){double ratio=std::min(1.0,double(edge)/std::max(w,h));pixels.w=std::max(1U,UINT(w*ratio));pixels.h=std::max(1U,UINT(h*ratio));
            if(SUCCEEDED(f->CreateBitmapScaler(&scale))&&SUCCEEDED(scale->Initialize(frame,pixels.w,pixels.h,WICBitmapInterpolationModeFant))&&SUCCEEDED(f->CreateFormatConverter(&convert))&&SUCCEEDED(convert->Initialize(scale,GUID_WICPixelFormat32bppBGRA,WICBitmapDitherTypeNone,nullptr,0,WICBitmapPaletteTypeCustom))){pixels.data.resize(pixels.w*pixels.h*4);ok=SUCCEEDED(convert->CopyPixels(nullptr,pixels.w*4,UINT(pixels.data.size()),pixels.data.data()));}
        }
    }
    if(convert)convert->Release();if(scale)scale->Release();if(frame)frame->Release();if(d)d->Release();if(f)f->Release();return ok;
}
inline bool save(const std::wstring &path,const Pixels &pixels){
    IWICImagingFactory *f=nullptr;IWICStream *stream=nullptr;IWICBitmapEncoder *enc=nullptr;IWICBitmapFrameEncode *frame=nullptr;bool ok=false;
    if(SUCCEEDED(CoCreateInstance(CLSID_WICImagingFactory,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&f)))&&SUCCEEDED(f->CreateStream(&stream))&&SUCCEEDED(stream->InitializeFromFilename(path.c_str(),GENERIC_WRITE))&&SUCCEEDED(f->CreateEncoder(GUID_ContainerFormatPng,nullptr,&enc))&&SUCCEEDED(enc->Initialize(stream,WICBitmapEncoderNoCache))&&SUCCEEDED(enc->CreateNewFrame(&frame,nullptr))&&SUCCEEDED(frame->Initialize(nullptr))&&SUCCEEDED(frame->SetSize(pixels.w,pixels.h))){
        WICPixelFormatGUID format=GUID_WICPixelFormat32bppBGRA;
        ok=SUCCEEDED(frame->SetPixelFormat(&format))&&IsEqualGUID(format,GUID_WICPixelFormat32bppBGRA)&&SUCCEEDED(frame->WritePixels(pixels.h,pixels.w*4,UINT(pixels.data.size()),const_cast<BYTE*>(pixels.data.data())))&&SUCCEEDED(frame->Commit())&&SUCCEEDED(enc->Commit());
    }
    if(frame)frame->Release();if(enc)enc->Release();if(stream)stream->Release();if(f)f->Release();return ok;
}
inline HBITMAP bitmap(const Pixels &p){BITMAPINFO bi{};bi.bmiHeader.biSize=sizeof(BITMAPINFOHEADER);bi.bmiHeader.biWidth=p.w;bi.bmiHeader.biHeight=-LONG(p.h);bi.bmiHeader.biPlanes=1;bi.bmiHeader.biBitCount=32;void *bits=nullptr;HBITMAP b=CreateDIBSection(nullptr,&bi,DIB_RGB_COLORS,&bits,nullptr,0);if(b){memcpy(bits,p.data.data(),p.data.size());auto dst=(BYTE*)bits;for(size_t i=0;i<p.data.size();i+=4)for(int c=0;c<3;c++)dst[i+c]=BYTE(unsigned(dst[i+c])*dst[i+3]/255);}return b;}
inline bool fromBitmap(HBITMAP bitmap,Pixels &p){BITMAP b{};if(!GetObject(bitmap,sizeof(b),&b)||b.bmWidth<1||b.bmHeight<1||b.bmWidth>4096||b.bmHeight>4096)return false;p.w=b.bmWidth;p.h=b.bmHeight;p.data.resize(p.w*p.h*4);BITMAPINFO bi{};bi.bmiHeader.biSize=sizeof(BITMAPINFOHEADER);bi.bmiHeader.biWidth=p.w;bi.bmiHeader.biHeight=-LONG(p.h);bi.bmiHeader.biPlanes=1;bi.bmiHeader.biBitCount=32;HDC dc=GetDC(nullptr);bool ok=GetDIBits(dc,bitmap,0,p.h,p.data.data(),&bi,DIB_RGB_COLORS)!=0;ReleaseDC(nullptr,dc);return ok;}
inline void rounded(Pixels &p){
    double r=std::min(p.w,p.h)*.16;
    for(UINT y=0;y<p.h;y++)for(UINT x=0;x<p.w;x++){
        double dx=std::max({r-(x+.5),x+.5-(p.w-r),0.}),dy=std::max({r-(y+.5),y+.5-(p.h-r),0.});
        double a=std::max(0.,std::min(1.,r+.5-std::sqrt(dx*dx+dy*dy)));
        auto &alpha=p.data[(y*p.w+x)*4+3];alpha=BYTE(alpha*a+.5);
    }
}
inline void badge(Pixels &p,const std::wstring &base,const std::wstring &category){
    if(category==L"image")return;
    Pixels icon;UINT edge=std::max(8U,UINT(std::min(p.w,p.h)*.25));
    if(!load(base+L"\\..\\icons\\"+category+L"-256.png",icon,edge))return;
    UINT left=p.w-icon.w,top=p.h-icon.h;
    for(UINT y=0;y<icon.h;y++)for(UINT x=0;x<icon.w;x++){
        auto src=&icon.data[(y*icon.w+x)*4],dst=&p.data[((y+top)*p.w+x+left)*4];
        double a=src[3]/255.,b=dst[3]/255.,out=a+b*(1-a);
        for(int c=0;c<3;c++)dst[c]=out?BYTE((src[c]*a+dst[c]*b*(1-a))/out+.5):0;
        dst[3]=BYTE(out*255+.5);
    }
}
// Image pixels (including their own alpha) must not receive decorative clipping.
inline bool icons(const std::wstring &png,const std::wstring &output,bool roundCorners){
    const UINT sizes[]={16,20,24,32,40,48,64,96,128,256};
    std::vector<BYTE> data(6+16*10);auto put16=[&](size_t n,WORD v){memcpy(&data[n],&v,2);};auto put32=[&](size_t n,DWORD v){memcpy(&data[n],&v,4);};put16(2,1);put16(4,10);
    for(size_t n=0;n<10;n++){
        UINT size=sizes[n];Pixels p;if(!load(png,p,size))return false;if(roundCorners)rounded(p);UINT stride=((size+31)/32)*4,bytes=40+size*size*4+stride*size;DWORD offset=DWORD(data.size());
        data[n*16+6]=data[n*16+7]=BYTE(size);put16(n*16+10,1);put16(n*16+12,32);put32(n*16+14,bytes);put32(n*16+18,offset);data.resize(offset+bytes);
        BITMAPINFOHEADER h{};h.biSize=40;h.biWidth=size;h.biHeight=size*2;h.biPlanes=1;h.biBitCount=32;h.biSizeImage=size*size*4;memcpy(data.data()+offset,&h,40);
        UINT left=(size-p.w)/2,top=(size-p.h)/2;
        for(UINT y=0;y<size;y++)for(UINT x=0;x<size;x++){
            BYTE *pixel=data.data()+offset+40+((size-1-y)*size+x)*4;
            if(x>=left&&x<left+p.w&&y>=top&&y<top+p.h)memcpy(pixel,&p.data[((y-top)*p.w+x-left)*4],4);
            if(!pixel[3])data[offset+40+size*size*4+(size-1-y)*stride+x/8]|=BYTE(0x80>>(x%8));
        }
    }
    return write(output,data.data(),DWORD(data.size()));
}
}
