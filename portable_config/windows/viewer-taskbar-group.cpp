// Per-window Shell identity: the actual decoded media kind determines grouping.
// No process-global AppID, registry mutation, Explorer restart, or window hook.
#define WIN32_LEAN_AND_MEAN
#define _WIN32_WINNT 0x0601
#include <windows.h>
#include <shellapi.h>
#include <shobjidl.h>
#include <propkey.h>
#include <propvarutil.h>
#include <oleacc.h>
#include <algorithm>
#include <cstdint>
#include <cwchar>
#include <string>
#include <vector>

static const wchar_t* const ids[]={L"",L"mpv.Viewer.Video",L"mpv.Viewer.Audio",L"mpv.Viewer.Image"};
static const wchar_t* const names[]={L"",L"mpv 视频",L"mpv 音频",L"mpv 图片"};
static const wchar_t* const kinds[]={L"",L"视频",L"音频",L"图片"};
static const wchar_t* const kind_tag=L"mpv.Viewer.NamedGroup.Kind.v1";
static const wchar_t* const order_tag=L"mpv.Viewer.NamedGroup.Order.v1";
// File names are stored as strings in the window property store, never as
// pointers into another process or shared temporary files.
static const PROPERTYKEY file_key={{0x8c9a6881,0x7769,0x4b57,{0x9c,0x96,0x70,0x45,0x20,0x39,0x82,0x11}},1};
static const PROPERTYKEY full_key={file_key.fmtid,2};
static const PROPERTYKEY width_key={file_key.fmtid,3};
static HWND published_window=nullptr;
static int published_kind=0;
static std::wstring published_file,applied_label;
static HWND measured_window=nullptr;
static int stable_width=0,pending_width=0,measured_kind=0;
static ULONGLONG pending_since=0;
struct ComScope {
    HRESULT result=CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED);
    ~ComScope(){if(SUCCEEDED(result))CoUninitialize();}
};
static HRESULT text_property(IPropertyStore* store,REFPROPERTYKEY key,const wchar_t* text){
    PROPVARIANT value;PropVariantInit(&value);
    HRESULT hr=text?InitPropVariantFromString(text,&value):S_OK;
    if(SUCCEEDED(hr))hr=store->SetValue(key,value);
    PropVariantClear(&value);return hr;
}
extern "C" __declspec(dllexport) long viewer_taskbar_identity(HWND window,int kind,const wchar_t* group_icon){
    DWORD pid=0;GetWindowThreadProcessId(window,&pid);
    if(pid!=GetCurrentProcessId() || kind<1 || kind>3 || !group_icon)return E_INVALIDARG;
    ComScope com;
    if(FAILED(com.result) && com.result!=RPC_E_CHANGED_MODE)return com.result;
    IPropertyStore* store=nullptr;
    HRESULT hr=SHGetPropertyStoreForWindow(window,IID_PPV_ARGS(&store));
    if(FAILED(hr))return hr;
    wchar_t exe[32768];DWORD length=GetModuleFileNameW(nullptr,exe,32768);
    std::wstring command=L"\""+std::wstring(exe,length)+L"\" --player-operation-mode=pseudo-gui";
    // Shell uses this icon for a combined group or pinned shortcut. Uncombined
    // buttons retain the file-specific WM_SETICON image. Set metadata first.
    hr=text_property(store,PKEY_AppUserModel_RelaunchCommand,command.c_str());
    if(SUCCEEDED(hr))hr=text_property(store,PKEY_AppUserModel_RelaunchDisplayNameResource,names[kind]);
    if(SUCCEEDED(hr))hr=text_property(store,PKEY_AppUserModel_RelaunchIconResource,group_icon);
    if(SUCCEEDED(hr))hr=text_property(store,PKEY_AppUserModel_ID,ids[kind]);
    if(SUCCEEDED(hr))hr=store->Commit();
    store->Release();
    return hr;
}

