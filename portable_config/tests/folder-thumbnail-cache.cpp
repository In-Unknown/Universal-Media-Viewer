// Targeted Windows thumbnail-cache diagnostic. No source files or settings
// are changed. "refresh" forces extraction; "cached" never starts a decoder.
#include "../windows/cover-common.h"
#include <initguid.h>
#include <thumbcache.h>
#include <cstdio>
int wmain(int argc,wchar_t** argv){
    if(argc!=4)return 2; // folder, output PNG, cached|refresh|normal
    auto mode=std::wstring(argv[3]);
    if(mode!=L"cached"&&mode!=L"refresh"&&mode!=L"normal")return 2;
    DWORD attr=GetFileAttributesW(argv[1]);
    if(attr==INVALID_FILE_ATTRIBUTES||!(attr&FILE_ATTRIBUTE_DIRECTORY))return 3;
    HRESULT hr=CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED);if(FAILED(hr))return 4;
    IShellItem* item=nullptr;IThumbnailCache* cache=nullptr;ISharedBitmap* shared=nullptr;
    hr=SHCreateItemFromParsingName(argv[1],nullptr,IID_PPV_ARGS(&item));
    if(SUCCEEDED(hr))hr=CoCreateInstance(CLSID_LocalThumbnailCache,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&cache));
    WTS_CACHEFLAGS state=WTS_DEFAULT;WTS_THUMBNAILID id{};
    if(SUCCEEDED(hr))hr=cache->GetThumbnail(item,256,
        mode==L"cached"?WTS_INCACHEONLY:mode==L"refresh"?WTS_FORCEEXTRACTION:WTS_EXTRACT,
        &shared,&state,&id);
    if(SUCCEEDED(hr)&&shared){
        HBITMAP bitmap=nullptr;hr=shared->GetSharedBitmap(&bitmap);cover::Pixels pixels;
        if(SUCCEEDED(hr)&&(!cover::fromBitmap(bitmap,pixels)||!cover::save(argv[2],pixels)))hr=E_FAIL;
    }
    printf("thumbnail=0x%08lx cache_flags=%u\n",(unsigned long)hr,unsigned(state));
    if(mode==L"refresh"&&SUCCEEDED(hr))SHChangeNotify(SHCNE_UPDATEITEM,SHCNF_PATHW|SHCNF_FLUSHNOWAIT,argv[1],nullptr);
    if(shared)shared->Release();if(cache)cache->Release();if(item)item->Release();CoUninitialize();
    return FAILED(hr)?1:0;
}
