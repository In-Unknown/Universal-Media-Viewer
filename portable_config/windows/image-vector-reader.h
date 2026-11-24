// SVG tiles are rasterized lazily at the requested scale, never obtained by
// enlarging an overview. A bounded virtual grid reuses the coherent GPU page
// protocol. The grid is an address space, not a 524288-square allocation.
#include <librsvg/rsvg.h>
#include <cairo.h>
class SvgReader final:public Reader {
    RsvgHandle* document=nullptr;
public:
    explicit SvgReader(const fs::path& path){
        wchar_t module[32768];auto length=GetModuleFileNameW(nullptr,module,32768);
        require(length&&length<32768,"Cannot locate vector runtime");
        auto config=fs::path(std::wstring(module,length)).parent_path()/L"fonts.conf";
        SetEnvironmentVariableW(L"FONTCONFIG_FILE",config.c_str());
        GError* error=nullptr;
        document=rsvg_handle_new_from_file(utf8(path.wstring()).c_str(),&error);
        if(error)g_error_free(error);
        require(document,"Invalid SVG content");
        if(!rsvg_handle_get_intrinsic_size_in_pixels(document,&logicalWidth,&logicalHeight)){
            gboolean hasW,hasH,hasBox;RsvgLength iw,ih;RsvgRectangle box;
            rsvg_handle_get_intrinsic_dimensions(document,&hasW,&iw,&hasH,&ih,&hasBox,&box);
            if(hasBox){logicalWidth=box.width;logicalHeight=box.height;}
        }
        if(!(std::isfinite(logicalWidth)&&std::isfinite(logicalHeight)&&logicalWidth>0&&logicalHeight>0)){
            g_object_unref(document);document=nullptr;throw std::runtime_error("SVG lacks valid dimensions");
        }
        // All device geometry remains within Cairo's representable coordinate
        // range. Zoom limits in the viewer never exceed one screen pixel per
        // finest virtual pixel. Keep tile coordinates <=2047 so they remain
        // exact even in the half-float MAIN transport, and stay well inside
        // Cairo's fixed-point device coordinate limit. No full raster is made.
        double factor=524288./std::max(logicalWidth,logicalHeight);
        w=std::max(1,int(std::ceil(logicalWidth*factor)));h=std::max(1,int(std::ceil(logicalHeight*factor)));
        hasAlpha=true;vector=true;
    }
    ~SvgReader(){if(document)g_object_unref(document);}
    void rows(int,int,std::vector<Pixel>&)override{throw std::runtime_error("SVG requires region rendering");}
    void renderTile(int level,int tx,int ty,int edge,void* destination)override{
        constexpr int pad=16;int side=edge+2*pad;
        auto surface=cairo_image_surface_create(CAIRO_FORMAT_ARGB32,side,side);
        auto cr=cairo_create(surface);
        cairo_translate(cr,pad-double(tx)*edge,pad-double(ty)*edge);
        double step=std::ldexp(1.,level);
        RsvgRectangle viewport{0,0,w/step,h/step};GError* error=nullptr;
        bool ok=rsvg_handle_render_document(document,cr,&viewport,&error);
        if(error)g_error_free(error);
        ok=ok&&cairo_status(cr)==CAIRO_STATUS_SUCCESS&&cairo_surface_status(surface)==CAIRO_STATUS_SUCCESS;
        cairo_destroy(cr);cairo_surface_flush(surface);
        if(!ok){cairo_surface_destroy(surface);throw std::runtime_error("SVG tile rendering failed");}
        auto data=cairo_image_surface_get_data(surface);int stride=cairo_image_surface_get_stride(surface);
        auto out=static_cast<Pixel*>(destination);
        auto linear=[](float v){return v<=.04045f?v/12.92f:std::pow((v+.055f)/1.055f,2.4f);};
        for(int y=0;y<edge;++y)for(int x=0;x<edge;++x){
            auto p=data+(y+pad)*stride+(x+pad)*4;float a=p[3]/255.f;
            out[y*edge+x]=a>0?Pixel{linear(p[2]/(255.f*a))*a,linear(p[1]/(255.f*a))*a,linear(p[0]/(255.f*a))*a,a}:Pixel{0,0,0,0};
        }
        cairo_surface_destroy(surface);
    }
};
