// Document-to-image adapter. Invoked inside the byte service's bounded job.
// No shell, no network, no default-app changes; only page zero is displayed.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <filesystem>
#include <fstream>
#include <string>
#include <vector>
#include <stdexcept>
#include <cstdio>
#include <cmath>
#include "media-content.h"
namespace fs=std::filesystem;
static void check(bool b,const char* s){if(!b)throw std::runtime_error(s);}
static void validatePictor(const fs::path& path,const std::string& h){
    check(h.size()>=11,"Short Pictor header");
    auto le=[&](size_t p){return unsigned((unsigned char)h[p])+unsigned((unsigned char)h[p+1])*256;};
    uint64_t width=le(2),height=le(4),size=fs::file_size(path);
    unsigned layout=(unsigned char)h[10],bits=(layout&15)*((layout>>4)+1);
    check(width&&height&&bits&&bits<=32,"Invalid Pictor dimensions");
    std::ifstream in(path,std::ios::binary);in.seekg(11);
    auto byte=[&](){int v=in.get();check(v!=EOF,"Truncated Pictor payload");return unsigned(v);};
    auto word=[&](){auto a=byte();return a+256*byte();};
    if(in.peek()==255||bits==1||bits==4||bits==8){word();word();auto n=word();check(uint64_t(in.tellg())+n+2<=size,"Truncated Pictor palette");in.seekg(n,std::ios::cur);}
    if(!word()){check(uint64_t(in.tellg())+width*height<=size,"Truncated Pictor pixels");return;}
    bool block=false;
    while(uint64_t(in.tellg())<size){
        uint64_t start=uint64_t(in.tellg());auto n=word();
        check(n>=6&&start+n<=size,"Invalid Pictor block");word();auto marker=byte();
        while(uint64_t(in.tellg())<start+n){if(byte()==marker){if(!byte())word();byte();}check(uint64_t(in.tellg())<=start+n,"Truncated Pictor run");}
        block=true;
    }
    check(block,"Missing Pictor blocks");
}
static void validateAlias(const fs::path& path,const std::string& h){
    check(h.size()>=10,"Short Alias header");
    auto be=[&](size_t p){return unsigned((unsigned char)h[p])*256+unsigned((unsigned char)h[p+1]);};
    unsigned width=be(0),height=be(2),bits=be(8);
    check(width&&height&&(bits==8||bits==24),"Invalid Alias layout");
    std::ifstream in(path,std::ios::binary);in.seekg(10);
    for(unsigned y=0;y<height;++y){unsigned x=0;while(x<width){
        int n=in.get();check(n>0&&unsigned(n)<=width-x,"Invalid Alias run");
        for(unsigned i=0;i<bits/8;++i)check(in.get()!=EOF,"Truncated Alias pixel");
        x+=n;
    }}
}
// FFmpeg's GEM reader accepts premature EOF as a partial frame. Validate
// the packet stream without allocating the expanded image before invoking it.
static void validateGem(const fs::path& path,const std::string& h){
    auto be=[&](size_t p){check(p+2<=h.size(),"Short GEM header");return unsigned((unsigned char)h[p])*256+unsigned((unsigned char)h[p+1]);};
    unsigned words=be(2),planes=be(4),pattern=be(6),width=be(12),height=be(14),scalar=1;
    uint64_t row=(width+7)/8;
    bool ximg=h.size()>=20&&h.compare(16,4,"XIMG")==0;
    if(words==9){check(be(16)==3,"Invalid GEM scalar");scalar=3;planes=24;}
    if(planes>=16){
        unsigned bytes=planes/8;
        row=uint64_t(width)*bytes;
        if(ximg&&planes==16)row=uint64_t((width+7)/8)*8*bytes;
        if(ximg&&planes==24)row=uint64_t((width+15)/16)*16*bytes;
        planes=1;
    }
    check(row&&planes&&pattern&&pattern<=8,"Invalid GEM layout");
    std::ifstream in(path,std::ios::binary);in.seekg(uint64_t(words)*2);
    auto byte=[&](){int v=in.get();check(v!=EOF,"Truncated GEM payload");return unsigned(v);};
    unsigned y=0,plane=0,dup=1;uint64_t x=0;
    auto advance=[&](uint64_t count){while(count){auto n=std::min(count,row-x);x+=n;count-=n;if(x==row){x=0;if(++plane==planes){plane=0;check(dup<=height-y,"Invalid GEM row repetition");y+=dup;dup=1;}check(y<height||count==0,"Excess GEM packet");}}};
    while(y<height){
        unsigned op=byte();uint64_t count;
        if(op==128){count=byte();if(!count)count=256;count*=scalar;for(uint64_t i=0;i<count;++i)byte();advance(count);}
        else if(op){count=(op&127)*scalar;advance(count);}
        else {count=byte();if(count){for(unsigned i=0;i<pattern;++i)byte();advance(count*scalar*pattern);}
            else {count=byte();if(count==255){dup=byte();if(!dup)dup=256;}else advance(count+1);}}
    }
}
static std::wstring quote(const std::wstring& s){
    std::wstring out=L"\"";size_t n=0;
    for(auto c:s){if(c==L'\\'){++n;continue;}out.append(c==L'"'?n*2+1:n,L'\\');n=0;out+=c;}
    out.append(n*2,L'\\');return out+L"\"";
}
static void run(const fs::path& exe,const std::vector<std::wstring>& args){
    std::wstring cmd=quote(exe.wstring());for(auto& s:args)cmd+=L" "+quote(s);
    STARTUPINFOW si{};si.cb=sizeof(si);PROCESS_INFORMATION pi{};
    // Never propagate renderer diagnostics that may disclose a source path.
    SECURITY_ATTRIBUTES sa{sizeof(sa),nullptr,TRUE};HANDLE sink=CreateFileW(L"NUL",GENERIC_READ|GENERIC_WRITE,FILE_SHARE_READ|FILE_SHARE_WRITE,&sa,OPEN_EXISTING,0,nullptr);
    si.dwFlags=STARTF_USESTDHANDLES;si.hStdInput=si.hStdOutput=si.hStdError=sink;
    bool ok=CreateProcessW(exe.c_str(),cmd.data(),nullptr,nullptr,TRUE,CREATE_NO_WINDOW,nullptr,exe.parent_path().c_str(),&si,&pi);
    CloseHandle(sink);check(ok,"Document renderer unavailable");CloseHandle(pi.hThread);
    DWORD wait=WaitForSingleObject(pi.hProcess,50000),code=1;
    if(wait==WAIT_OBJECT_0)GetExitCodeProcess(pi.hProcess,&code);else TerminateProcess(pi.hProcess,1);
    CloseHandle(pi.hProcess);check(wait==WAIT_OBJECT_0&&code==0,"Document renderer rejected source");
}
int wmain(int argc,wchar_t** argv){
    fs::path staging;
    try{
        check(argc==4&&std::wstring(argv[1])==L"--decode","Invalid document request");
        wchar_t module[32768];auto len=GetModuleFileNameW(nullptr,module,32768);check(len&&len<32768,"Cannot locate document runtime");
        auto dir=fs::path(std::wstring(module,len)).parent_path();
        std::ifstream file(fs::path(argv[2]),std::ios::binary);char head[4096]{};file.read(head,4096);std::string h(head,size_t(file.gcount()));
        auto ext=fs::path(argv[2]).extension().wstring();for(auto& c:ext)c=towlower(c);
        std::wstring format;
        if(h.rfind("%PDF-",0)==0)format=L"PDF";
        else if(h.rfind("%!PS-",0)==0||h.rfind(std::string("\xc5\xd0\xd3\xc6",4),0)==0)format=L"EPS";
        else if(h.rfind(std::string("\xd7\xcd\xc6\x9a",4),0)==0||h.rfind(std::string("\x01\x00\x09\x00\x00\x03",6),0)==0||h.rfind(std::string("\x02\x00\x09\x00\x00\x03",6),0)==0)format=L"WMF";
        else if(media_content::svgRoot(h))format=L"SVG";
        else if(h.rfind("SIMPLE  =                    T",0)==0)format=L"fits";
        else if(h.size()>=12&&h.compare(0,4,"FORM")==0&&(h.compare(8,4,"ILBM")==0||h.compare(8,4,"PBM ")==0))format=L"iff";
        else if(h.rfind(std::string("\0\0\0\x12\0\0\0\x08\0\0\0\x02\0\0\0\x02",16),0)==0)format=L"brender_pix";
        else if(h.rfind(std::string("\x34\x12",2),0)==0)format=L"pictor";
        else if(media_content::legacyRaster(h)=="gem")format=L"gem";
        else if(media_content::legacyRaster(h)=="aliaspix")format=L"alias_pix";
        else if(ext==L".g3")format=L"G3";
        check(!format.empty(),"Unrecognized document encoding");
        if(format==L"gem")validateGem(fs::path(argv[2]),h);
        if(format==L"alias_pix")validateAlias(fs::path(argv[2]),h);
        if(format==L"pictor")validatePictor(fs::path(argv[2]),h);
        staging=fs::path(argv[3]);staging+=L".work";check(fs::create_directory(staging),"Cannot reserve document workspace");
        // A fixed local basename also prevents ImageMagick filename expressions
        // in legitimate source names from selecting another file or frame.
        auto source=staging/L"source";fs::copy_file(argv[2],source);
        auto output=staging/L"output.tif";
        auto magick=dir/L"magick.exe";
        SetEnvironmentVariableW(L"MAGICK_CONFIGURE_PATH",(dir/L"config").c_str());
        SetEnvironmentVariableW(L"MAGICK_HOME",dir.c_str());
        SetEnvironmentVariableW(L"MAGICK_TEMPORARY_PATH",staging.c_str());
        SetEnvironmentVariableW(L"MAGICK_GHOSTSCRIPT_PATH",dir.c_str());
        SetEnvironmentVariableW(L"MAGICK_CODER_MODULE_PATH",(dir/L"coders").c_str());
        auto gsLib=(dir/L"ghostscript"/L"Resource"/L"Init").wstring()+L";"+(dir/L"ghostscript"/L"lib").wstring()+L";"+(dir/L"ghostscript"/L"Resource"/L"Font").wstring();
        SetEnvironmentVariableW(L"GS_LIB",gsLib.c_str());
        if(format==L"PDF"||format==L"EPS"){
            run(dir/L"gswin64c.exe",{L"-dSAFER",L"-dBATCH",L"-dNOPAUSE",L"-dQUIET",L"-dFirstPage=1",L"-dLastPage=1",L"-dEPSCrop",L"-sDEVICE=tiff48nc",L"-r144",L"-sOutputFile="+output.wstring(),L"-f",source.wstring()});
        }else if(format==L"SVG"){
            auto png=staging/L"page.png";
            run(dir.parent_path()/L"resvg-0.50"/L"resvg.exe",{L"--width",L"4096",L"--height",L"4096",source.wstring(),png.wstring()});
            run(magick,{png.wstring(),L"-compress",L"Zip",output.wstring()});
        }else if(format==L"gem"||format==L"pictor"||format==L"alias_pix"||format==L"brender_pix"||format==L"iff"||format==L"fits"){
            // These historical names are ambiguous. Force a codec only after
            // the content header selected it; the decoder validates payloads.
            auto ffmpeg=dir.parent_path()/L"ffmpeg"/L"bin"/L"ffmpeg.exe";
            auto png=staging/L"page.png";
            std::wstring codec=format,demuxer=L"image2";
            if(format==L"gem")demuxer=L"gem_pipe";
            if(format==L"pictor")demuxer=L"pictor_pipe";
            if(format==L"iff")demuxer=L"iff";
            if(format==L"fits")demuxer=L"fits";
            run(ffmpeg,{L"-v",L"error",L"-xerror",L"-nostdin",L"-threads",L"2",L"-f",demuxer,L"-c:v",codec,L"-i",source.wstring(),L"-frames:v",L"1",L"-c:v",L"png",L"-pix_fmt",format==L"fits"?L"rgba64be":L"rgba",L"-update",L"1",png.wstring()});
            run(magick,{png.wstring(),L"-compress",L"Zip",output.wstring()});
        }else{
            std::vector<std::wstring> args={L"-regard-warnings",L"-limit",L"memory",L"256MiB",L"-limit",L"map",L"512MiB",L"-limit",L"disk",L"1GiB",L"-density",L"144"};
            if(format==L"WMF"&&h.size()>=22&&h.rfind(std::string("\xd7\xcd\xc6\x9a",4),0)==0){
                auto u16=[&](size_t i){return unsigned((unsigned char)h[i])|(unsigned((unsigned char)h[i+1])<<8);};
                unsigned checksum=0;for(int i=0;i<20;i+=2)checksum^=u16(i);
                check(checksum==u16(20)&&u16(14)>0,"Invalid placeable metafile header");
                int width=int(int16_t(u16(10)))-int(int16_t(u16(6)));
                int height=int(int16_t(u16(12)))-int(int16_t(u16(8)));
                check(width>0&&height>0,"Invalid metafile bounds");
                double scale=std::min(144./u16(14),8192./std::max(width,height));
                args.push_back(L"-size");args.push_back(std::to_wstring(std::max(1,int(std::ceil(width*scale))))+L"x"+std::to_wstring(std::max(1,int(std::ceil(height*scale)))));
            }
            if(format==L"G3"){args.push_back(L"-size");args.push_back(L"1728x0");}
            args.push_back(format+L":"+source.wstring()+L"[0]");
            args.insert(args.end(),{L"-compress",L"Zip",output.wstring()});run(magick,args);
        }
        check(fs::exists(output)&&fs::file_size(output)>0,"Renderer produced no image");
        check(MoveFileExW(output.c_str(),argv[3],MOVEFILE_REPLACE_EXISTING)!=0,"Cannot publish document image");
        // The published TIFF is already complete. Windows may still hold a
        // renderer scratch file briefly; cleanup must not turn success into a
        // decoder failure and make mpv advance to another playlist entry.
        std::error_code cleanupError;fs::remove_all(staging,cleanupError);return 0;
    }catch(const std::exception&){if(!staging.empty()){std::error_code ec;fs::remove_all(staging,ec);}fprintf(stderr,"Document encoding unsupported or rendering failed\n");return 1;}
}
