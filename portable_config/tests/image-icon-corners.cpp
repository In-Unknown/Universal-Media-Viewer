#include "../windows/cover-common.h"
int wmain(int argc,wchar_t **argv){
    if(argc!=4)return 2;
    CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED);
    if(!wcscmp(argv[1],L"--shell")){
        SHFILEINFOW info{};
        if(!SHGetFileInfoW(argv[2],0,&info,sizeof(info),SHGFI_ICON|SHGFI_SMALLICON)){CoUninitialize();return 3;}
        cover::Pixels p;p.w=p.h=32;p.data.assign(32*32*4,255);
        HBITMAP bitmap=cover::bitmap(p);HDC dc=CreateCompatibleDC(nullptr);
        auto old=SelectObject(dc,bitmap);
        bool ok=DrawIconEx(dc,8,8,info.hIcon,16,16,0,nullptr,DI_NORMAL)!=0;
        SelectObject(dc,old);DeleteDC(dc);
        ok=ok&&cover::fromBitmap(bitmap,p);
        for(size_t i=3;i<p.data.size();i+=4)p.data[i]=255;
        ok=ok&&cover::save(argv[3],p);
        DeleteObject(bitmap);DestroyIcon(info.hIcon);CoUninitialize();return ok?0:1;
    }
    bool ok=cover::icons(argv[1],argv[2],!wcscmp(argv[3],L"rounded"));
    CoUninitialize();return ok?0:1;
}
