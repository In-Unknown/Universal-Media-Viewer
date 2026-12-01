#include <windows.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <thumbcache.h>
#include <cassert>
#include <cstdio>

static const CLSID iconId={0x4b7d7498,0x6034,0x44ac,{0xa2,0x5b,0x26,0x11,0xe9,0x53,0xbc,0x74}};
static const CLSID thumbId={0xadc48bb8,0x4ac5,0x40a2,{0xb8,0x4d,0x13,0x2d,0xc3,0xe4,0xb4,0x57}};
using FactoryFn=HRESULT (STDAPICALLTYPE *)(REFCLSID,REFIID,void **);

int wmain(int argc,wchar_t **argv){
    assert(argc==4);
    assert(SUCCEEDED(CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED)));
    HMODULE dll=LoadLibraryW(L"media-shell-v12.dll");assert(dll);
    auto factoryFn=(FactoryFn)GetProcAddress(dll,"DllGetClassObject");assert(factoryFn);
    for(int i=1;i<4;i++){
        IClassFactory *factory=nullptr;
        assert(SUCCEEDED(factoryFn(iconId,IID_IClassFactory,(void **)&factory)));
        IPersistFile *persist=nullptr;assert(SUCCEEDED(factory->CreateInstance(nullptr,IID_IPersistFile,(void **)&persist)));
        assert(SUCCEEDED(persist->Load(argv[i],STGM_READ)));
        IExtractIconW *icon=nullptr;assert(SUCCEEDED(persist->QueryInterface(IID_IExtractIconW,(void **)&icon)));
        wchar_t location[32768]{};int index=0;UINT flags=0;
        HRESULT result=icon->GetIconLocation(0,location,32768,&index,&flags);
        assert(result==(i==1?S_FALSE:S_OK));
        icon->Release();persist->Release();factory->Release();

        factory=nullptr;assert(SUCCEEDED(factoryFn(thumbId,IID_IClassFactory,(void **)&factory)));
        IThumbnailProvider *thumb=nullptr;assert(SUCCEEDED(factory->CreateInstance(nullptr,__uuidof(IThumbnailProvider),(void **)&thumb)));
        IInitializeWithFile *init=nullptr;assert(SUCCEEDED(thumb->QueryInterface(IID_IInitializeWithFile,(void **)&init)));
        assert(SUCCEEDED(init->Initialize(argv[i],STGM_READ)));
        HBITMAP bitmap=nullptr;WTS_ALPHATYPE alpha=WTSAT_UNKNOWN;
        result=thumb->GetThumbnail(256,&bitmap,&alpha);
        assert((result==S_OK)==(i!=1));
        if(bitmap)DeleteObject(bitmap);
        init->Release();thumb->Release();factory->Release();
    }
    FreeLibrary(dll);
    SHFILEINFOW info{};
    if(SHGetFileInfoW(argv[1],0,&info,sizeof(info),SHGFI_ICONLOCATION)){
        const wchar_t *name=PathFindFileNameW(info.szDisplayName);
        bool owned=!_wcsicmp(name,L"umv.exe")||wcsstr(info.szDisplayName,L"portable_config")||
                   wcsstr(info.szDisplayName,L"covers-v2");
        assert(!owned);
    }
    CoUninitialize();
    puts("PASS content-validated COM icons and thumbnails");
    return 0;
}
