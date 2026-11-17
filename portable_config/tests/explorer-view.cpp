// Change only the explicitly supplied test Explorer window, including icon size.
#include <windows.h>
#include <shlobj.h>
#include <exdisp.h>
#include <servprov.h>
#include <cstdio>
int main(int argc,char **argv){
    if(argc!=4)return 2;
    HWND target=(HWND)(ULONG_PTR)strtoull(argv[1],nullptr,10);
    CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED);
    IShellWindows *windows=nullptr;HRESULT hr=CoCreateInstance(CLSID_ShellWindows,nullptr,CLSCTX_ALL,IID_PPV_ARGS(&windows));
    bool found=false;
    if(windows){long count=0;windows->get_Count(&count);
        for(long n=0;n<count;n++){
            VARIANT index;VariantInit(&index);index.vt=VT_I4;index.lVal=n;
            IDispatch *dispatch=nullptr;windows->Item(index,&dispatch);if(!dispatch)continue;
            IWebBrowserApp *web=nullptr;dispatch->QueryInterface(IID_PPV_ARGS(&web));
            SHANDLE_PTR handle=0;if(web){web->get_HWND(&handle);web->Release();}
            if((HWND)handle==target){
                found=true;IServiceProvider *services=nullptr;IShellBrowser *browser=nullptr;IShellView *view=nullptr;IFolderView2 *folder=nullptr;
                hr=dispatch->QueryInterface(IID_PPV_ARGS(&services));
                if(SUCCEEDED(hr))hr=services->QueryService(SID_STopLevelBrowser,IID_PPV_ARGS(&browser));
                if(SUCCEEDED(hr))hr=browser->QueryActiveShellView(&view);
                if(SUCCEEDED(hr))hr=view->QueryInterface(IID_PPV_ARGS(&folder));
                if(SUCCEEDED(hr))hr=folder->SetViewModeAndIconSize((FOLDERVIEWMODE)atoi(argv[2]),atoi(argv[3]));
                if(folder)folder->Release();if(view)view->Release();if(browser)browser->Release();if(services)services->Release();
            }
            dispatch->Release();if(found)break;
        }windows->Release();
    }
    printf("view=0x%08lx found=%d\n",(unsigned long)hr,found);CoUninitialize();return found&&SUCCEEDED(hr)?0:1;
}
