// Windows can return an old composed folder cover without invoking the media
// provider. Run explicit cache extraction outside Explorer and the player UI.
// Included by cover-worker after cover-common.h and thumbcache.h.
namespace folder_preview {
static bool customIcon(const std::wstring& folder){
    auto ini=(std::filesystem::path(folder)/L"desktop.ini").wstring();wchar_t value[1024]{};
    for(auto name:{L"IconResource",L"IconFile",L"Logo"})
        if(GetPrivateProfileStringW(L".ShellClassInfo",name,L"",value,1024,ini.c_str()))return true;
    return false;
}
static HRESULT extract(const std::wstring& path){
    DWORD attr=GetFileAttributesW(path.c_str());if(attr==INVALID_FILE_ATTRIBUTES)return HRESULT_FROM_WIN32(GetLastError());
    if((attr&FILE_ATTRIBUTE_DIRECTORY)&&customIcon(path))return S_FALSE;
    // Explicit CLSID avoids depending on the toolchain's uuid import library.
    const CLSID clsid={0x50ef4544,0xac9f,0x4a8e,{0xb2,0x1b,0x8a,0x26,0x18,0x0d,0xb1,0x3f}};
    IShellItem* item=nullptr;IThumbnailCache* cache=nullptr;
    HRESULT hr=SHCreateItemFromParsingName(path.c_str(),nullptr,IID_PPV_ARGS(&item));
    if(SUCCEEDED(hr))hr=CoCreateInstance(clsid,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&cache));
    if(SUCCEEDED(hr)){
        // Generate the normal folder cover, and refresh additional size classes
        // only if Windows already caches them. No whole-cache deletion.
        for(UINT edge:{256u,96u,768u,1280u}){
            ISharedBitmap* bitmap=nullptr;WTS_CACHEFLAGS flags{};WTS_THUMBNAILID id{};
            if(edge!=256){
                auto cached=cache->GetThumbnail(item,edge,WTS_INCACHEONLY,&bitmap,&flags,&id);
                if(bitmap){bitmap->Release();bitmap=nullptr;}
                if(FAILED(cached))continue;
            }
            auto result=cache->GetThumbnail(item,edge,WTS_FORCEEXTRACTION,&bitmap,&flags,&id);
            if(bitmap)bitmap->Release();
            if(FAILED(result))hr=result;
        }
    }
    if(cache)cache->Release();if(item)item->Release();
    if(SUCCEEDED(hr))SHChangeNotify(SHCNE_UPDATEITEM,SHCNF_PATHW|SHCNF_FLUSHNOWAIT,path.c_str(),nullptr);
    return hr;
}
static int onVideoOpen(const std::wstring& base,const std::wstring& file){
    auto source=viewer_paths::normalized(file);
    if(source.empty()||viewer_paths::internal(file)||PathIsURLW(file.c_str()))return 1;
    DWORD attr=GetFileAttributesW(file.c_str());
    if(attr==INVALID_FILE_ATTRIBUTES||(attr&FILE_ATTRIBUTE_DIRECTORY))return 1;
    auto exe=base+L"\\cover-worker.exe";
    // Refresh the video's own thumbnail first, so Windows does not recompose
    // its parent from a stale child preview. This may invoke the media provider.
    DWORD video=cover::run(exe,{L"--refresh-thumbnail",source},35000);
    int refreshed=0,skipped=0,failed=0;auto parent=std::filesystem::path(source).parent_path();
    // Exact scope: containing folder and its parent. Do not climb to drive roots.
    for(int level=0;level<2&&!parent.empty()&&!PathIsRootW(parent.c_str());++level,parent=parent.parent_path()){
        DWORD result=cover::run(exe,{L"--refresh-thumbnail",parent.wstring()},10000);
        if(result==0)++refreshed;else if(result==2)++skipped;else ++failed;
    }
    printf("{\"refreshed\":%d,\"skipped\":%d,\"failed\":%d,\"video_refreshed\":%s}\n",refreshed,skipped,failed,video==0?"true":"false");
    return failed?1:0;
}
}
