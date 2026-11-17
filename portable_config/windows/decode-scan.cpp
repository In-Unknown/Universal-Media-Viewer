// Structured FFmpeg evidence, scanned out of process at low priority.
#define NOMINMAX
#include <windows.h>
#include <cstdio>
#include <string>
#include <cmath>
#include <map>
#include "media-source-reader.h"
extern "C" {
#include "ffmpeg-headers/libavformat/avformat.h"
#include "ffmpeg-headers/libavcodec/avcodec.h"
#include "ffmpeg-headers/libavutil/error.h"
#include "ffmpeg-headers/libavutil/mem.h"
}
struct API {
#define API_FN(name) decltype(&name) name;
    API_FN(avformat_version) API_FN(avcodec_version) API_FN(avutil_version)
    API_FN(avformat_open_input) API_FN(avformat_find_stream_info) API_FN(avformat_close_input)
    API_FN(avformat_alloc_context) API_FN(avio_alloc_context) API_FN(avio_context_free) API_FN(av_malloc) API_FN(av_free)
    API_FN(av_find_best_stream) API_FN(av_read_frame) API_FN(av_seek_frame)
    API_FN(avcodec_find_decoder) API_FN(avcodec_alloc_context3) API_FN(avcodec_parameters_to_context)
    API_FN(avcodec_open2) API_FN(avcodec_send_packet) API_FN(avcodec_receive_frame) API_FN(avcodec_free_context) API_FN(avcodec_flush_buffers)
    API_FN(av_frame_alloc) API_FN(av_frame_free) API_FN(av_frame_unref)
    API_FN(av_packet_alloc) API_FN(av_packet_free) API_FN(av_packet_unref) API_FN(av_log_set_level)
#undef API_FN
} api;
static std::wstring directory(){wchar_t b[32768];GetModuleFileNameW(NULL,b,32768);std::wstring s=b;return s.substr(0,s.find_last_of(L"\\/"));}
static std::string utf8(const wchar_t *w){int n=WideCharToMultiByte(CP_UTF8,0,w,-1,NULL,0,NULL,NULL);std::string s(n,0);WideCharToMultiByte(CP_UTF8,0,w,-1,s.data(),n,NULL,NULL);s.pop_back();return s;}
static bool load(){
    auto path=directory()+L"\\Icaros-3.3.6\\64-bit\\";
    HMODULE util=LoadLibraryExW((path+L"avutil-ics-60.dll").c_str(),NULL,LOAD_WITH_ALTERED_SEARCH_PATH);
    HMODULE codec=LoadLibraryExW((path+L"avcodec-ics-62.dll").c_str(),NULL,LOAD_WITH_ALTERED_SEARCH_PATH);
    HMODULE format=LoadLibraryExW((path+L"avformat-ics-62.dll").c_str(),NULL,LOAD_WITH_ALTERED_SEARCH_PATH);
    if(!util||!codec||!format)return false;
#define FN(lib,name) api.name=reinterpret_cast<decltype(api.name)>(GetProcAddress(lib,#name));if(!api.name)return false;
    FN(format,avformat_version) FN(codec,avcodec_version) FN(util,avutil_version)
    FN(format,avformat_open_input) FN(format,avformat_find_stream_info) FN(format,avformat_close_input)
    FN(format,avformat_alloc_context) FN(format,avio_alloc_context) FN(format,avio_context_free) FN(util,av_malloc) FN(util,av_free)
    FN(format,av_find_best_stream) FN(format,av_read_frame) FN(format,av_seek_frame)
    FN(codec,avcodec_find_decoder) FN(codec,avcodec_alloc_context3) FN(codec,avcodec_parameters_to_context)
    FN(codec,avcodec_open2) FN(codec,avcodec_send_packet) FN(codec,avcodec_receive_frame) FN(codec,avcodec_free_context) FN(codec,avcodec_flush_buffers)
    FN(util,av_frame_alloc) FN(util,av_frame_free) FN(util,av_frame_unref) FN(util,av_log_set_level)
    FN(codec,av_packet_alloc) FN(codec,av_packet_free) FN(codec,av_packet_unref)
#undef FN
    return (api.avcodec_version()>>16)==LIBAVCODEC_VERSION_MAJOR&&(api.avformat_version()>>16)==LIBAVFORMAT_VERSION_MAJOR&&(api.avutil_version()>>16)==LIBAVUTIL_VERSION_MAJOR;
}
struct DecoderInput {
    media_source::LoopbackReader reader;
    AVIOContext* io=nullptr;
    ~DecoderInput(){if(io){api.av_free(io->buffer);api.avio_context_free(&io);}}
    int open(AVFormatContext** format,const wchar_t* path){
        auto name=utf8(path);
        if(name.rfind("http://127.0.0.1:",0)!=0)return api.avformat_open_input(format,name.c_str(),nullptr,nullptr);
        if(!reader.open(path))return AVERROR(EIO);
        auto buffer=static_cast<unsigned char*>(api.av_malloc(65536));if(!buffer)return AVERROR(ENOMEM);
        io=api.avio_alloc_context(buffer,65536,0,&reader,
            [](void* opaque,uint8_t* data,int size)->int {int n=static_cast<media_source::LoopbackReader*>(opaque)->read(data,size);return n>0?n:n==0?AVERROR_EOF:AVERROR(EIO);},
            nullptr,[](void* opaque,int64_t offset,int whence)->int64_t {
                auto& source=*static_cast<media_source::LoopbackReader*>(opaque);
                if(whence&AVSEEK_SIZE)return source.size();
                auto n=source.seek(offset,whence&~AVSEEK_FORCE);return n<0?AVERROR(EINVAL):n;
            });
        if(!io){api.av_free(buffer);return AVERROR(ENOMEM);}
        *format=api.avformat_alloc_context();if(!*format)return AVERROR(ENOMEM);
        (*format)->pb=io;(*format)->flags|=AVFMT_FLAG_CUSTOM_IO;
        return api.avformat_open_input(format,nullptr,nullptr,nullptr);
    }
};
int wmain(int argc,wchar_t **argv){
    if(argc<3||argc>6)return 2;SetPriorityClass(GetCurrentProcess(),BELOW_NORMAL_PRIORITY_CLASS);
    const double start=argc>=5?fmax(0,wcstod(argv[3],nullptr)):0;
    const double limit=argc>=5?start+fmax(.1,wcstod(argv[4],nullptr)):HUGE_VAL;
    const double media_duration=argc==4?wcstod(argv[3],nullptr):argc==6?wcstod(argv[5],nullptr):0;
    FILE *out=_wfopen(argv[2],L"wb");if(!out)return 2;
    if(!load()){fprintf(out,"{\"type\":\"unavailable\",\"reason\":\"runtime ABI unavailable\"}\n");fclose(out);return 3;}
    api.av_log_set_level(AV_LOG_QUIET);
    AVFormatContext *format=nullptr;AVCodecContext *decoder=nullptr;AVPacket *packet=nullptr;AVFrame *frame=nullptr;
    DecoderInput input;
    int result=input.open(&format,argv[1]),index=-1;
    if(result>=0)result=api.avformat_find_stream_info(format,nullptr);
    if(result>=0)index=api.av_find_best_stream(format,AVMEDIA_TYPE_VIDEO,-1,-1,nullptr,0);
    if(index>=0){auto stream=format->streams[index];
        if(stream->disposition&AV_DISPOSITION_ATTACHED_PIC)index=-1;
        else {decoder=api.avcodec_alloc_context3(api.avcodec_find_decoder(stream->codecpar->codec_id));if(decoder){
            result=api.avcodec_parameters_to_context(decoder,stream->codecpar);
            decoder->thread_count=2;decoder->err_recognition=AV_EF_CRCCHECK|AV_EF_BITSTREAM|AV_EF_BUFFER|AV_EF_IGNORE_ERR;
            decoder->flags|=AV_CODEC_FLAG_OUTPUT_CORRUPT;
            if(result>=0)result=api.avcodec_open2(decoder,decoder->codec,nullptr);
        }}
    }
    if(index<0||!decoder||result<0){fprintf(out,"{\"type\":\"unavailable\",\"reason\":\"decoder could not open\",\"code\":%d}\n",result);result=4;}
    else {
        packet=api.av_packet_alloc();frame=api.av_frame_alloc();
        if(!packet||!frame){
            fprintf(out,"{\"type\":\"unavailable\",\"reason\":\"allocation failed\"}\n");
            if(packet)api.av_packet_free(&packet);if(frame)api.av_frame_free(&frame);
            api.avcodec_free_context(&decoder);api.avformat_close_input(&format);fclose(out);return 5;
        }
        auto stream=format->streams[index];
        double timebase=double(stream->time_base.num)/stream->time_base.den;
        double origin=format->start_time!=AV_NOPTS_VALUE?double(format->start_time)/AV_TIME_BASE:0;
        AVRational rate=stream->avg_frame_rate.num>0?stream->avg_frame_rate:stream->r_frame_rate;
        double step=rate.num>0?double(rate.den)/rate.num:1./30;
        if(start>0){
            int seek=api.av_seek_frame(format,index,int64_t((start+origin)/timebase),AVSEEK_FLAG_BACKWARD);
            if(seek<0){fprintf(out,"{\"type\":\"unavailable\",\"reason\":\"seek failed\"}\n");api.av_frame_free(&frame);api.av_packet_free(&packet);api.avcodec_free_context(&decoder);api.avformat_close_input(&format);fclose(out);return 6;}
            api.avcodec_flush_buffers(decoder);
        }
        bool reached=false,have_frame=false;
        double previous_end=start;bool previous_duration_known=false;
        std::map<int64_t,double> packet_durations;
        long long count=0,errors=0,unplaced=0;double frontier=start;ULONGLONG last=GetTickCount64();
        fprintf(out,"{\"type\":\"header\",\"version\":2,\"codec_major\":%d,\"timebase\":%.12g,\"origin\":%.9g,\"fps\":%.9g,\"duration\":%.9g}\n",LIBAVCODEC_VERSION_MAJOR,timebase,origin,1./step,double(format->duration)/AV_TIME_BASE);fflush(out);
        auto gap=[&](double first,double last){
            first=fmax(start,first);last=fmin(limit,last);
            if(last-first<.001)return;
            fprintf(out,"{\"type\":\"gap\",\"pts\":%.9f,\"duration\":%.9f,\"flags\":128,\"severity\":1}\n",first,last-first);errors++;
        };
        auto event=[&](const char *type,int64_t pts,double duration,int flags,int corrupt,double severity){
            if(pts==AV_NOPTS_VALUE){unplaced++;return;}
            if(pts*timebase-origin+duration<=start||pts*timebase-origin>=limit)return;
            fprintf(out,"{\"type\":\"%s\",\"pts\":%.9f,\"duration\":%.9f,\"flags\":%d,\"corrupt\":%d,\"severity\":%.4f}\n",type,pts*timebase-origin,duration,flags,corrupt,severity);errors++;
        };
        struct Pending {bool active=false;int64_t pts=AV_NOPTS_VALUE;double duration=0,severity=0;int flags=0,corrupt=0;} pending;
        auto flush=[&](int64_t next){if(!pending.active)return;
            double duration=pending.duration;
            if(duration<=0&&next!=AV_NOPTS_VALUE&&pending.pts!=AV_NOPTS_VALUE&&next>pending.pts)duration=(next-pending.pts)*timebase;
            event("frame",pending.pts,duration>0?duration:step,pending.flags,pending.corrupt,pending.severity);pending.active=false;
        };
        auto receive=[&](){int ret;while((ret=api.avcodec_receive_frame(decoder,frame))>=0){
            int flags=frame->decode_error_flags,corrupt=(frame->flags&AV_FRAME_FLAG_CORRUPT)!=0;
            int64_t pts=frame->best_effort_timestamp;
            auto pd=packet_durations.find(pts);
            bool duration_known=frame->duration>0||pd!=packet_durations.end();
            double duration=frame->duration>0?frame->duration*timebase:pd!=packet_durations.end()?pd->second:step;
            if(pd!=packet_durations.end())packet_durations.erase(pd);
            double seconds=pts==AV_NOPTS_VALUE?start:pts*timebase-origin;
            if(seconds>=limit){reached=true;api.av_frame_unref(frame);continue;}
            if(seconds+duration<=start){
                if(pts!=AV_NOPTS_VALUE){previous_end=seconds+duration;previous_duration_known=duration_known;have_frame=true;}
                api.av_frame_unref(frame);continue;
            }
            flush(pts);
            // Decode success at two endpoints is not evidence for the interval
            // between them. Honor explicit frame durations, including VFR holds.
            if(pts!=AV_NOPTS_VALUE){
                if(!have_frame&&start==0&&seconds>fmax(.002,step*.5))gap(0,seconds);
                else if(have_frame&&previous_duration_known&&seconds-previous_end>fmax(.002,step*.5))gap(previous_end,seconds);
                previous_end=seconds+duration;previous_duration_known=duration_known;have_frame=true;
            }
            if(pts!=AV_NOPTS_VALUE)frontier=fmax(frontier,pts*timebase-origin+duration);
            double severity=0;
            if(flags&FF_DECODE_ERROR_INVALID_BITSTREAM)severity=.25;
            if(flags&FF_DECODE_ERROR_CONCEALMENT_ACTIVE)severity=fmax(severity,.50);
            if(flags&FF_DECODE_ERROR_DECODE_SLICES)severity=fmax(severity,.70);
            if(flags&FF_DECODE_ERROR_MISSING_REFERENCE)severity=fmax(severity,.85);
            if(corrupt)severity=fmax(severity,.70);
            if(severity>0)pending={true,pts,frame->duration>0?frame->duration*timebase:0,severity,flags,corrupt};
            count++;api.av_frame_unref(frame);
            if(GetTickCount64()-last>150){fprintf(out,"{\"type\":\"progress\",\"from\":%.9f,\"until\":%.9f,\"frames\":%lld}\n",start,fmin(frontier,limit),count);fflush(out);last=GetTickCount64();}
        }return ret;};
        int read=0;
        while(!reached&&(read=api.av_read_frame(format,packet))>=0){
            if(packet->stream_index==index){
                int64_t pts=packet->pts!=AV_NOPTS_VALUE?packet->pts:packet->dts;
                double duration=packet->duration>0?packet->duration*timebase:step;
                if(pts!=AV_NOPTS_VALUE&&packet->duration>0){
                    packet_durations[pts]=duration;
                    while(packet_durations.size()>512)packet_durations.erase(packet_durations.begin());
                }
                if(packet->flags&AV_PKT_FLAG_CORRUPT)event("packet",pts,duration,packet->flags,1,.35);
                int sent=api.avcodec_send_packet(decoder,packet);
                if(sent==AVERROR(EAGAIN)){receive();sent=api.avcodec_send_packet(decoder,packet);}
                if(sent==AVERROR_INVALIDDATA)event("decode-failure",pts,duration,0,1,1);
                int got=receive();
                if(got==AVERROR_INVALIDDATA)event("decode-failure",pts,duration,0,1,1);
            }
            api.av_packet_unref(packet);
        }
        api.avcodec_send_packet(decoder,nullptr);receive();flush(AV_NOPTS_VALUE);
        if(!reached&&read==AVERROR_EOF&&!have_frame&&errors>0){
            double end=media_duration>0?media_duration:double(format->duration)/AV_TIME_BASE;
            if(end>start){gap(start,end);frontier=fmin(end,limit);}
        }
        if(!reached&&read==AVERROR_EOF&&(format->duration>0||media_duration>0)&&have_frame){
            double end=media_duration>0?media_duration:double(format->duration)/AV_TIME_BASE;
            if(end-frontier>fmax(.002,step*.5))gap(frontier,end);
            frontier=fmax(frontier,end);
        }
        fprintf(out,"{\"type\":\"complete\",\"from\":%.9f,\"until\":%.9f,\"frames\":%lld,\"errors\":%lld,\"unplaced\":%lld,\"read_error\":%d}\n",start,fmin(frontier,limit),count,errors,unplaced,reached||read==AVERROR_EOF?0:read);
        result=0;
    }
    if(frame)api.av_frame_free(&frame);if(packet)api.av_packet_free(&packet);if(decoder)api.avcodec_free_context(&decoder);if(format)api.avformat_close_input(&format);
    fclose(out);return result;
}
