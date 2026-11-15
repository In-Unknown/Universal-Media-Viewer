#define UNICODE
#define _UNICODE
#include <windows.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <thumbcache.h>
#include <stdio.h>
#include <string>
#include <vector>
static bool save(HBITMAP bmp,const std::wstring &path){
    BITMAP b{};if(!GetObject(bmp,sizeof(b),&b))return false;
    BITMAPINFO info{};auto &h=info.bmiHeader;h.biSize=sizeof(h);h.biWidth=b.bmWidth;h.biHeight=-b.bmHeight;h.biPlanes=1;h.biBitCount=32;h.biCompression=BI_RGB;
    std::vector<BYTE> pixels(b.bmWidth*b.bmHeight*4);
    HDC dc=GetDC(nullptr);int rows=GetDIBits(dc,bmp,0,b.bmHeight,pixels.data(),&info,DIB_RGB_COLORS);ReleaseDC(nullptr,dc);
    if(!rows)return false;
    BITMAPFILEHEADER fh{};fh.bfType=0x4d42;fh.bfOffBits=sizeof(fh)+sizeof(h);fh.bfSize=fh.bfOffBits+pixels.size();
    FILE *f=_wfopen(path.c_str(),L"wb");if(!f)return false;
    fwrite(&fh,sizeof(fh),1,f);fwrite(&h,sizeof(h),1,f);fwrite(pixels.data(),pixels.size(),1,f);fclose(f);return true;
}
int wmain(int argc,wchar_t **argv){
    if(argc<3)return 2;bool iconOnly=argc>3&&!wcscmp(argv[3],L"icon-only");CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED);
    if(argc>3&&!wcscmp(argv[3],L"thumbnail-only")){
        IShellItemImageFactory *item=nullptr;HBITMAP b=nullptr;HRESULT result=SHCreateItemFromParsingName(argv[1],nullptr,IID_PPV_ARGS(&item));
        if(SUCCEEDED(result)){result=item->GetImage({256,256},SIIGBF_THUMBNAILONLY,&b);item->Release();}
        if(b){save(b,std::wstring(argv[2])+L"-thumbnail.bmp");DeleteObject(b);}printf("thumbnail-only=0x%08lx\n",(unsigned long)result);CoUninitialize();return FAILED(result)?1:0;
    }
    IStream *testStream=nullptr;
    if(SUCCEEDED(SHCreateStreamOnFileEx(argv[1],STGM_READ|STGM_SHARE_DENY_NONE,FILE_ATTRIBUTE_NORMAL,FALSE,nullptr,&testStream))){STATSTG stat{};testStream->Stat(&stat,STATFLAG_DEFAULT);wprintf(L"stream-name=%ls\n",stat.pwcsName?stat.pwcsName:L"<none>");CoTaskMemFree(stat.pwcsName);testStream->Release();}
    wchar_t command[32768];DWORD chars=32768;
    HRESULT assoc=AssocQueryStringW(ASSOCF_NONE,ASSOCSTR_COMMAND,PathFindExtensionW(argv[1]),L"open",command,&chars);
    wprintf(L"command=%ls\n",SUCCEEDED(assoc)?command:L"<none>");
    CLSID clsid;CLSIDFromString(L"{c5aec3ec-e812-4677-a9a7-4fee1f9aa000}",&clsid);
    IThumbnailProvider *provider=nullptr;
    HRESULT creation=CoCreateInstance(clsid,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&provider));
    wprintf(L"icaros=0x%08lx elevated=%d\n",(unsigned long)creation,IsUserAnAdmin());
    if(provider)provider->Release();
    CLSIDFromString(L"{4B04583F-BEF7-456C-B0DE-CB1826A60E33}",&clsid);
    IPersistFile *persist=nullptr;
    HRESULT iconhr=CoCreateInstance(clsid,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&persist));
    if(persist){
        persist->Load(argv[1],STGM_READ);IExtractIconW *extract=nullptr;
        if(SUCCEEDED(persist->QueryInterface(IID_IExtractIconW,reinterpret_cast<void**>(&extract)))){
            wchar_t loc[32768];int index;UINT flags;
            LARGE_INTEGER frequency,start,finish;QueryPerformanceFrequency(&frequency);QueryPerformanceCounter(&start);
            iconhr=extract->GetIconLocation(0,loc,32768,&index,&flags);
            QueryPerformanceCounter(&finish);printf("icon-location-ms=%.3f\n",1000.*(finish.QuadPart-start.QuadPart)/frequency.QuadPart);
            if(SUCCEEDED(iconhr))wprintf(L"icon-location=%ls\n",loc);
            extract->Release();
        }persist->Release();
    }
    wprintf(L"icon-handler=0x%08lx\n",(unsigned long)iconhr);
    IShellItemImageFactory *factory=nullptr;HBITMAP bmp=nullptr;
    HRESULT hr=iconOnly?E_NOTIMPL:SHCreateItemFromParsingName(argv[1],nullptr,IID_PPV_ARGS(&factory));
    if(SUCCEEDED(hr)){hr=factory->GetImage({256,256},SIIGBF_THUMBNAILONLY,&bmp);factory->Release();}
    wprintf(L"thumbnail=0x%08lx\n",(unsigned long)hr);
    if(bmp){save(bmp,std::wstring(argv[2])+L"-thumbnail.bmp");DeleteObject(bmp);}
    SHFILEINFOW info{};
    if(SHGetFileInfoW(argv[1],0,&info,sizeof(info),SHGFI_ICON|SHGFI_SMALLICON)){
        BITMAPINFO bi{};bi.bmiHeader.biSize=sizeof(BITMAPINFOHEADER);bi.bmiHeader.biWidth=32;bi.bmiHeader.biHeight=-32;bi.bmiHeader.biPlanes=1;bi.bmiHeader.biBitCount=32;
        void *bits;HDC dc=CreateCompatibleDC(nullptr);HBITMAP icon=CreateDIBSection(dc,&bi,DIB_RGB_COLORS,&bits,nullptr,0);auto old=SelectObject(dc,icon);
        RECT rect{0,0,32,32};FillRect(dc,&rect,(HBRUSH)GetStockObject(WHITE_BRUSH));DrawIconEx(dc,8,8,info.hIcon,16,16,0,nullptr,DI_NORMAL);SelectObject(dc,old);
        save(icon,std::wstring(argv[2])+L"-icon.bmp");DeleteObject(icon);DeleteDC(dc);DestroyIcon(info.hIcon);
    }
    CoUninitialize();return !iconOnly&&FAILED(hr)?1:0;
}
