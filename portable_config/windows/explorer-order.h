#pragma once
// Read an Explorer folder view. No registry, folder preference or window writes.
#include <windows.h>
#include <exdisp.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <shlwapi.h>
#include <servprov.h>
#include <filesystem>
#include <string>
#include <vector>

namespace explorer_order {
template<class T> struct Com {
    T* p=nullptr;
    ~Com(){if(p)p->Release();}
    Com()=default;
    Com(const Com&)=delete;
    Com& operator=(const Com&)=delete;
    T** put(){if(p)p->Release();p=nullptr;return &p;}
    T* operator->()const{return p;}
    explicit operator bool()const{return p!=nullptr;}
};
inline std::wstring normalized(const std::wstring& path){
    auto s=std::filesystem::absolute(std::filesystem::path(path)).lexically_normal().wstring();
    for(auto& c:s)if(c==L'/')c=L'\\';
    if(s.rfind(L"\\\\?\\UNC\\",0)==0)s=L"\\\\"+s.substr(8);
    else if(s.rfind(L"\\\\?\\",0)==0)s=s.substr(4);
    while(s.size()>3&&s.back()==L'\\')s.pop_back();
    return s;
}
inline bool equal(const std::wstring& a,const std::wstring& b){
    return CompareStringOrdinal(a.c_str(),-1,b.c_str(),-1,TRUE)==CSTR_EQUAL;
}
inline std::wstring itemPath(IShellItem* item){
    PWSTR value=nullptr;
    if(FAILED(item->GetDisplayName(SIGDN_FILESYSPATH,&value)))return {};
    std::wstring result=value;CoTaskMemFree(value);return normalized(result);
}
inline std::wstring folderPath(IFolderView2* view){
    Com<IPersistFolder2> folder;
    if(FAILED(view->GetFolder(IID_PPV_ARGS(folder.put()))))return {};
    PIDLIST_ABSOLUTE id=nullptr;
    if(FAILED(folder->GetCurFolder(&id)))return {};
    wchar_t path[32768]{};
    bool ok=SHGetPathFromIDListEx(id,path,32768,GPFIDL_DEFAULT)!=FALSE;
    CoTaskMemFree(id);return ok?normalized(path):L"";
}
inline bool activeView(IDispatch* dispatch,Com<IFolderView2>& view,HWND& hwnd){
    Com<IWebBrowser2> browser;Com<IServiceProvider> provider;
    Com<IShellBrowser> shell;Com<IShellView> shellView;
    if(FAILED(dispatch->QueryInterface(IID_PPV_ARGS(browser.put()))))return false;
    SHANDLE_PTR handle=0;
    if(FAILED(browser->get_HWND(&handle)))return false;
    hwnd=reinterpret_cast<HWND>(handle);
    if(FAILED(dispatch->QueryInterface(IID_PPV_ARGS(provider.put())))||
       FAILED(provider->QueryService(SID_STopLevelBrowser,IID_PPV_ARGS(shell.put())))||
       FAILED(shell->QueryActiveShellView(shellView.put()))||
       FAILED(shellView->QueryInterface(IID_PPV_ARGS(view.put()))))return false;
    return true;
}
struct Result {std::vector<std::wstring> files;HWND hwnd=nullptr;bool selected=false;};
inline bool contains(IFolderView2* view,UINT flags,const std::wstring& path){
    Com<IShellItemArray> items;
    if(FAILED(view->Items(flags,IID_PPV_ARGS(items.put()))))return false;
    DWORD count=0;if(FAILED(items->GetCount(&count))||count>50000)return false;
    for(DWORD i=0;i<count;++i){
        Com<IShellItem> item;
        if(SUCCEEDED(items->GetItemAt(i,item.put()))&&equal(itemPath(item.p),path))return true;
    }
    return false;
}
inline Result read(const std::wstring& input,bool directoryInput=false){
    const auto path=normalized(input);
    const auto directory=directoryInput?path:normalized(std::filesystem::path(path).parent_path().wstring());
    Com<IShellWindows> windows;
    if(FAILED(CoCreateInstance(CLSID_ShellWindows,nullptr,CLSCTX_LOCAL_SERVER,IID_PPV_ARGS(windows.put()))))return {};
    long count=0;if(FAILED(windows->get_Count(&count)))return {};
    Result best;int bestRank=INT_MAX;const auto started=GetTickCount64();
    for(long i=0;i<count&&i<256;++i){
        if(GetTickCount64()-started>400)break;
        VARIANT index;VariantInit(&index);index.vt=VT_I4;index.lVal=i;
        Com<IDispatch> dispatch;Com<IFolderView2> view;HWND hwnd=nullptr;
        if(FAILED(windows->Item(index,dispatch.put()))||!dispatch||!activeView(dispatch.p,view,hwnd)||
           !equal(folderPath(view.p),directory))continue;
        const bool selected=contains(view.p,SVGIO_SELECTION,path);
        int rank=0;for(HWND w=GetTopWindow(nullptr);w&&w!=hwnd;w=GetWindow(w,GW_HWNDNEXT))++rank;
        if(!selected)rank+=100000;
        if(rank>=bestRank)continue;
        Com<IShellItemArray> items;
        if(FAILED(view->Items(SVGIO_ALLVIEW|SVGIO_FLAG_VIEWORDER,IID_PPV_ARGS(items.put()))))continue;
        DWORD n=0;if(FAILED(items->GetCount(&n))||n>50000)continue;
        Result candidate;candidate.hwnd=hwnd;candidate.selected=selected;bool found=directoryInput;
        size_t characters=0;
        for(DWORD j=0;j<n;++j){
            Com<IShellItem> item;if(FAILED(items->GetItemAt(j,item.put())))continue;
            SFGAOF attrs=0;
            if(FAILED(item->GetAttributes(SFGAO_FOLDER|SFGAO_FILESYSTEM,&attrs))||
               !(attrs&SFGAO_FILESYSTEM)||(!directoryInput&&(attrs&SFGAO_FOLDER)))continue;
            auto value=itemPath(item.p);if(value.empty())continue;
            // Search results and virtual folders must not introduce other dirs.
            if(!equal(normalized(std::filesystem::path(value).parent_path().wstring()),directory))continue;
            found=found||equal(value,path);characters+=value.size();
            if(characters>4*1024*1024){found=false;break;}
            candidate.files.push_back(std::move(value));
        }
        if(found){best=std::move(candidate);bestRank=rank;}
    }
    return best;
}
}
