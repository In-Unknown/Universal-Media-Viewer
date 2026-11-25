// SVG tiles are rasterized lazily at the requested scale, never obtained by
// enlarging an overview. A bounded virtual grid reuses the coherent GPU page
// protocol. The grid is an address space, not a 524288-square allocation.
#include <librsvg/rsvg.h>
#include <cairo.h>
#include <mupdf/fitz.h>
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
        gboolean hasW,hasH,hasBox;RsvgLength iw,ih;RsvgRectangle box;
        rsvg_handle_get_intrinsic_dimensions(document,&hasW,&iw,&hasH,&ih,&hasBox,&box);
        if(hasW&&hasH&&iw.unit==ih.unit){
            switch(iw.unit){
            case RSVG_UNIT_PX:displayUnit="CSS px";break;
            case RSVG_UNIT_IN:displayUnit="in";break;
            case RSVG_UNIT_CM:displayUnit="cm";break;
            case RSVG_UNIT_MM:displayUnit="mm";break;
            case RSVG_UNIT_PT:displayUnit="pt";break;
            case RSVG_UNIT_PC:displayUnit="pc";break;
            default:break;
            }
            if(!displayUnit.empty()){displayWidth=iw.length;displayHeight=ih.length;}
        }
        if(displayUnit.empty()&&rsvg_handle_get_intrinsic_size_in_pixels(document,&displayWidth,&displayHeight))
            displayUnit="CSS px";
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
// PDF-compatible Illustrator artboards use the same bounded virtual tile grid
// as SVG. MuPDF owns one page/context; concurrent tile requests serialize its
// drawing calls rather than sharing mutable page state across worker threads.
class IllustratorPdfReader final:public Reader {
    fz_context* context=nullptr;
    fz_document* document=nullptr;
    fz_page* page=nullptr;
    fz_rect bounds{};
    std::mutex renderMutex;
public:
    explicit IllustratorPdfReader(const fs::path& path){
        context=fz_new_context(nullptr,nullptr,128*1024*1024);
        require(context,"Cannot create Illustrator PDF renderer");
        fz_register_document_handlers(context);
        bool failed=false;
        fz_try(context){
            document=fz_open_document(context,utf8(path.wstring()).c_str());
            page=fz_load_page(context,document,0);
            bounds=fz_bound_page(context,page);
        }fz_catch(context){failed=true;}
        if(failed){if(page)fz_drop_page(context,page);if(document)fz_drop_document(context,document);fz_drop_context(context);throw std::runtime_error("Invalid Illustrator PDF artboard");}
        double pageWidth=bounds.x1-bounds.x0,pageHeight=bounds.y1-bounds.y0;
        if(!(std::isfinite(pageWidth)&&std::isfinite(pageHeight)&&pageWidth>0&&pageHeight>0&&pageWidth<100000&&pageHeight<100000)){
            fz_drop_page(context,page);fz_drop_document(context,document);fz_drop_context(context);
            throw std::runtime_error("Invalid Illustrator PDF dimensions");
        }
        // Preserve the former 144-DPI first-view geometry (PDF points are 72/in).
        logicalWidth=pageWidth*2.;logicalHeight=pageHeight*2.;
        displayWidth=pageWidth;displayHeight=pageHeight;displayUnit="pt";
        double factor=524288./std::max(logicalWidth,logicalHeight);
        w=std::max(1,int(std::ceil(logicalWidth*factor)));
        h=std::max(1,int(std::ceil(logicalHeight*factor)));
        hasAlpha=true;vector=true;
    }
    ~IllustratorPdfReader(){fz_drop_page(context,page);fz_drop_document(context,document);fz_drop_context(context);}
    void rows(int,int,std::vector<Pixel>&)override{throw std::runtime_error("Illustrator PDF requires region rendering");}
    void renderTile(int level,int tx,int ty,int edge,void* destination)override{
        std::lock_guard<std::mutex> lock(renderMutex);
        constexpr int pad=16;const int side=edge+2*pad;
        double step=std::ldexp(1.,level);
        double scale=double(w)/(bounds.x1-bounds.x0)/step;
        fz_matrix transform={float(scale),0,0,float(scale),
            float(pad-double(tx)*edge-bounds.x0*scale),
            float(pad-double(ty)*edge-bounds.y0*scale)};
        fz_pixmap* image=nullptr;fz_device* device=nullptr;bool failed=false;
        fz_try(context){
            image=fz_new_pixmap_with_bbox(context,fz_device_rgb(context),{0,0,side,side},nullptr,0);
            fz_clear_pixmap_with_value(context,image,255);
            device=fz_new_draw_device(context,fz_identity,image);
            fz_run_page(context,page,device,transform,nullptr);
            fz_close_device(context,device);
        }fz_always(context){fz_drop_device(context,device);}fz_catch(context){failed=true;}
        if(failed){fz_drop_pixmap(context,image);throw std::runtime_error("Illustrator PDF tile rendering failed");}
        require(fz_pixmap_components(context,image)==3,"Unexpected Illustrator PDF pixel layout");
        auto samples=fz_pixmap_samples(context,image);int stride=fz_pixmap_stride(context,image);
        auto out=static_cast<Pixel*>(destination);
        auto linear=[](float v){return v<=.04045f?v/12.92f:std::pow((v+.055f)/1.055f,2.4f);};
        for(int y=0;y<edge;++y)for(int x=0;x<edge;++x){
            if((double(tx)*edge+x)*step>=w||(double(ty)*edge+y)*step>=h){out[y*edge+x]={0,0,0,0};continue;}
            auto p=samples+(y+pad)*stride+(x+pad)*3;
            out[y*edge+x]={linear(p[0]/255.f),linear(p[1]/255.f),linear(p[2]/255.f),1};
        }
        fz_drop_pixmap(context,image);
    }
};
