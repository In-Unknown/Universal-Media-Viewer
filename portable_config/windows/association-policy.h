#pragma once
// Pure manifest/policy loading. No registry writes, processes or media decoding.
#include <filesystem>
#include <fstream>
#include <map>
#include <memory>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>
#include "third-party/cjson/cJSON.h"
namespace associations {
using Json=std::unique_ptr<cJSON,decltype(&cJSON_Delete)>;
inline Json readJson(const std::filesystem::path& path){
    std::ifstream file(path,std::ios::binary);if(!file)throw std::runtime_error("Cannot open association configuration");
    file.seekg(0,std::ios::end);auto size=file.tellg();if(size<0||size>1024*1024)throw std::runtime_error("Association configuration exceeds limit");file.seekg(0);
    std::string text((std::istreambuf_iterator<char>(file)),{});if(text.rfind("\xef\xbb\xbf",0)==0)text.erase(0,3);
    Json json(cJSON_Parse(text.c_str()),cJSON_Delete);if(!json||!cJSON_IsObject(json.get()))throw std::runtime_error("Invalid association JSON");return json;
}
inline std::wstring ascii(const char* s){if(!s)throw std::runtime_error("Missing association policy string");std::wstring out;for(;*s;++s){if(static_cast<unsigned char>(*s)>127)throw std::runtime_error("Association policy identifiers must be ASCII");out+=*s;}return out;}
inline std::wstring string(cJSON* json,const char* key){auto v=cJSON_GetObjectItemCaseSensitive(json,key);if(!cJSON_IsString(v))throw std::runtime_error("Missing association policy field");return ascii(v->valuestring);}
inline std::set<std::wstring> strings(cJSON* json,const char* key){auto array=cJSON_GetObjectItemCaseSensitive(json,key);if(!cJSON_IsArray(array))throw std::runtime_error("Missing association policy array");std::set<std::wstring> result;for(int i=0;i<cJSON_GetArraySize(array);++i){auto v=cJSON_GetArrayItem(array,i);if(!cJSON_IsString(v))throw std::runtime_error("Invalid association policy item");result.insert(ascii(v->valuestring));}return result;}
struct Policy {
    std::map<std::wstring,std::wstring> formats;
    std::set<std::wstring> accepted,nativeImages;
    std::wstring progId,icon,thumbnail,thumbnailInterface,nativeThumbnail,svgThumbnail,svgPath,iconProvider,openSelection;
    static Policy load(const std::filesystem::path& directory){
        auto formats=readJson(directory/L"media-formats.json"),rules=readJson(directory/L"shell-policy.json");Policy p;
        for(const auto& kind:{"image","video","audio"}){
            for(const auto& ext:strings(formats.get(),kind)){
                if(ext.empty()||ext.size()>16||ext.find_first_not_of(L"abcdefghijklmnopqrstuvwxyz0123456789-")!=std::wstring::npos)throw std::runtime_error("Invalid media extension");
                if(!p.formats.emplace(ext,ascii(kind)).second)throw std::runtime_error("Duplicate media extension");
            }
        }
        if(p.formats.empty())throw std::runtime_error("Empty media format manifest");
        p.progId=string(rules.get(),"progId");p.accepted=strings(rules.get(),"acceptedProgIds");p.nativeImages=strings(rules.get(),"nativeImageExtensions");
        p.icon=string(rules.get(),"iconHandler");p.thumbnail=string(rules.get(),"thumbnailHandler");p.thumbnailInterface=string(rules.get(),"thumbnailInterface");
        p.nativeThumbnail=string(rules.get(),"nativeImageThumbnailHandler");p.svgThumbnail=string(rules.get(),"svgThumbnailHandler");p.svgPath=string(rules.get(),"svgProviderPath");p.iconProvider=string(rules.get(),"iconProviderPath");p.openSelection=string(rules.get(),"openSelection");return p;
    }
    std::wstring thumbnailFor(const std::wstring& ext,const std::wstring& kind,const std::filesystem::path& directory)const{
        if(kind==L"image"&&nativeImages.count(ext))return nativeThumbnail;
        if(ext==L"svg"&&std::filesystem::exists(directory/svgPath))return svgThumbnail;
        return thumbnail;
    }
};
}
