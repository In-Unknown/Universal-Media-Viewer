#include "explorer-order.h"
#include "third-party/cjson/cJSON.h"
#include <iostream>
#include <algorithm>
#include <map>
#include <stdexcept>

struct FolderList {std::vector<std::wstring> files;std::wstring root;unsigned skipped=0,views=0;};
static FolderList collect(const std::wstring& input,bool recursive,bool parent){
    namespace fs=std::filesystem;
    FolderList result;
    auto root=fs::path(explorer_order::normalized(input)).parent_path();
    if(parent)root=root.parent_path();
    result.root=root.wstring();
    std::vector<fs::path> pending={root};
    size_t directories=0,characters=0;
    while(!pending.empty()){
        auto dir=pending.back();pending.pop_back();
        if(++directories>10000)throw std::runtime_error("Too many directories (limit 10000)");
        std::error_code ec;
        fs::directory_iterator iterator(dir,ec),end;
        if(ec){if(directories==1)throw std::runtime_error("Cannot read current directory");++result.skipped;continue;}
        std::vector<std::wstring> files,folders;
        for(;iterator!=end;iterator.increment(ec)){
            if(ec)break;
            const auto path=iterator->path().wstring();
            DWORD attributes=GetFileAttributesW(path.c_str());
            if(attributes==INVALID_FILE_ATTRIBUTES){++result.skipped;continue;}
            if(attributes&FILE_ATTRIBUTE_DIRECTORY){
                // Junctions/symlinks can escape the root or form cycles.
                if(recursive){
                    if(attributes&FILE_ATTRIBUTE_REPARSE_POINT)++result.skipped;
                    else {
                        if(directories+pending.size()+folders.size()>=10000)throw std::runtime_error("Too many directories (limit 10000)");
                        folders.push_back(path);
                    }
                }
            }else {
                characters+=path.size();
                if(result.files.size()+files.size()>=100000||characters>8*1024*1024)throw std::runtime_error("Directory list is too large");
                files.push_back(path);
            }
        }
        if(ec)throw std::runtime_error("Directory changed or became unreadable during enumeration");
        auto view=explorer_order::read(dir.wstring(),true);
        std::map<std::wstring,size_t> ranks;
        for(size_t i=0;i<view.files.size();++i){
            auto key=view.files[i];CharLowerBuffW(key.data(),static_cast<DWORD>(key.size()));ranks.emplace(key,i);
        }
        if(!ranks.empty())++result.views;
        auto compare=[&](const std::wstring& a,const std::wstring& b){
            auto ka=explorer_order::normalized(a),kb=explorer_order::normalized(b);
            CharLowerBuffW(ka.data(),static_cast<DWORD>(ka.size()));CharLowerBuffW(kb.data(),static_cast<DWORD>(kb.size()));
            auto ia=ranks.find(ka),ib=ranks.find(kb);
            if(ia!=ranks.end()||ib!=ranks.end())return ib==ranks.end()||(ia!=ranks.end()&&ia->second<ib->second);
            int n=StrCmpLogicalW(fs::path(a).filename().c_str(),fs::path(b).filename().c_str());
            return n?n<0:a<b;
        };
        std::sort(files.begin(),files.end(),compare);std::sort(folders.begin(),folders.end(),compare);
        for(auto& file:files){
            result.files.push_back(std::move(file));
        }
        // Stack reversal preserves sorted depth-first order, files before dirs.
        for(auto i=folders.rbegin();i!=folders.rend();++i)pending.emplace_back(*i);
    }
    return result;
}

static std::string utf8(const std::wstring& text){
    int n=WideCharToMultiByte(CP_UTF8,0,text.data(),static_cast<int>(text.size()),nullptr,0,nullptr,nullptr);
    std::string out(n,'\0');WideCharToMultiByte(CP_UTF8,0,text.data(),static_cast<int>(text.size()),out.data(),n,nullptr,nullptr);return out;
}
int wmain(int argc,wchar_t** argv){
    const bool parent=argc==3&&std::wstring(argv[1])==L"--tree-parent";
    const bool tree=parent||(argc==3&&std::wstring(argv[1])==L"--tree");
    const bool folder=argc==3&&std::wstring(argv[1])==L"--folder";
    if(argc!=2&&!tree&&!folder)return 2;
    HRESULT hr=CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED);
    if(FAILED(hr))return 3;
    int status=0;
    try{
        auto result=tree||folder?explorer_order::Result{}:explorer_order::read(argv[1]);
        auto listing=tree||folder?collect(argv[2],tree,parent):FolderList{};
        auto root=cJSON_CreateObject();auto files=cJSON_AddArrayToObject(root,"files");
        cJSON_AddStringToObject(root,"source",result.files.empty()?"unavailable":"explorer");
        cJSON_AddBoolToObject(root,"selected",result.selected);
        if(tree||folder){
            cJSON_AddStringToObject(root,"root",utf8(listing.root).c_str());
            cJSON_AddNumberToObject(root,"skipped",listing.skipped);
            cJSON_AddNumberToObject(root,"explorer_views",listing.views);
        }
        for(const auto& path:(tree||folder?listing.files:result.files))cJSON_AddItemToArray(files,cJSON_CreateString(utf8(path).c_str()));
        char* json=cJSON_PrintUnformatted(root);if(json){std::cout<<json<<'\n';cJSON_free(json);}else status=4;
        cJSON_Delete(root);
    }catch(const std::exception& e){std::cerr<<e.what()<<'\n';status=4;}catch(...){status=4;}
    CoUninitialize();return status;
}
