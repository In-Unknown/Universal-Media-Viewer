// Resolution-independent document rasterization: allocate only the requested
// viewport, never an entire zoomed page. Used by the vector transport worker.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <librsvg/rsvg.h>
#include <cairo.h>
#include <mupdf/fitz.h>
#include <cmath>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <stdexcept>
#include <string>
#include <vector>
static void check(bool b,const char* s){if(!b)throw std::runtime_error(s);}
static std::string utf8(const wchar_t* s){int n=WideCharToMultiByte(CP_UTF8,0,s,-1,nullptr,0,nullptr,nullptr);std::string out(n,0);WideCharToMultiByte(CP_UTF8,0,s,-1,out.data(),n,nullptr,nullptr);out.pop_back();return out;}
int wmain(int argc,wchar_t** argv){
    try{
        check(argc==3||argc==10,"Usage: vector-render --info source | --region source x y w h pixelsW pixelsH output.png");
        auto source=utf8(argv[2]);bool info=std::wstring(argv[1])==L"--info";
        check(info||std::wstring(argv[1])==L"--region","Invalid vector operation");
        double x=0,y=0,w=0,h=0;int pw=0,ph=0;
        if(!info){x=wcstod(argv[3],nullptr);y=wcstod(argv[4],nullptr);w=wcstod(argv[5],nullptr);h=wcstod(argv[6],nullptr);pw=_wtoi(argv[7]);ph=_wtoi(argv[8]);
            check(std::isfinite(x)&&std::isfinite(y)&&std::isfinite(w)&&std::isfinite(h)&&w>0&&h>0&&pw>0&&ph>0&&pw<=8192&&ph<=8192&&uint64_t(pw)*ph<=33554432,"Invalid vector viewport");}
        std::ifstream file(std::filesystem::path(argv[2]),std::ios::binary);char head[5]{};file.read(head,5);
        bool pdf=std::string(head,5)=="%PDF-";
        if(pdf){
            auto ctx=fz_new_context(nullptr,nullptr,128*1024*1024);check(ctx,"Cannot create PDF renderer");
            fz_register_document_handlers(ctx);fz_document* doc=nullptr;fz_page* page=nullptr;fz_pixmap* pix=nullptr;fz_device* device=nullptr;
            bool failed=false;double width=0,height=0;
            fz_try(ctx){
                doc=fz_open_document(ctx,source.c_str());page=fz_load_page(ctx,doc,0);auto bounds=fz_bound_page(ctx,page);
                width=bounds.x1-bounds.x0;height=bounds.y1-bounds.y0;
                if(!info){
                    fz_matrix transform={float(pw/w),0,0,float(ph/h),float(-(x+bounds.x0)*pw/w),float(-(y+bounds.y0)*ph/h)};
                    pix=fz_new_pixmap_with_bbox(ctx,fz_device_rgb(ctx),{0,0,pw,ph},nullptr,1);fz_clear_pixmap(ctx,pix);
                    device=fz_new_draw_device(ctx,fz_identity,pix);fz_run_page(ctx,page,device,transform,nullptr);fz_close_device(ctx,device);
                    auto output=utf8(argv[9]);fz_save_pixmap_as_png(ctx,pix,output.c_str());
                }
            }fz_always(ctx){fz_drop_device(ctx,device);fz_drop_pixmap(ctx,pix);fz_drop_page(ctx,page);fz_drop_document(ctx,doc);}
            fz_catch(ctx){failed=true;}
            fz_drop_context(ctx);check(!failed,"PDF renderer rejected document");
            if(info)printf("{\"width\":%.9g,\"height\":%.9g,\"vector\":true,\"page\":0}\n",width,height);
        }else{
            GError* error=nullptr;auto handle=rsvg_handle_new_from_file(source.c_str(),&error);
            if(error)g_error_free(error);check(handle,"SVG renderer rejected document");
            double width=0,height=0;
            if(!rsvg_handle_get_intrinsic_size_in_pixels(handle,&width,&height)){
                gboolean hasW,hasH,hasBox;RsvgLength iw,ih;RsvgRectangle box;
                rsvg_handle_get_intrinsic_dimensions(handle,&hasW,&iw,&hasH,&ih,&hasBox,&box);
                if(hasBox){width=box.width;height=box.height;}
            }
            if(!(width>0&&height>0)){g_object_unref(handle);throw std::runtime_error("SVG lacks a usable viewport");}
            if(info)printf("{\"width\":%.9g,\"height\":%.9g,\"vector\":true}\n",width,height);
            else{
                // Cairo's raster coordinates have a finite range. Do not return
                // a successful blank image when translations overflow it.
                check(std::abs(x*pw/w)<4000000&&std::abs(y*ph/h)<4000000&&width*pw/w<8000000&&height*ph/h<8000000,
                    "SVG viewport exceeds this renderer's coordinate precision");
                auto surface=cairo_image_surface_create(CAIRO_FORMAT_ARGB32,pw,ph);auto cr=cairo_create(surface);
                cairo_scale(cr,pw/w,ph/h);cairo_translate(cr,-x,-y);RsvgRectangle viewport={0,0,width,height};
                error=nullptr;bool ok=rsvg_handle_render_document(handle,cr,&viewport,&error);
                if(error)g_error_free(error);cairo_destroy(cr);
                auto output=utf8(argv[9]);auto status=ok?cairo_surface_write_to_png(surface,output.c_str()):CAIRO_STATUS_INVALID_FORMAT;
                cairo_surface_destroy(surface);g_object_unref(handle);check(status==CAIRO_STATUS_SUCCESS,"Cannot render SVG viewport");handle=nullptr;
            }
            if(handle)g_object_unref(handle);
        }
        return 0;
    }catch(const std::exception& e){fprintf(stderr,"%s\n",e.what());return 1;}
}
