// Icon calls never decode media or wait for the background worker.
#define UNICODE
#define _UNICODE
#include <windows.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <atomic>
#include <filesystem>
#include <string>
#include <thumbcache.h>
#include <propsys.h>
#include "cover-common.h"
#include "shell-media-kind.h"
#include "../../src/core/osdep/win32/viewer_open_protocol.h"

static const CLSID CLSID_MediaIcon = {0x4b7d7498,0x6034,0x44ac,{0xa2,0x5b,0x26,0x11,0xe9,0x53,0xbc,0x74}};
static const CLSID CLSID_MediaThumbnail = {0xadc48bb8,0x4ac5,0x40a2,{0xb8,0x4d,0x13,0x2d,0xc3,0xe4,0xb4,0x57}};
static const CLSID CLSID_OpenSelection={0x67360bd5,0xb02c,0x4c7a,{0x83,0x6f,0x60,0x2f,0xd8,0x1c,0x3a,0xb8}};
static HMODULE module;
static std::atomic<long> objects{0};
class Icon final : public IPersistFile, public IExtractIconW {
    std::atomic<ULONG> refs{1};
    std::wstring file;
    std::wstring selected;
public:
    Icon() { ++objects; }
    ~Icon() { --objects; }
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void **out) override {
        if (!out) return E_POINTER;
        *out=nullptr;
        if (iid==IID_IUnknown || iid==IID_IPersist || iid==IID_IPersistFile) *out=static_cast<IPersistFile*>(this);
        else if (iid==IID_IExtractIconW) *out=static_cast<IExtractIconW*>(this);
        else return E_NOINTERFACE;
        AddRef(); return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() override { ULONG n=--refs; if (!n) delete this; return n; }
    HRESULT STDMETHODCALLTYPE GetClassID(CLSID *id) override { if (!id) return E_POINTER; *id=CLSID_MediaIcon;return S_OK; }
    HRESULT STDMETHODCALLTYPE IsDirty() override { return S_FALSE; }
    HRESULT STDMETHODCALLTYPE Load(LPCOLESTR name,DWORD) override { if(!name)return E_POINTER;file=name;selected.clear();return S_OK; }
    HRESULT STDMETHODCALLTYPE Save(LPCOLESTR,BOOL) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE SaveCompleted(LPCOLESTR) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE GetCurFile(LPOLESTR *name) override { if(name)*name=nullptr;return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE GetIconLocation(UINT,LPWSTR path,UINT count,int *index,UINT *flags) override {
        if(!path || !index || !flags)return E_POINTER;
        auto base=cover::directory(module);
        if(viewer_paths::internal(file)){
            selected=!_wcsicmp(PathFindExtensionW(file.c_str()),L".ico")?file:base+L"\\..\\icons\\image.ico";
            if(selected.size()+1>count)return HRESULT_FROM_WIN32(ERROR_INSUFFICIENT_BUFFER);
            wcscpy_s(path,count,selected.c_str());*index=0;*flags=GIL_PERINSTANCE;return S_OK;
        }
        selected.clear();
        std::string prefix;
        auto id=cover::key(file,&prefix);
        if(id.empty())return S_FALSE;
        auto stem=cover::cache()+L"\\"+id;
        if(cover::validated(stem)){
            selected=stem+L".ico";
            auto stable=cover::shellIcon(id);
            if(!cover::exists(stable))cover::publishIcon(selected,stable,false);
            if(cover::exists(stable))selected=stable;
        }else{
            auto category=cover::readJob(stem+L".kind");
            if(category!=L"image" && category!=L"audio" && category!=L"video"){
                try{category=shell_media::category(base,file,prefix);}
                catch(const std::exception&){category.clear();}
            }
            cover::enqueue(base,file,id);
            if(category.empty())return S_FALSE;
            selected=base+L"\\..\\icons\\"+category+L".ico";
            // Keep each Explorer image-list entry independent. Hard links
            // share the packaged ICO data until the worker atomically replaces it.
            auto stable=cover::shellIcon(id);
            if(!cover::exists(stable) && !CreateHardLinkW(stable.c_str(),selected.c_str(),nullptr))
                cover::publishIcon(selected,stable,false);
            if(cover::exists(stable))selected=stable;
        }
        if(selected.size()+1>count)return HRESULT_FROM_WIN32(ERROR_INSUFFICIENT_BUFFER);
        wcscpy_s(path,count,selected.c_str());*index=0;*flags=GIL_PERINSTANCE;return S_OK;
    }
    HRESULT STDMETHODCALLTYPE Extract(LPCWSTR path,UINT,HICON *large,HICON *small,UINT sizes) override {
        if(large)*large=nullptr;
        if(small)*small=nullptr;
        if(selected.empty()){wchar_t loc[32768];int index;UINT flags;auto hr=GetIconLocation(0,loc,32768,&index,&flags);if(hr!=S_OK)return hr;}
        if(large)*large=static_cast<HICON>(LoadImageW(nullptr,selected.c_str(),IMAGE_ICON,LOWORD(sizes),LOWORD(sizes),LR_LOADFROMFILE));
        if(small)*small=static_cast<HICON>(LoadImageW(nullptr,selected.c_str(),IMAGE_ICON,HIWORD(sizes),HIWORD(sizes),LR_LOADFROMFILE));
        return (!large || *large) && (!small || *small)?S_OK:E_FAIL;
    }
};
class Thumbnail final : public IThumbnailProvider, public IInitializeWithFile, public IInitializeWithItem {
    std::atomic<ULONG> refs{1};std::wstring file;bool initialized=false;
public:
    Thumbnail(){++objects;}~Thumbnail(){--objects;}
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid,void **out) override {
        if(!out)return E_POINTER;*out=nullptr;
        if(iid==IID_IUnknown||iid==__uuidof(IThumbnailProvider))*out=static_cast<IThumbnailProvider*>(this);
        // Windows' file streams expose only a basename via Stat. Request the
        // shell item/file interface so recovery can seek the original source
        // in a separate process without copying gigabytes into a temp file.
        else if(iid==IID_IInitializeWithFile)*out=static_cast<IInitializeWithFile*>(this);
        else if(iid==IID_IInitializeWithItem)*out=static_cast<IInitializeWithItem*>(this);
        else return E_NOINTERFACE;AddRef();return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override{return ++refs;}
    ULONG STDMETHODCALLTYPE Release() override{auto n=--refs;if(!n)delete this;return n;}
    HRESULT STDMETHODCALLTYPE Initialize(LPCWSTR path,DWORD) override {if(initialized)return HRESULT_FROM_WIN32(ERROR_ALREADY_INITIALIZED);if(!path)return E_POINTER;file=path;initialized=true;return S_OK;}
    HRESULT STDMETHODCALLTYPE Initialize(IShellItem *item,DWORD) override {if(initialized)return HRESULT_FROM_WIN32(ERROR_ALREADY_INITIALIZED);if(!item)return E_POINTER;PWSTR path=nullptr;HRESULT hr=item->GetDisplayName(SIGDN_FILESYSPATH,&path);if(SUCCEEDED(hr)){file=path;CoTaskMemFree(path);initialized=true;}return hr;}
    HRESULT STDMETHODCALLTYPE GetThumbnail(UINT edge,HBITMAP *out,WTS_ALPHATYPE *alpha) override {
        if(!out||!alpha)return E_POINTER;*out=nullptr;*alpha=WTSAT_UNKNOWN;
        if(!initialized)return E_UNEXPECTED;
        if(viewer_paths::internal(file)){
            cover::Pixels pixels;if(!cover::load(file,pixels,std::min(1024U,std::max(1U,edge))))return E_FAIL;
            *out=cover::bitmap(pixels);*alpha=WTSAT_ARGB;return *out?S_OK:E_FAIL;
        }
        auto id=cover::key(file);
        if(!id.empty()){
            auto png=cover::cache()+L"\\"+id+L".png";
            if(!cover::validated(cover::cache()+L"\\"+id)){
                // The worker notifies Explorer when this item's preview is ready.
                cover::enqueue(cover::directory(module),file,id);
                return WTS_E_FAILEDEXTRACTION;
            }
            cover::Pixels pixels;if(cover::load(png,pixels,std::min(1024U,std::max(1U,edge)))){cover::badge(pixels,cover::directory(module),cover::kind(file));*out=cover::bitmap(pixels);*alpha=WTSAT_ARGB;return *out?S_OK:E_FAIL;}
            return E_FAIL;
        }
        return E_FAIL;
    }
};
static bool openPrepared(const std::filesystem::path& root, const std::wstring& file)
{
    if (!umv_local_open_path(file.c_str(), file.size()))
        return false;
    auto exe = (root / UMV_READY_EXE).wstring();
    HWND target = FindWindowExW(HWND_MESSAGE, nullptr, UMV_READY_CLASS, exe.c_str());
    if (!target) return false;
    DWORD pid = 0;
    GetWindowThreadProcessId(target, &pid);
    HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!process) return false;
    wchar_t actual[32768];
    DWORD n = 32768;
    bool matches = QueryFullProcessImageNameW(process, 0, actual, &n) &&
                   CompareStringOrdinal(actual, n, exe.c_str(), -1, TRUE) == CSTR_EQUAL;
    if (matches) AllowSetForegroundWindow(pid);
    CloseHandle(process);
    if (!matches) return false;
    COPYDATASTRUCT payload{UMV_OPEN_FILE, DWORD((file.size() + 1) * sizeof(wchar_t)),
                           const_cast<wchar_t*>(file.c_str())};
    DWORD_PTR accepted = 0;
    return SendMessageTimeoutW(target, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&payload),
                               SMTO_BLOCK | SMTO_ABORTIFHUNG, 120, &accepted) && accepted;
}

