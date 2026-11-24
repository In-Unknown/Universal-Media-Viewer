// Isolated legacy image decoder. File bytes win over extension hints. Output is
// a lossless TIFF with the original ICC profile, never an 8-bit JPEG preview.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <FreeImage.h>
#include <lcms2.h>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>
#include "media-content.h"
namespace fs=std::filesystem;
using Bitmap=std::unique_ptr<FIBITMAP,decltype(&FreeImage_Unload)>;
static void check(bool value,const char* message){if(!value)throw std::runtime_error(message);}
// SKA is the indexed bitmap layout implemented by CxImage, not skeletal animation.
// Validate exact storage before allocation: its short header alone is not a magic.
static Bitmap loadSka(const wchar_t* path){
    std::ifstream in(fs::path(path),std::ios::binary);unsigned char h[9]{};
    in.read(reinterpret_cast<char*>(h),9);
    unsigned w=h[0]|h[1]<<8, height=h[2]|h[3]<<8;
    if(in.gcount()!=9||h[4]!=3||h[5]||h[6]||h[7]||h[8]!=1||!w||!height||w>32767||height>32767)
        return Bitmap(nullptr,FreeImage_Unload);
    if(fs::file_size(path)!=9+768+uint64_t(w)*height)return Bitmap(nullptr,FreeImage_Unload);
    check(uint64_t(w)*height<=268435456,"SKA exceeds decoder pixel budget");
    Bitmap image(FreeImage_Allocate(w,height,8),FreeImage_Unload);check(bool(image),"Cannot allocate SKA pixels");
    auto palette=FreeImage_GetPalette(image.get());
    for(int i=0;i<256;++i){unsigned char rgb[3];in.read(reinterpret_cast<char*>(rgb),3);
        palette[i].rgbRed=rgb[0];palette[i].rgbGreen=rgb[1];palette[i].rgbBlue=rgb[2];}
    for(unsigned y=0;y<height;++y)in.read(reinterpret_cast<char*>(FreeImage_GetScanLine(image.get(),height-1-y)),w);
    check(bool(in),"Truncated SKA pixels");return image;
}
static FREE_IMAGE_FORMAT identify(const wchar_t* path){
    auto format=FreeImage_GetFileTypeU(path,0);
    if(format!=FIF_UNKNOWN)return format;
    // Headerless formats require a format hint. The decoder must still validate
    // the complete image; arbitrary renamed PNG/JPEG inputs were detected above.
    auto ext=fs::path(path).extension().wstring();for(auto& c:ext)c=towlower(c);
    if(ext==L".koa")return FIF_KOALA;
    if(ext==L".cut")return FIF_CUT;
    if(ext==L".wap"||ext==L".wbmp"||ext==L".wbm")return FIF_WBMP;
    return FIF_UNKNOWN;
}
int wmain(int argc,wchar_t** argv){
    FreeImage_Initialise(FALSE);
    // Library errors may contain private source paths; report fixed categories.
    FreeImage_SetOutputMessage([](FREE_IMAGE_FORMAT,const char*){});
    int result=0;
    try{
        check(argc==4,"Usage: image-codecs --decode source output.tif");
        check(std::wstring(argv[1])==L"--decode","Unknown operation");
        auto format=identify(argv[2]);
        auto ext=fs::path(argv[2]).extension().wstring();for(auto& c:ext)c=towlower(c);
        wchar_t module[32768];auto len=GetModuleFileNameW(nullptr,module,32768);
        check(len&&len<32768,"Cannot locate image runtime");
        bool rawHint=media_content::cameraHint(fs::path(std::wstring(module,len)).parent_path().parent_path(),argv[2]);
        // Some packaged FreeImage builds omit G3 and renumber later plugins.
        // Query runtime IDs: header FIF_RAW can otherwise resolve to WebP.
        const auto rawFormat=FreeImage_GetFIFFromFormat("RAW");
        int flags=0; // RAW_DEFAULT: full-resolution, demosaiced linear RGB48.
        Bitmap image(nullptr,FreeImage_Unload);
        if(format==FIF_TIFF||format==rawFormat||(rawHint&&format==FIF_UNKNOWN)){
            image.reset(FreeImage_LoadU(rawFormat,argv[2],RAW_DEFAULT));
            if(image)format=rawFormat;
        }
        bool ska=false;
        if(format==FIF_UNKNOWN){image=loadSka(argv[2]);ska=bool(image);}
        check(ska||(format!=FIF_UNKNOWN&&FreeImage_FIFSupportsReading(format)),"Unrecognized image encoding");
        if(!image)image.reset(FreeImage_LoadU(format,argv[2],flags));
        check(bool(image),"Image decoder rejected the source");
        if(format==rawFormat){
            // Never pass linear demosaiced samples to mpv as untagged sRGB.
            cmsCIExyY white={.3127,.3290,1};cmsCIExyYTRIPLE prim={ {.64,.33,1},{.30,.60,1},{.15,.06,1} };
            auto gamma=cmsBuildGamma(nullptr,1.);cmsToneCurve* curves[]={gamma,gamma,gamma};
            auto profile=cmsCreateRGBProfile(&white,&prim,curves);cmsFreeToneCurve(gamma);
            check(profile!=nullptr,"Cannot describe RAW working color space");
            cmsUInt32Number size=0;cmsSaveProfileToMem(profile,nullptr,&size);std::vector<char> data(size);
            cmsSaveProfileToMem(profile,data.data(),&size);cmsCloseProfile(profile);
            FreeImage_CreateICCProfile(image.get(),data.data(),size);
        }
        auto width=FreeImage_GetWidth(image.get()),height=FreeImage_GetHeight(image.get());
        check(width&&height,"Image has no pixels");
        auto type=FreeImage_GetImageType(image.get());
        check(FreeImage_FIFSupportsExportType(FIF_TIFF,type),"Decoded pixel type cannot be preserved");
        auto temporary=fs::path(argv[3]);temporary+=L".pending";
        check(FreeImage_SaveU(FIF_TIFF,image.get(),temporary.c_str(),TIFF_DEFLATE),"Cannot encode lossless output");
        check(MoveFileExW(temporary.c_str(),argv[3],MOVEFILE_REPLACE_EXISTING)!=0,"Cannot publish decoded image");
        printf("{\"format\":\"%s\",\"width\":%u,\"height\":%u,\"bits\":%u,\"icc_bytes\":%lu}\n",
            ska?"SKA":FreeImage_GetFormatFromFIF(format),width,height,FreeImage_GetBPP(image.get()),
            (unsigned long)FreeImage_GetICCProfile(image.get())->size);
    }catch(const std::exception& e){fprintf(stderr,"%s\n",e.what());result=1;}
    FreeImage_DeInitialise();return result;
}
