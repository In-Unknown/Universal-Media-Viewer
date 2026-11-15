// Icon calls never decode media or wait for the background worker.
#define UNICODE
#define _UNICODE
#include <windows.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <atomic>
#include <string>
#include <thumbcache.h>
#include <propsys.h>
#include "cover-common.h"

static const CLSID CLSID_MediaIcon = {0x4b04583f,0xbef7,0x456c,{0xb0,0xde,0xcb,0x18,0x26,0xa6,0x0e,0x33}};
static const CLSID CLSID_MediaThumbnail = {0xd8e898ee,0x3b5c,0x4e66,{0x8a,0x26,0xf8,0xbd,0x96,0x61,0x71,0x31}};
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
    HRESULT STDMETHODCALLTYPE Load(LPCOLESTR name,DWORD) override { if(!name)return E_POINTER;file=name;return S_OK; }
    HRESULT STDMETHODCALLTYPE Save(LPCOLESTR,BOOL) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE SaveCompleted(LPCOLESTR) override { return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE GetCurFile(LPOLESTR *name) override { if(name)*name=nullptr;return E_NOTIMPL; }
    HRESULT STDMETHODCALLTYPE GetIconLocation(UINT,LPWSTR path,UINT count,int *index,UINT *flags) override {
        if(!path || !index || !flags)return E_POINTER;
        auto base=cover::directory(module),id=cover::key(file);
        selected=cover::cache()+L"\\"+id+L".ico";
        bool ready=!id.empty()&&cover::exists(selected);
        if(!ready){selected=base+L"\\..\\icons\\"+cover::kind(file)+L".ico";cover::enqueue(base,file,id);}
        // A distinct cache identity per file AND generation prevents Explorer
        // from reusing the first file's icon for an entire media type.
        auto location=L"mpv-cover:"+id+(ready?L":ready":L":pending");
        if(location.size()+1>count)return HRESULT_FROM_WIN32(ERROR_INSUFFICIENT_BUFFER);
        wcscpy_s(path,count,location.c_str());*index=0;*flags=GIL_PERINSTANCE|GIL_NOTFILENAME|(ready?0:GIL_DONTCACHE);return S_OK;
    }
    HRESULT STDMETHODCALLTYPE Extract(LPCWSTR path,UINT,HICON *large,HICON *small,UINT sizes) override {
        if(selected.empty()){wchar_t loc[256];int index;UINT flags;GetIconLocation(0,loc,256,&index,&flags);}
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
        if(!initialized)return E_UNEXPECTED;auto id=cover::key(file);
        if(!id.empty()){
            auto png=cover::cache()+L"\\"+id+L".png";
            if(!cover::exists(png))cover::run(cover::directory(module)+L"\\cover-worker.exe",{L"--ensure",file},35000);
            cover::Pixels pixels;if(cover::load(png,pixels,std::min(1024U,std::max(1U,edge)))){*out=cover::bitmap(pixels);*alpha=WTSAT_ARGB;return *out?S_OK:E_FAIL;}
            return E_FAIL;
        }
        return E_FAIL;
    }
};
class Factory final : public IClassFactory {
    std::atomic<ULONG> refs{1};
    bool thumbnail;
public:
    Factory(bool t):thumbnail(t){++objects;} ~Factory(){--objects;}
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid,void **out) override {
        if(!out)return E_POINTER;*out=nullptr;
        if(iid!=IID_IUnknown && iid!=IID_IClassFactory)return E_NOINTERFACE;
        *out=static_cast<IClassFactory*>(this);AddRef();return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override{return ++refs;}
    ULONG STDMETHODCALLTYPE Release() override{ULONG n=--refs;if(!n)delete this;return n;}
    HRESULT STDMETHODCALLTYPE CreateInstance(IUnknown *outer,REFIID iid,void **out) override {
        if(outer)return CLASS_E_NOAGGREGATION;
        IUnknown *object=nullptr;if(thumbnail)object=static_cast<IThumbnailProvider*>(new(std::nothrow) Thumbnail);else object=static_cast<IPersistFile*>(new(std::nothrow) Icon);if(!object)return E_OUTOFMEMORY;
        HRESULT hr=object->QueryInterface(iid,out);object->Release();return hr;
    }
    HRESULT STDMETHODCALLTYPE LockServer(BOOL lock) override{if(lock)++objects;else --objects;return S_OK;}
};
extern "C" __declspec(dllexport) HRESULT __stdcall DllGetClassObject(REFCLSID clsid,REFIID iid,void **out){
    if(clsid!=CLSID_MediaIcon&&clsid!=CLSID_MediaThumbnail)return CLASS_E_CLASSNOTAVAILABLE;
    Factory *f=new(std::nothrow) Factory(clsid==CLSID_MediaThumbnail);if(!f)return E_OUTOFMEMORY;
    HRESULT hr=f->QueryInterface(iid,out);f->Release();return hr;
}
extern "C" __declspec(dllexport) HRESULT __stdcall DllCanUnloadNow(){return objects==0?S_OK:S_FALSE;}
BOOL WINAPI DllMain(HINSTANCE instance,DWORD reason,LPVOID){if(reason==DLL_PROCESS_ATTACH){module=instance;DisableThreadLibraryCalls(instance);}return TRUE;}
