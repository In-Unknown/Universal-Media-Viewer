#pragma once
// Seekable loopback bytes for native decoders built without HTTP support.
// No format knowledge, local output or proxy access belongs in this layer.
#include <windows.h>
#include <winhttp.h>
#include <string>
#include <cstdint>
#include <algorithm>
#include <limits>
namespace media_source {
class LoopbackReader {
    HINTERNET session=nullptr,connection=nullptr;
    std::wstring resource;
    uint64_t length=0,position=0;
    HINTERNET request(const wchar_t* method,const std::wstring& headers,DWORD expected) {
        auto handle=WinHttpOpenRequest(connection,method,resource.c_str(),nullptr,WINHTTP_NO_REFERER,WINHTTP_DEFAULT_ACCEPT_TYPES,0);
        if(!handle)return nullptr;
        DWORD policy=WINHTTP_OPTION_REDIRECT_POLICY_NEVER;
        WinHttpSetOption(handle,WINHTTP_OPTION_REDIRECT_POLICY,&policy,sizeof(policy));
        DWORD status=0,bytes=sizeof(status);
        if(!WinHttpSendRequest(handle,headers.c_str(),DWORD(headers.size()),nullptr,0,0,0)||
           !WinHttpReceiveResponse(handle,nullptr)||
           !WinHttpQueryHeaders(handle,WINHTTP_QUERY_STATUS_CODE|WINHTTP_QUERY_FLAG_NUMBER,nullptr,&status,&bytes,nullptr)||status!=expected){
            WinHttpCloseHandle(handle);return nullptr;
        }
        return handle;
    }
public:
    ~LoopbackReader(){if(connection)WinHttpCloseHandle(connection);if(session)WinHttpCloseHandle(session);}
    bool open(const wchar_t* url) {
        URL_COMPONENTS parts{};parts.dwStructSize=sizeof(parts);parts.dwHostNameLength=parts.dwUrlPathLength=parts.dwExtraInfoLength=DWORD(-1);
        if(!WinHttpCrackUrl(url,0,0,&parts)||parts.nScheme!=INTERNET_SCHEME_HTTP||
           std::wstring(parts.lpszHostName,parts.dwHostNameLength)!=L"127.0.0.1")return false;
        resource.assign(parts.lpszUrlPath,parts.dwUrlPathLength);
        if(parts.dwExtraInfoLength)resource.append(parts.lpszExtraInfo,parts.dwExtraInfoLength);
        session=WinHttpOpen(L"mpv media reader",WINHTTP_ACCESS_TYPE_NO_PROXY,nullptr,nullptr,0);if(!session)return false;
        WinHttpSetTimeouts(session,3000,3000,3000,3000);
        connection=WinHttpConnect(session,L"127.0.0.1",parts.nPort,0);if(!connection)return false;
        auto handle=request(L"HEAD",L"",200);if(!handle)return false;
        wchar_t text[32]{};DWORD bytes=sizeof(text);
        bool ok=WinHttpQueryHeaders(handle,WINHTTP_QUERY_CONTENT_LENGTH,nullptr,text,&bytes,nullptr)!=FALSE;
        if(ok){wchar_t* end=nullptr;length=_wcstoui64(text,&end,10);ok=end!=text&&*end==0&&length>0&&length<=uint64_t(INT64_MAX);}
        WinHttpCloseHandle(handle);return ok;
    }
    int64_t size()const{return int64_t(length);}
    int64_t seek(int64_t offset,int origin) {
        int64_t base=origin==0?0:origin==1?int64_t(position):origin==2?int64_t(length):-1;
        if(base<0||offset < -base||offset > int64_t(length)-base)return -1;
        position=uint64_t(base+offset);return int64_t(position);
    }
    // Zero means EOF; -1 means an I/O error, never an empty successful read.
    int read(unsigned char* data,int count) {
        if(count<=0)return -1;if(position>=length)return 0;
        auto wanted=DWORD(std::min<uint64_t>(uint64_t(count),length-position));
        auto headers=L"Range: bytes="+std::to_wstring(position)+L"-"+std::to_wstring(position+wanted-1)+L"\r\n";
        auto handle=request(L"GET",headers,206);if(!handle)return -1;
        DWORD total=0,got=0;bool ok=true;
        while(total<wanted){if(!WinHttpReadData(handle,data+total,wanted-total,&got)||got==0){ok=false;break;}total+=got;}
        WinHttpCloseHandle(handle);if(!ok)return -1;position+=total;return int(total);
    }
    LoopbackReader()=default;
    LoopbackReader(const LoopbackReader&)=delete;
    LoopbackReader& operator=(const LoopbackReader&)=delete;
};
}
