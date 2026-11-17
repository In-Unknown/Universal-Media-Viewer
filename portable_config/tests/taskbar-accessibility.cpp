// Read-only diagnostics for the taskbar's actual button rectangles.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <oleacc.h>
#include <cstdio>
#include <vector>
static void inspect(HWND w){
    IAccessible* a=nullptr;
    HRESULT hr=AccessibleObjectFromWindow(w,OBJID_CLIENT,IID_IAccessible,(void**)&a);
    if(FAILED(hr)){printf("accessible hr=%lx\n",hr);return;}
    long n=0;a->get_accChildCount(&n);printf("children=%ld\n",n);
    std::vector<VARIANT> items(n);long got=0;AccessibleChildren(a,0,n,items.data(),&got);
    for(long i=0;i<got;++i){
        IAccessible* child=a;VARIANT id=items[i];
        if(id.vt==VT_DISPATCH){id.pdispVal->QueryInterface(IID_IAccessible,(void**)&child);id.vt=VT_I4;id.lVal=CHILDID_SELF;}
        BSTR name=nullptr;child->get_accName(id,&name);long x=0,y=0,bw=0,bh=0;child->accLocation(&x,&y,&bw,&bh,id);
        wchar_t text[1024];swprintf(text,1024,L"%ld,%ld %ldx%ld %ls\n",x,y,bw,bh,name?name:L"");
        char utf8[4096];WideCharToMultiByte(CP_UTF8,0,text,-1,utf8,4096,nullptr,nullptr);printf("%s",utf8);
        SysFreeString(name);if(child!=a)child->Release();VariantClear(&items[i]);
    }
    a->Release();
}
static BOOL CALLBACK visit(HWND w,LPARAM){
    wchar_t name[128];GetClassNameW(w,name,128);
    if(wcscmp(name,L"MSTaskListWClass")==0)inspect(w);
    return TRUE;
}
int main(){CoInitialize(nullptr);EnumChildWindows(FindWindowW(L"Shell_TrayWnd",nullptr),visit,0);CoUninitialize();}
