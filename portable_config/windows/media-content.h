#pragma once
#include <filesystem>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>
#include <stdexcept>
#include <cstdint>
namespace media_content {
inline bool cameraHint(const std::filesystem::path& directory,const std::filesystem::path& source){
    static const auto extensions=[&]{std::vector<std::wstring> result;std::ifstream f(directory/L"camera-raw-extensions.conf");std::string line;
        while(std::getline(f,line)){if(!line.empty()&&line.back()=='\r')line.pop_back();if(!line.empty()&&line[0]!='#')result.emplace_back(line.begin(),line.end());}return result;}();
    auto ext=source.extension().wstring();for(auto& c:ext)c=towlower(c);if(!ext.empty())ext.erase(0,1);
    for(const auto& x:extensions)if(x==ext)return true;
    return false;
}
// Weak legacy headers require dimension/layout checks before decoder selection.
inline std::string legacyRaster(const std::string& h){
    if(h.size()<16)return {};
    auto be=[&](size_t p){return unsigned((unsigned char)h[p])*256+unsigned((unsigned char)h[p+1]);};
    if(be(0)>=1&&be(0)<=3&&be(2)>=8&&be(2)<=779&&be(4)>0&&be(4)<=32&&be(6)>0&&be(6)<=8&&be(8)&&be(10)&&be(12)&&be(14))return "gem";
    if(be(0)&&be(2)&&(be(8)==8||be(8)==24))return "aliaspix";
    if(h.size()>=18){
        auto b=[&](size_t p){return unsigned((unsigned char)h[p]);};
        auto type=b(2),depth=b(16);
        if(b(1)==0&&be(3)==0&&be(5)==0&&b(7)==0&&(b(12)||b(13))&&(b(14)||b(15))&&!(b(17)&192)&&
           (((type==2||type==10)&&(depth==24||depth==32))||((type==3||type==11)&&depth==8)))return "targa";
    }
    return {};
}
inline bool svgRoot(const std::string& head){
    size_t pos=head.rfind("\xef\xbb\xbf",0)==0?3:0;
    for(;;){
        pos=head.find_first_not_of(" \t\r\n",pos);if(pos==std::string::npos)return false;
        const char* close=nullptr;
        if(head.compare(pos,2,"<?")==0)close="?>";
        else if(head.compare(pos,4,"<!--")==0)close="-->";
        else if(head.compare(pos,9,"<!DOCTYPE")==0)close=">";
        if(!close)break;
        pos=head.find(close,pos);if(pos==std::string::npos)return false;pos+=std::char_traits<char>::length(close);
    }
    return head.compare(pos,4,"<svg")==0&&pos+4<head.size()&&std::string(" \t\r\n>/").find(head[pos+4])!=std::string::npos;
}
inline bool dngHeader(const std::string& h){
    if(h.size()<8)return false;
    bool little=h[0]=='I'&&h[1]=='I',big=h[0]=='M'&&h[1]=='M';if(!little&&!big)return false;
    auto number=[&](size_t pos,int n)->uint32_t{uint32_t v=0;for(int i=0;i<n;++i)v|=uint32_t((unsigned char)h[pos+i])<<((little?i:n-1-i)*8);return v;};
    if(number(2,2)!=42)return false;
    size_t offset=number(4,4);
    if(offset>h.size()-2)return false;
    unsigned count=number(offset,2);
    for(unsigned i=0;i<count&&offset+2+12ULL*(i+1)<=h.size();++i){
        size_t p=offset+2+12*i;
        if(number(p,2)==50706&&number(p+2,2)==1&&number(p+4,4)==4&&h[p+8]==1)return true;
    }
    return false;
}
struct Content {std::string format,kind,label;};
struct Signature {Content content;std::vector<std::pair<size_t,std::string>> tests;};
inline std::vector<Signature> signatures(const std::filesystem::path& directory){
    std::ifstream file(directory/L"media-signatures.conf");std::vector<Signature> result;std::string line;
    while(std::getline(file,line)){
        if(line.empty()||line[0]=='#'||line=="\r")continue;
        if(line.back()=='\r')line.pop_back();
        std::istringstream fields(line);Signature s;std::string tests;
        if(!std::getline(fields,s.content.format,'|')||!std::getline(fields,s.content.kind,'|')||
           !std::getline(fields,s.content.label,'|')||!std::getline(fields,tests))throw std::runtime_error("Invalid media signature");
        std::istringstream parts(tests);std::string part;
        while(std::getline(parts,part,';')){
            auto colon=part.find(':');if(colon==std::string::npos)throw std::runtime_error("Invalid signature bytes");
            size_t offset=std::stoul(part.substr(0,colon));auto hex=part.substr(colon+1);std::string bytes;
            if(hex.empty()||hex.size()%2)throw std::runtime_error("Invalid signature bytes");
            for(size_t i=0;i<hex.size();i+=2)bytes+=char(std::stoul(hex.substr(i,2),nullptr,16));
            if(offset+bytes.size()>64)throw std::runtime_error("Unbounded media signature");
            s.tests.emplace_back(offset,bytes);
        }
        if(s.tests.empty())throw std::runtime_error("Empty media signature");
        result.push_back(std::move(s));
    }
    return result;
}
inline Content signature(const std::filesystem::path& directory,const std::string& head){
    // Each consumer runs from one installation; parse shared rules once.
    static const auto rules=signatures(directory);
    for(const auto& rule:rules){bool matches=true;
        for(const auto& test:rule.tests)if(test.first+test.second.size()>head.size()||head.compare(test.first,test.second.size(),test.second)) {matches=false;break;}
        if(matches)return rule.content;
    }
    return {};
}
inline Content probe(const std::filesystem::path& directory,const std::filesystem::path& source){
    std::ifstream file(source,std::ios::binary);char data[4096]{};file.read(data,sizeof(data));
    std::string head(data,size_t(file.gcount()));
    auto match=signature(directory,head);
    if(match.format=="tif"){
        if(dngHeader(head))return {"raw","image","DNG camera RAW"};
        if(cameraHint(directory,source))return {"raw","image","Camera RAW / TIFF"};
    }
    if(!match.format.empty())return match;
    if(svgRoot(head))return {"svg","image","SVG"};
    auto raster=legacyRaster(head);
    if(raster=="gem")return {"gem","image","GEM raster"};
    if(raster=="aliaspix")return {"pix","image","Alias PIX"};
    if(raster=="targa")return {"targa","image","TGA"};
    auto ext=source.extension().wstring();for(auto& c:ext)c=towlower(c);
    if(ext==L".ai"&&head.rfind("%PDF-",0)==0)return {"ai","image","Adobe Illustrator (PDF compatible)"};
    return {};
}
}