static std::wstring get_text(IPropertyStore* store,REFPROPERTYKEY key){
    PROPVARIANT value;PropVariantInit(&value);
    std::wstring result;
    if(SUCCEEDED(store->GetValue(key,&value)) && value.vt==VT_LPWSTR && value.pwszVal)result=value.pwszVal;
    PropVariantClear(&value);return result;
}
struct Member {HWND window;UINT_PTR order;std::wstring file;};
struct Members {int kind;std::vector<Member> values;};
static BOOL CALLBACK collect(HWND window,LPARAM param){
    auto& members=*reinterpret_cast<Members*>(param);
    if(reinterpret_cast<INT_PTR>(GetPropW(window,kind_tag))!=members.kind || !IsWindowVisible(window))return TRUE;
    IPropertyStore* store=nullptr;
    if(SUCCEEDED(SHGetPropertyStoreForWindow(window,IID_PPV_ARGS(&store)))){
        auto file=get_text(store,file_key);
        if(!file.empty())members.values.push_back({window,reinterpret_cast<UINT_PTR>(GetPropW(window,order_tag)),file});
        store->Release();
    }
    return TRUE;
}
struct ButtonWidths {std::wstring label;HMONITOR monitor;int matched=0;int minimum=0;UINT dpi=96;};
static BOOL CALLBACK task_list(HWND window,LPARAM param){
    auto& widths=*reinterpret_cast<ButtonWidths*>(param);
    wchar_t name[64];GetClassNameW(window,name,64);
    if(wcscmp(name,L"MSTaskListWClass")!=0)return TRUE;
    if(MonitorFromWindow(window,MONITOR_DEFAULTTONEAREST)!=widths.monitor)return TRUE;
    IAccessible* accessible=nullptr;
    if(FAILED(AccessibleObjectFromWindow(window,OBJID_CLIENT,IID_IAccessible,(void**)&accessible)))return TRUE;
    long count=0;accessible->get_accChildCount(&count);count=std::min<long>(count,2048);
    if(count>0){
        std::vector<VARIANT> children(count);long got=0;
        if(SUCCEEDED(AccessibleChildren(accessible,0,count,children.data(),&got))){
            for(long i=0;i<got;++i){
                IAccessible* child=accessible;VARIANT id=children[i];
                if(id.vt==VT_DISPATCH){
                    child=nullptr;id.pdispVal->QueryInterface(IID_IAccessible,(void**)&child);
                    id.vt=VT_I4;id.lVal=CHILDID_SELF;
                }
                if(child){
                    long x=0,y=0,w=0,h=0;BSTR text=nullptr;
                    child->accLocation(&x,&y,&w,&h,id);child->get_accName(id,&text);
                    // Ignore hidden group containers and icon-only controls.
                    if(text && *text && w>MulDiv(60,widths.dpi,96) && h>0){
                        widths.minimum=widths.minimum?std::min(widths.minimum,int(w)):int(w);
                        std::wstring value(text);
                        if(!widths.label.empty() && (value==widths.label || value.find(widths.label+L" - ")==0))
                            widths.matched=widths.matched?std::min(widths.matched,int(w)):int(w);
                    }
                    SysFreeString(text);if(child!=accessible)child->Release();
                }
                VariantClear(&children[i]);
            }
        }
    }
    accessible->Release();return TRUE;
}
static BOOL CALLBACK taskbar(HWND window,LPARAM param){
    wchar_t name[64];GetClassNameW(window,name,64);
    if(wcscmp(name,L"Shell_TrayWnd")==0 || wcscmp(name,L"Shell_SecondaryTrayWnd")==0)
        EnumChildWindows(window,task_list,param);
    return TRUE;
}
static UINT dpi_for(HWND window){
    using Function=UINT(WINAPI*)(HWND);
    auto fn=reinterpret_cast<Function>(GetProcAddress(GetModuleHandleW(L"user32"),"GetDpiForWindow"));
    UINT dpi=fn?fn(window):96;return dpi?dpi:96;
}
static int label_width(HWND window,const std::wstring& previous,UINT dpi){
    ButtonWidths widths{previous,MonitorFromWindow(window,MONITOR_DEFAULTTONEAREST),0,0,dpi};
    EnumWindows(taskbar,reinterpret_cast<LPARAM>(&widths));
    int button=widths.matched?widths.matched:widths.minimum?widths.minimum:MulDiv(160,dpi,96);
    // Reserve icon, margins and the stacked-button edge before fitting text.
    return std::max(MulDiv(20,dpi,96),button-MulDiv(48,dpi,96));
}
static std::wstring fit(const std::wstring& text,bool plural,int width,UINT dpi){
    NONCLIENTMETRICSW metrics{};metrics.cbSize=sizeof(metrics);
    using Function=BOOL(WINAPI*)(UINT,UINT,PVOID,UINT,UINT);
    auto fn=reinterpret_cast<Function>(GetProcAddress(GetModuleHandleW(L"user32"),"SystemParametersInfoForDpi"));
    if(fn)fn(SPI_GETNONCLIENTMETRICS,sizeof(metrics),&metrics,0,dpi);
    else SystemParametersInfoW(SPI_GETNONCLIENTMETRICS,sizeof(metrics),&metrics,0);
    if(!metrics.lfMessageFont.lfHeight){metrics.lfMessageFont.lfHeight=-MulDiv(12,dpi,96);wcscpy(metrics.lfMessageFont.lfFaceName,L"Segoe UI");}
    HDC dc=GetDC(nullptr);HFONT font=CreateFontIndirectW(&metrics.lfMessageFont);
    auto previous=SelectObject(dc,font);
    auto pixels=[&](const std::wstring& value){SIZE size{};GetTextExtentPoint32W(dc,value.c_str(),static_cast<int>(value.size()),&size);return size.cx;};
    std::wstring result=text;
    if(pixels(text)>width){
        const std::wstring suffix=plural?L"…等":L"…";
        size_t lo=0,hi=text.size();
        while(lo<hi){size_t mid=(lo+hi+1)/2;if(pixels(text.substr(0,mid)+suffix)<=width)lo=mid;else hi=mid-1;}
        // Do not leave an unmatched UTF-16 surrogate at the cut.
        if(lo && text[lo-1]>=0xd800 && text[lo-1]<=0xdbff)--lo;
        while(lo && (text[lo-1]==L'、' || text[lo-1]==L' '))--lo;
        result=text.substr(0,lo)+suffix;
    }
    SelectObject(dc,previous);DeleteObject(font);ReleaseDC(nullptr,dc);return result;
}
static std::wstring caption_id(int kind,const std::wstring& full,const std::wstring& label){
    // Explorer caches a running group's caption by AppID. Version only the
    // caption identity, shared by every member, to make changes visible without
    // hiding windows, restarting Explorer or changing taskbar preferences.
    uint64_t hash=14695981039346656037ULL;
    for(wchar_t ch:full+L"\n"+label){hash^=static_cast<uint16_t>(ch);hash*=1099511628211ULL;}
    wchar_t suffix[32];swprintf(suffix,32,L".Names.%016llx",static_cast<unsigned long long>(hash));
    return std::wstring(ids[kind])+suffix;
}
extern "C" __declspec(dllexport) int viewer_taskbar_name(HWND window,int kind,const wchar_t* file,
    wchar_t* full,int full_size,wchar_t* label,int label_size,int* available,wchar_t* app_id,int id_size){
    DWORD pid=0;GetWindowThreadProcessId(window,&pid);
    if(pid!=GetCurrentProcessId() || kind<1 || kind>3 || !file || !*file || full_size<1 || label_size<1 || id_size<1)return E_INVALIDARG;
    ComScope com;if(FAILED(com.result) && com.result!=RPC_E_CHANGED_MODE)return com.result;
    IPropertyStore* store=nullptr;HRESULT hr=SHGetPropertyStoreForWindow(window,IID_PPV_ARGS(&store));
    if(FAILED(hr))return hr;
    if(published_window!=window || published_kind!=kind || published_file!=file){
        hr=text_property(store,file_key,file);
        if(SUCCEEDED(hr))hr=store->Commit();
        if(FAILED(hr)){store->Release();return hr;}
        SetPropW(window,kind_tag,reinterpret_cast<HANDLE>(static_cast<INT_PTR>(kind)));
        if(published_kind!=kind || !GetPropW(window,order_tag))SetPropW(window,order_tag,reinterpret_cast<HANDLE>(static_cast<UINT_PTR>(GetTickCount64())));
        if(published_window!=window || published_kind!=kind)applied_label.clear();
        published_window=window;published_kind=kind;published_file=file;
    }
    Members members{kind,{}};EnumWindows(collect,reinterpret_cast<LPARAM>(&members));
    std::sort(members.values.begin(),members.values.end(),[](const Member& a,const Member& b){
        return a.order==b.order?reinterpret_cast<UINT_PTR>(a.window)<reinterpret_cast<UINT_PTR>(b.window):a.order<b.order;
    });
    std::wstring text;
    for(const auto& member:members.values){if(!text.empty())text+=L"、";text+=member.file;}
    if(text.empty())text=file;
    bool plural=members.values.size()>1;
    if(plural)text+=std::wstring(L"等")+kinds[kind];
    // Every process measures the same oldest member, so windows on different
    // monitors cannot disagree about the group's identity or caption.
    HWND leader=members.values.empty()?window:members.values.front().window;
    std::wstring previous=applied_label,common_full,common_id,common_width;
    IPropertyStore* leader_store=nullptr;
    if(SUCCEEDED(SHGetPropertyStoreForWindow(leader,IID_PPV_ARGS(&leader_store)))){
        previous=get_text(leader_store,PKEY_AppUserModel_RelaunchDisplayNameResource);
        common_full=get_text(leader_store,full_key);common_width=get_text(leader_store,width_key);
        common_id=get_text(leader_store,PKEY_AppUserModel_ID);leader_store->Release();
    }
    // The oldest member is the only caption writer. New members join its
    // current caption immediately, then its next tick includes their names.
    // This avoids competing width measurements and transient split groups.
    if(leader!=window && !common_full.empty()){
        if(get_text(store,PKEY_AppUserModel_ID)!=common_id){
            hr=text_property(store,PKEY_AppUserModel_RelaunchDisplayNameResource,previous.c_str());
            if(SUCCEEDED(hr))hr=text_property(store,full_key,common_full.c_str());
            if(SUCCEEDED(hr))hr=text_property(store,width_key,common_width.c_str());
            if(SUCCEEDED(hr))hr=text_property(store,PKEY_AppUserModel_ID,common_id.c_str());
            if(SUCCEEDED(hr))hr=store->Commit();
        }
        store->Release();if(FAILED(hr))return hr;
        *available=_wtoi(common_width.c_str());
        lstrcpynW(full,common_full.c_str(),full_size);lstrcpynW(label,previous.c_str(),label_size);
        lstrcpynW(app_id,common_id.c_str(),id_size);
        return static_cast<int>(members.values.size());
    }
    UINT dpi=dpi_for(leader);
    const int measured=std::max(8,label_width(leader,previous.empty()?names[kind]:previous,dpi)/8*8);
    if(measured_window!=leader || measured_kind!=kind){
        measured_window=leader;measured_kind=kind;stable_width=measured;pending_width=measured;pending_since=GetTickCount64();
    }
    // Explorer animates regrouping; wait for a stable width before changing a
    // caption again. Measuring the transient animation caused rename feedback.
    if(measured!=pending_width){pending_width=measured;pending_since=GetTickCount64();}
    else if(GetTickCount64()-pending_since>=1800)stable_width=pending_width;
    *available=stable_width;
    auto shortened=fit(text,plural,*available,dpi);
    auto identity=caption_id(kind,text,shortened);
    if(members.values.empty())members.values.push_back({window,0,file});
    for(const auto& member:members.values){
        IPropertyStore* target=nullptr;
        hr=SHGetPropertyStoreForWindow(member.window,IID_PPV_ARGS(&target));
        if(FAILED(hr))continue; // A member can close during enumeration.
        if(get_text(target,PKEY_AppUserModel_ID)!=identity){
            hr=text_property(target,PKEY_AppUserModel_RelaunchDisplayNameResource,shortened.c_str());
            if(SUCCEEDED(hr))hr=text_property(target,full_key,text.c_str());
            if(SUCCEEDED(hr))hr=text_property(target,width_key,std::to_wstring(*available).c_str());
            if(SUCCEEDED(hr))hr=text_property(target,PKEY_AppUserModel_ID,identity.c_str());
            if(SUCCEEDED(hr))hr=target->Commit();
        }
        target->Release();if(FAILED(hr))break;
    }
    applied_label=shortened;
    store->Release();if(FAILED(hr))return hr;
    lstrcpynW(full,text.c_str(),full_size);lstrcpynW(label,shortened.c_str(),label_size);
    lstrcpynW(app_id,identity.c_str(),id_size);
    return static_cast<int>(members.values.size());
}
extern "C" __declspec(dllexport) void viewer_taskbar_name_remove(HWND window){
    DWORD pid=0;GetWindowThreadProcessId(window,&pid);
    if(pid==GetCurrentProcessId()){RemovePropW(window,kind_tag);RemovePropW(window,order_tag);}
}
