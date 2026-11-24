// Test-only operations, restricted to the HWND created for this test directory.
#include "../windows/explorer-order.h"
#include <propsys.h>
#include <set>
#include <iostream>

using namespace explorer_order;
template<class Fn> void views(Fn fn){
    Com<IShellWindows> windows;
    if(FAILED(CoCreateInstance(CLSID_ShellWindows,nullptr,CLSCTX_LOCAL_SERVER,IID_PPV_ARGS(windows.put()))))return;
    long count=0;windows->get_Count(&count);
    for(long i=0;i<count;++i){
        VARIANT index;VariantInit(&index);index.vt=VT_I4;index.lVal=i;
        Com<IDispatch> dispatch;Com<IFolderView2> view;HWND hwnd=nullptr;
        if(SUCCEEDED(windows->Item(index,dispatch.put()))&&dispatch&&activeView(dispatch.p,view,hwnd))fn(dispatch.p,view.p,hwnd);
    }
}
int wmain(int argc,wchar_t** argv){
    if(argc<3||FAILED(CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED)))return 2;
    int status=1;std::wstring action=argv[1],directory=normalized(argv[2]);
    if(action==L"open"){
        std::set<HWND> previous;
        views([&](IDispatch*,IFolderView2*,HWND hwnd){previous.insert(hwnd);});
        std::wstring args=L"/n,/separate,\""+directory+L"\"";
        SHELLEXECUTEINFOW info{};info.cbSize=sizeof(info);info.fMask=SEE_MASK_FLAG_NO_UI;
        info.lpFile=L"explorer.exe";info.lpParameters=args.c_str();info.nShow=SW_SHOWMINNOACTIVE;
        if(ShellExecuteExW(&info))for(int i=0;i<100&&status;++i){
            Sleep(100);
            views([&](IDispatch*,IFolderView2* view,HWND hwnd){
                if(status&&!previous.count(hwnd)&&equal(folderPath(view),directory)){
                    ShowWindow(hwnd,SW_SHOWMINNOACTIVE);
                    std::cout<<reinterpret_cast<uintptr_t>(hwnd)<<'\n';status=0;
                }
            });
        }
    }else if(argc>=4){
        HWND owned=reinterpret_cast<HWND>(std::stoull(argv[3]));
        views([&](IDispatch* dispatch,IFolderView2* view,HWND hwnd){
            if(hwnd!=owned||!equal(folderPath(view),directory))return;
            if(action==L"close"){
                Com<IWebBrowser2> browser;
                if(SUCCEEDED(dispatch->QueryInterface(IID_PPV_ARGS(browser.put())))&&SUCCEEDED(browser->Quit()))status=0;
            }else if(action==L"sort"&&argc==6){
                SORTCOLUMN column{};
                if(FAILED(PSGetPropertyKeyFromName(argv[4],&column.propkey)))return;
                column.direction=std::wstring(argv[5])==L"desc"?SORT_DESCENDING:SORT_ASCENDING;
                PROPERTYKEY none{};view->SetGroupBy(none,TRUE);
                if(SUCCEEDED(view->SetSortColumns(&column,1)))status=0;
            }else if(action==L"select"&&argc==5){
                Com<IShellFolder> folder;
                if(FAILED(view->GetFolder(IID_PPV_ARGS(folder.put()))))return;
                PIDLIST_RELATIVE id=nullptr;ULONG eaten=0;
                if(SUCCEEDED(folder->ParseDisplayName(nullptr,nullptr,argv[4],&eaten,&id,nullptr))){
                    PCUITEMID_CHILD child=id;
                    if(SUCCEEDED(view->SelectAndPositionItems(1,&child,nullptr,SVSI_SELECT|SVSI_DESELECTOTHERS|SVSI_FOCUSED)))status=0;
                    CoTaskMemFree(id);
                }
            }
        });
    }
    CoUninitialize();return status;
}
