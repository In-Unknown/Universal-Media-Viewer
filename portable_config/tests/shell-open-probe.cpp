#include <windows.h>
#include <shellapi.h>
#include <stdio.h>
int wmain(int argc,wchar_t **argv){
    if(argc!=2)return 2;SHELLEXECUTEINFOW s{sizeof(s)};s.fMask=SEE_MASK_NOCLOSEPROCESS|SEE_MASK_NOASYNC|SEE_MASK_FLAG_NO_UI;s.lpVerb=L"open";s.lpFile=argv[1];s.nShow=SW_HIDE;
    if(!ShellExecuteExW(&s)){printf("ShellExecute error=%lu\n",GetLastError());return 1;}
    if(!s.hProcess){puts("No new process handle (possibly an application picker or existing app)");return 1;}
    wchar_t path[32768];DWORD n=32768;bool ok=QueryFullProcessImageNameW(s.hProcess,0,path,&n)!=0;
    wprintf(L"opened=%ls\n",ok?path:L"<unknown>");bool mpv=ok&&n>=7&&!_wcsicmp(path+n-7,L"mpv.exe");
    // Only terminate the disposable player this test just launched.
    if(mpv){WaitForInputIdle(s.hProcess,2000);TerminateProcess(s.hProcess,0);WaitForSingleObject(s.hProcess,2000);}
    CloseHandle(s.hProcess);return mpv?0:1;
}
