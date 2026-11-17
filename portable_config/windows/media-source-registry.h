#pragma once
// Shared declaration of adapters. Categories guide discovery, decoded tracks
// determine presentation; decoder ids select byte-source factories.
#include <filesystem>
#include <fstream>
#include <map>
#include <regex>
#include <stdexcept>
#include <string>
namespace media_source {
struct Adapter { std::string kind,decoder,label; };
inline std::map<std::string,Adapter> registry(const std::filesystem::path& directory) {
    std::ifstream file(directory/L"media-source-formats.conf");
    if(!file)throw std::runtime_error("Media adapter registry is missing");
    std::map<std::string,Adapter> result;std::string line;
    const std::regex record(R"(^\s*([A-Za-z0-9-]+)\s*=\s*(audio|video|image)\s*\|\s*([A-Za-z0-9_-]+)\s*\|\s*(\S(?:.*\S)?)\s*$)");
    while(std::getline(file,line)) {
        auto first=line.find_first_not_of(" \t\r");if(first==std::string::npos||line[first]=='#')continue;
        std::smatch match;
        if(!std::regex_match(line,match,record))throw std::runtime_error("Invalid media adapter registry entry");
        std::string ext=match[1];for(char& c:ext)if(c>='A'&&c<='Z')c+=32;
        if(!result.emplace(ext,Adapter{match[2],match[3],match[4]}).second)throw std::runtime_error("Duplicate media adapter extension");
    }
    return result;
}
inline std::string extension(const std::wstring& path) {
    auto ext=std::filesystem::path(path).extension().wstring();std::string result;
    for(size_t i=1;i<ext.size();++i){auto c=ext[i];if(c>127)return {};result+=char(c>='A'&&c<='Z'?c+32:c);}
    return result;
}
}