// Explorer supplies the full selection in one Drop call. Each selected file
// owns an independent viewer and can be opened across directories or formats.
class OpenSelection final : public IDropTarget {
    std::atomic<ULONG> refs{1};
public:
    OpenSelection(){ ++objects; }
    ~OpenSelection(){ --objects; }
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid,void** out) override {
        if(!out)return E_POINTER;
        *out=nullptr;
        if(iid!=IID_IUnknown && iid!=IID_IDropTarget)return E_NOINTERFACE;
        *out=static_cast<IDropTarget*>(this);AddRef();return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override {return ++refs;}
    ULONG STDMETHODCALLTYPE Release() override {auto n=--refs;if(!n)delete this;return n;}
    HRESULT STDMETHODCALLTYPE DragEnter(IDataObject*,DWORD,POINTL,DWORD* effect) override {
        if(!effect)return E_POINTER;
        *effect&=DROPEFFECT_COPY;return S_OK;
    }
    HRESULT STDMETHODCALLTYPE DragOver(DWORD,POINTL,DWORD* effect) override {
        if(!effect)return E_POINTER;
        *effect&=DROPEFFECT_COPY;return S_OK;
    }
    HRESULT STDMETHODCALLTYPE DragLeave() override {return S_OK;}
    HRESULT STDMETHODCALLTYPE Drop(IDataObject* data,DWORD,POINTL,DWORD* effect) override {
        if(!data || !effect)return E_POINTER;
        *effect=DROPEFFECT_NONE;
        auto exe=(std::filesystem::path(cover::directory(module)).parent_path().parent_path()/L"umv.exe").wstring();
        std::vector<std::wstring> paths;
        FORMATETC format{CF_HDROP,nullptr,DVASPECT_CONTENT,-1,TYMED_HGLOBAL};
        STGMEDIUM medium{};
        if(SUCCEEDED(data->GetData(&format,&medium))){
            const auto drop=static_cast<HDROP>(medium.hGlobal);
            const auto count=DragQueryFileW(drop,UINT_MAX,nullptr,0);
            for(UINT i=0;i<count;i++){
                const UINT len=DragQueryFileW(drop,i,nullptr,0);
                std::wstring path(len+1,L'\0');
                if(!len || DragQueryFileW(drop,i,path.data(),len+1)!=len){paths.clear();break;}
                path.resize(len);
                paths.push_back(std::move(path));
            }
            ReleaseStgMedium(&medium);
        }
        if(paths.empty()){
            IShellItemArray* items=nullptr;
            HRESULT hr=SHCreateShellItemArrayFromDataObject(data,IID_PPV_ARGS(&items));
            if(FAILED(hr))return hr;
            DWORD count=0;
            hr=items->GetCount(&count);
            for(DWORD i=0;SUCCEEDED(hr) && i<count;++i){
                IShellItem* item=nullptr;
                hr=items->GetItemAt(i,&item);
                if(FAILED(hr))break;
                PWSTR path=nullptr;
                hr=item->GetDisplayName(SIGDN_FILESYSPATH,&path);
                if(SUCCEEDED(hr) && path)paths.emplace_back(path);
                CoTaskMemFree(path);
                item->Release();
            }
            items->Release();
            if(FAILED(hr))return hr;
        }
        if(paths.empty())return HRESULT_FROM_WIN32(ERROR_NOT_FOUND);
        HRESULT result=S_OK;
        for(const auto& path:paths){
            if (openPrepared(std::filesystem::path(exe).parent_path(), path)) {
                *effect = DROPEFFECT_COPY;
                continue;
            }
            std::wstring args=cover::quote(exe)+L" -- "+cover::quote(path);
            STARTUPINFOW startup{sizeof(startup)};
            PROCESS_INFORMATION child{};
            if(!CreateProcessW(exe.c_str(),args.data(),nullptr,nullptr,FALSE,0,nullptr,nullptr,&startup,&child)){
                if(SUCCEEDED(result))result=HRESULT_FROM_WIN32(GetLastError());
                continue;
            }
            AllowSetForegroundWindow(child.dwProcessId);
            CloseHandle(child.hThread);
            CloseHandle(child.hProcess);
            *effect=DROPEFFECT_COPY;
        }
        return result;
    }
};
class Factory final : public IClassFactory {
    std::atomic<ULONG> refs{1};
    CLSID type;
public:
    Factory(REFCLSID t):type(t){++objects;} ~Factory(){--objects;}
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid,void **out) override {
        if(!out)return E_POINTER;*out=nullptr;
        if(iid!=IID_IUnknown && iid!=IID_IClassFactory)return E_NOINTERFACE;
        *out=static_cast<IClassFactory*>(this);AddRef();return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override{return ++refs;}
    ULONG STDMETHODCALLTYPE Release() override{ULONG n=--refs;if(!n)delete this;return n;}
    HRESULT STDMETHODCALLTYPE CreateInstance(IUnknown *outer,REFIID iid,void **out) override {
        if(outer)return CLASS_E_NOAGGREGATION;
        IUnknown *object=nullptr;
        if(type==CLSID_OpenSelection)object=static_cast<IDropTarget*>(new(std::nothrow) OpenSelection);
        else if(type==CLSID_MediaThumbnail)object=static_cast<IThumbnailProvider*>(new(std::nothrow) Thumbnail);
        else object=static_cast<IPersistFile*>(new(std::nothrow) Icon);
        if(!object)return E_OUTOFMEMORY;
        HRESULT hr=object->QueryInterface(iid,out);object->Release();return hr;
    }
    HRESULT STDMETHODCALLTYPE LockServer(BOOL lock) override{if(lock)++objects;else --objects;return S_OK;}
};
extern "C" __declspec(dllexport) HRESULT __stdcall DllGetClassObject(REFCLSID clsid,REFIID iid,void **out){
    if(clsid!=CLSID_MediaIcon && clsid!=CLSID_MediaThumbnail && clsid!=CLSID_OpenSelection)return CLASS_E_CLASSNOTAVAILABLE;
    Factory *f=new(std::nothrow) Factory(clsid);if(!f)return E_OUTOFMEMORY;
    HRESULT hr=f->QueryInterface(iid,out);f->Release();return hr;
}
extern "C" __declspec(dllexport) HRESULT __stdcall DllCanUnloadNow(){return objects==0?S_OK:S_FALSE;}
BOOL WINAPI DllMain(HINSTANCE instance,DWORD reason,LPVOID){if(reason==DLL_PROCESS_ATTACH){module=instance;DisableThreadLibraryCalls(instance);}return TRUE;}
