#pragma once
#include "media-content.h"
#include <cstring>

// Identify a provisional Shell icon from source bytes. Ambiguous formats go
// to the existing stream probe in the worker. Never decode in Explorer.
namespace shell_media {
inline uint32_t be32(const unsigned char *p){
    return (uint32_t(p[0])<<24)|(uint32_t(p[1])<<16)|(uint32_t(p[2])<<8)|p[3];
}

// Only visit box headers on the moov/trak/mdia path. This works with moov at
// either end and skips the entire media payload, even for a multi-GB file.
inline std::wstring movieTracks(const std::filesystem::path& path){
    std::ifstream input(path,std::ios::binary|std::ios::ate);
    auto length=input.tellg();
    if(length<=0)return {};
    unsigned remaining=96;
    bool audio=false,video=false;
    const char* parents[]={"moov","trak","mdia"};
    auto visit=[&](auto& self,uint64_t pos,uint64_t end,unsigned depth)->bool {
        unsigned char h[16];
        while(pos<end && !video){
            if(remaining==0 || end-pos<8)return false;
            --remaining;
            input.seekg(pos);
            if(!input.read(reinterpret_cast<char*>(h),8))return false;
            uint64_t size=be32(h);
            bool descend=depth<3 && std::memcmp(h+4,parents[depth],4)==0;
            bool handler=depth==3 && std::memcmp(h+4,"hdlr",4)==0;
            unsigned header=8;
            if(size==1){
                if(end-pos<16 || !input.read(reinterpret_cast<char*>(h),8))return false;
                size=(uint64_t(be32(h))<<32)|be32(h+4);
                header=16;
            }else if(size==0)size=end-pos;
            if(size<header || size>end-pos)return false;
            if(descend && !self(self,pos+header,pos+size,depth+1))return false;
            if(handler){
                if(size-header<12 || !input.read(reinterpret_cast<char*>(h),12))return false;
                video=std::memcmp(h+8,"vide",4)==0;
                audio|=std::memcmp(h+8,"soun",4)==0;
            }
            pos+=size;
        }
        return true;
    };
    if(!visit(visit,0,static_cast<uint64_t>(length),0))return {};
    return video?L"video":audio?L"audio":L"";
}

inline std::wstring category(const std::filesystem::path& base,const std::filesystem::path& file,const std::string& h){
    auto match=media_content::signature(base,h);
    // A two-letter BMP prefix alone also matches ordinary source text.
    if(match.format=="bmp" && (h.size()<26 || h[6] || h[7] || h[8] || h[9]))return {};
    if(match.kind=="image" || media_content::svgRoot(h))return L"image";
    if(match.kind=="audio")return L"audio";
    if(match.format=="avi"){
        // The stream header contains the actual RIFF stream type.
        if(h.find("strh\x38\0\0\0vids",0,12)!=std::string::npos)return L"video";
        return {};
    }
    if(h.size()>=16 && h.compare(4,4,"ftyp")==0)return movieTracks(file);
    size_t frame=0;
    if(h.size()>=10 && h.compare(0,3,"ID3")==0){
        if((unsigned char)h[3]<2 || (unsigned char)h[3]>4)return {};
        for(unsigned i=6;i<10;++i){
            if((unsigned char)h[i]>=128)return {};
            frame=frame*128+(unsigned char)h[i];
        }
        frame+=10;
    }
    unsigned char bytes[4]{};
    if(frame+4<=h.size())std::memcpy(bytes,h.data()+frame,4);
    else if(frame){
        std::ifstream input(file,std::ios::binary);
        if(!input.seekg(frame).read(reinterpret_cast<char*>(bytes),4))return {};
    }
    if(bytes[0]==0xff && (bytes[1]&0xe0)==0xe0 && (bytes[1]&0x18)!=8 &&
       (bytes[1]&6)!=0 && (bytes[2]>>4)!=15 && (bytes[2]&12)!=12)return L"audio";
    return {};
}
}
