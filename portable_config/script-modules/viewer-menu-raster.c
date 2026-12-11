/* Rasterize the menu's original ASS events using the player's libass DLL.
 * Coordinates and output are physical pixels. The caller owns the BGRA DIB.
 */
#include <ass/ass.h>
#include <stdint.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <emmintrin.h>

typedef struct {
    ASS_Library *library;
    ASS_Renderer *renderer;
    ASS_Track *track;
    int width, height;
    float output_color[256];
    float *accum;
    size_t capacity;
} MenuRaster;

__declspec(dllexport) void menu_raster_free(MenuRaster *r)
{
    if (!r) return;
    if (r->track) ass_free_track(r->track);
    if (r->renderer) ass_renderer_done(r->renderer);
    if (r->library) ass_library_done(r->library);
    free(r->accum);
    free(r);
}

/* libass colors are sRGB. Match the VO's SDR output transfer before
 * premultiplication; Windows blends the layered DIB in output code values. */
static void set_transfer(MenuRaster *r, double gamma, double black)
{
    double offset=pow(black,1.0/2.4);
    for (int i=0; i<256; ++i) {
        double srgb=i/255.0;
        double linear=srgb<=0.04045 ? srgb/12.92 : pow((srgb+0.055)/1.055,2.4);
        if (black>0) {
            double light=black+(1-black)*linear;
            r->output_color[i]=255*(pow(light,1.0/2.4)-offset)/(1-offset);
        } else {
            r->output_color[i]=gamma>0 ? 255*pow(linear,1/gamma) : i;
        }
    }
}

__declspec(dllexport) MenuRaster *menu_raster_create(void)
{
    MenuRaster *r = calloc(1, sizeof(*r));
    if (!r) return NULL;
    r->library = ass_library_init();
    if (r->library) r->renderer = ass_renderer_init(r->library);
    if (!r->renderer) {
        menu_raster_free(r);
        return NULL;
    }
    ass_set_fonts(r->renderer, NULL, "sans-serif", ASS_FONTPROVIDER_AUTODETECT, NULL, 1);
    ass_set_pixel_aspect(r->renderer, 1);
    set_transfer(r,0,0);
    return r;
}

static int set_geometry(MenuRaster *r, int w, int h)
{
    if (r->track && w == r->width && h == r->height) return 1;
    char header[1024];
    int length = snprintf(header, sizeof(header),
        "[Script Info]\nScriptType: v4.00+\nPlayResX: %d\nPlayResY: %d\n"
        "WrapStyle: 1\nKerning: yes\nScaledBorderAndShadow: yes\n"
        "[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, "
        "OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, "
        "Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\n"
        "Style: OSD,sans-serif,30,&H00FFFFFF,&H00FFFFFF,&H00000000,&H50000000,"
        "0,0,0,0,100,100,0,0,1,0,0,7,0,0,0,-1\n[Events]\n", w, h);
    ASS_Track *track = ass_read_memory(r->library, header, length, NULL);
    if (!track) return 0;
    if (r->track) ass_free_track(r->track);
    r->track = track;
    r->width = w;
    r->height = h;
    ass_set_frame_size(r->renderer, w, h);
    return 1;
}

static int raster_region(MenuRaster *r,int w,int h,int left,int top,int width,int height,
                                           const char *events, uint8_t *bgra)
{
    if (!r || !events || !bgra || w < 1 || h < 1 || !set_geometry(r,w,h)) return 0;
    ASS_Track *track = r->track;
    ass_flush_events(track);
    while (*events) {
        size_t len = strcspn(events, "\n");
        if (len) {
            int n = ass_alloc_event(track);
            if (n < 0) return 0;
            ASS_Event *event = &track->events[n];
            event->Text = malloc(len+1);
            if (!event->Text) return 0;
            memcpy(event->Text, events, len);
            event->Text[len] = 0;
            event->Duration = 100;
            event->Style = track->n_styles-1;
            event->ReadOrder = n;
        }
        events += len;
        if (*events) ++events;
    }
    size_t channels=(size_t)width*height*4;
    if (channels>r->capacity) {
        float *storage=realloc(r->accum,channels*sizeof(*storage));
        if (!storage) return 0;
        r->accum=storage;
        r->capacity=channels;
    }
    memset(r->accum,0,channels*sizeof(float));
    for (ASS_Image *im=ass_render_frame(r->renderer,track,0,NULL); im; im=im->next) {
        uint32_t c=im->color;
        unsigned opacity=255-(c&255);
        float colors[4]={r->output_color[(c>>8)&255],r->output_color[(c>>16)&255],
                            r->output_color[c>>24],255};
        int x0=left>im->dst_x ? left-im->dst_x : 0;
        int y0=top>im->dst_y ? top-im->dst_y : 0;
        int x1=left+width-im->dst_x, y1=top+height-im->dst_y;
        if (x1>im->w) x1=im->w;
        if (y1>im->h) y1=im->h;
        if (x0>=x1 || y0>=y1) continue;
        for (int y=y0; y<y1; ++y) {
            const uint8_t *mask=im->bitmap+(size_t)y*im->stride;
            float *dst=r->accum+4*((size_t)(im->dst_y+y-top)*width+im->dst_x+x0-left);
            for (int x=x0; x<x1; ++x,dst+=4) {
                float alpha=mask[x]*opacity/(255.0f*255.0f);
                if (!alpha) continue;
                for (int k=0;k<4;++k)
                    dst[k]+=(colors[k]-dst[k])*alpha;
            }
        }
    }
    for (size_t i=0;i<channels;++i) bgra[i]=(uint8_t)(r->accum[i]+0.5f);
    return 1;
}
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <windowsx.h>

/* The script submits frames. Only the window thread owns the HWND, DIB and
 * message loop. Neither visibility nor message dispatch depends on a Lua timer. */
typedef struct { int kind; POINT pt; } Input;
enum { MOVE=1, SELECT_ITEM, DISMISS, SCROLL_UP, SCROLL_DOWN };
enum { PRESENT=WM_APP+1, HIDE_MENU, STOP_MENU, STAGE_MENU, COMMIT_MENU };
typedef struct {
    RECT bounds;
    double gamma, black;
    const char *events;
    int panel_count;
    const double *panels;
} Frame;
typedef struct {
    HWND owner, window;
    HANDLE thread, ready;
    SRWLOCK lock;
    Input queue[64];
    unsigned first, count;
    BOOL pressed;
    MenuRaster *raster;
    char *last_events;
    RECT last_bounds;
    double last_gamma, last_black;
    HDC dc;
    HBITMAP bitmap, previous;
    void *pixels;
    int width, height;
    BOOL dirty;
    int panel_count;
    double panels[8][6];
    uint8_t *foreground;
    size_t foreground_capacity;
    HDC capture_dc;
    HBITMAP capture_bitmap, capture_previous;
    uint8_t *capture_pixels;
    int capture_width, capture_height;
    float *horizontal;
    size_t horizontal_capacity;
    ULONGLONG captured_at;
    BOOL refresh_timer;
    uint8_t *backdrop;
    size_t backdrop_capacity;
    float *mask;
    size_t mask_capacity;
    BOOL backdrop_valid, mask_valid;
} MenuWindow;

static void enqueue(MenuWindow *m,int kind,POINT pt)
{
    const unsigned capacity=sizeof(m->queue)/sizeof(m->queue[0]);
    AcquireSRWLockExclusive(&m->lock);
    unsigned next=(m->first+m->count)%capacity, last=(next+capacity-1)%capacity;
    if (kind==MOVE && m->count && m->queue[last].kind==MOVE) {
        next=last;
    } else if (m->count==capacity) {
        // Dismiss on overflow so a delayed click cannot select a different row.
        kind=DISMISS; m->first=next=0; m->count=1;
    } else ++m->count;
    m->queue[next]=(Input){kind,pt};
    ReleaseSRWLockExclusive(&m->lock);
}


/* Read the owned client only: it excludes the top-level popup and cannot feed
 * menu pixels back into its own blur. No desktop or unrelated window is read. */
static int capture_owner(MenuWindow *m)
{
    RECT client;
    if (!GetClientRect(m->owner,&client) || IsIconic(m->owner)) return 0;
    int w=client.right,h=client.bottom;
    if (w<1 || h<1) return 0;
    if (!m->capture_dc) m->capture_dc=CreateCompatibleDC(NULL);
    if (!m->capture_dc) return 0;
    if (w!=m->capture_width || h!=m->capture_height) {
        BITMAPINFO info={0};
        info.bmiHeader=(BITMAPINFOHEADER){.biSize=sizeof(BITMAPINFOHEADER),.biWidth=w,
            .biHeight=-h,.biPlanes=1,.biBitCount=32,.biCompression=BI_RGB};
        void *pixels=NULL;
        HBITMAP bitmap=CreateDIBSection(m->capture_dc,&info,DIB_RGB_COLORS,&pixels,NULL,0);
        if (!bitmap) return 0;
        HBITMAP previous=SelectObject(m->capture_dc,bitmap);
        if (m->capture_bitmap) DeleteObject(m->capture_bitmap);
        else m->capture_previous=previous;
        m->capture_bitmap=bitmap;m->capture_pixels=pixels;
        m->capture_width=w;m->capture_height=h;
    }
    if (!PrintWindow(m->owner,m->capture_dc,3 /* PW_CLIENTONLY | PW_RENDERFULLCONTENT */)) return 0;
    m->captured_at=GetTickCount64();
    return 1;
}
static int bounded(int x,int limit) { return x<0 ? 0 : x>=limit ? limit-1 : x; }


static __m128 pixel_float(const uint8_t *p)
{
    uint32_t value;memcpy(&value,p,4);
    __m128i v=_mm_cvtsi32_si128((int)value),zero=_mm_setzero_si128();
    return _mm_cvtepi32_ps(_mm_unpacklo_epi16(_mm_unpacklo_epi8(v,zero),zero));
}
static uint32_t pixel_pack(__m128 v)
{
    v=_mm_min_ps(v,_mm_set1_ps(255));
    __m128i n=_mm_cvttps_epi32(_mm_add_ps(v,_mm_set1_ps(.5f)));
    n=_mm_packs_epi32(n,n);n=_mm_packus_epi16(n,n);
    return (uint32_t)_mm_cvtsi128_si32(n);
}
static int prepare_mask(MenuWindow *m)
{
    size_t count=(size_t)m->width*m->height;
    if (count>m->mask_capacity) {
        float *next=realloc(m->mask,count*sizeof(float));
        if (!next) return 0;
        m->mask=next;m->mask_capacity=count;m->mask_valid=FALSE;
    }
    if (m->mask_valid) return 1;
    for (int y=0;y<m->height;y++) for (int x=0;x<m->width;x++) {
        float edge=1e9f;
        for (int i=0;i<m->panel_count;i++) {
            const double *p=m->panels[i];float r=(float)p[4];
            float dx=fabsf((x+.5f)-(float)(p[0]+p[2]/2))-(float)p[2]/2+r;
            float dy=fabsf((y+.5f)-(float)(p[1]+p[3]/2))-(float)p[3]/2+r;
            float d=dx<=0 ? (dy<=0 ? fmaxf(dx,dy)-r : dy-r) :
                (dy<=0 ? dx-r : sqrtf(dx*dx+dy*dy)-r);
            edge=fminf(edge,d);
        }
        float amount=edge>=0 ? -1 : fminf(1,-edge/1.5f);
        m->mask[(size_t)y*m->width+x]=amount<0 ? -1 : amount*amount*(3-2*amount);
    }
    m->mask_valid=TRUE;return 1;
}
static int compose_backdrop(MenuWindow *m,BOOL fresh)
{
    if (!m->panel_count) return 1;
    RECT client;
    if (!GetClientRect(m->owner,&client)) return 0;
    fresh=fresh || !m->captured_at || client.right!=m->capture_width || client.bottom!=m->capture_height;
    if (fresh) {if (!capture_owner(m)) return 0;m->backdrop_valid=FALSE;}
    POINT origin={0,0};if (!ClientToScreen(m->owner,&origin)) return 0;
    int w=m->width,h=m->height,cw=m->capture_width,ch=m->capture_height;
    int base_x=m->last_bounds.left-origin.x,base_y=m->last_bounds.top-origin.y;
    size_t bytes=(size_t)w*h*4;
    if (bytes>m->backdrop_capacity) {
        uint8_t *next=realloc(m->backdrop,bytes);if (!next) return 0;
        m->backdrop=next;m->backdrop_capacity=bytes;m->backdrop_valid=FALSE;
    }
    if (!m->backdrop_valid) {
        if (!prepare_mask(m)) return 0;
        float spread=(float)m->panels[0][5];int halo=(int)ceilf(3*spread)+1,rows=h+2*halo;
        size_t count=(size_t)w*rows*4;
        if (count>m->horizontal_capacity) {
            float *next=realloc(m->horizontal,count*sizeof(float));if (!next) return 0;
            m->horizontal=next;m->horizontal_capacity=count;
        }
        float weight[7],sum=0,frac[7];int offset[7];__m128 weights[7],fractions[7];
        for (int k=0;k<7;k++) {
            weight[k]=expf(-(float)((k-3)*(k-3))/5);sum+=weight[k];
            float at=(k-3)*spread;offset[k]=(int)floorf(at);frac[k]=at-offset[k];fractions[k]=_mm_set1_ps(frac[k]);
        }
        for (int k=0;k<7;k++) weights[k]=_mm_set1_ps(weight[k]/sum);
        for (int y=0;y<rows;y++) {
            const uint8_t *src=m->capture_pixels+(size_t)bounded(base_y+y-halo,ch)*cw*4;
            for (int x=0;x<w;x++) {
                __m128 value=_mm_setzero_ps();
                for (int k=0;k<7;k++) {
                    int sx=base_x+x+offset[k];__m128 sample=pixel_float(src+bounded(sx,cw)*4);
                    if (frac[k]) sample=_mm_add_ps(sample,_mm_mul_ps(_mm_sub_ps(pixel_float(src+bounded(sx+1,cw)*4),sample),fractions[k]));
                    value=_mm_add_ps(value,_mm_mul_ps(sample,weights[k]));
                }
                _mm_storeu_ps(m->horizontal+((size_t)y*w+x)*4,value);
            }
        }
        memset(m->backdrop,0,bytes);
        for (int y=0;y<h;y++) for (int x=0;x<w;x++) {
            int sx=base_x+x,sy=base_y+y;size_t at=(size_t)y*w+x;
            float amount=m->mask[at];
            if (amount<0 || sx<0 || sx>=cw || sy<0 || sy>=ch) continue;
            __m128 blurred=_mm_setzero_ps();
            for (int k=0;k<7;k++) {
                const float *a=m->horizontal+((size_t)(y+halo+offset[k])*w+x)*4;
                __m128 sample=_mm_loadu_ps(a);
                if (frac[k])sample=_mm_add_ps(sample,_mm_mul_ps(_mm_sub_ps(_mm_loadu_ps(a+w*4),sample),fractions[k]));
                blurred=_mm_add_ps(blurred,_mm_mul_ps(sample,weights[k]));
            }
            if (amount<1) {
                __m128 original=pixel_float(m->capture_pixels+((size_t)sy*cw+sx)*4);
                blurred=_mm_add_ps(original,_mm_mul_ps(_mm_sub_ps(blurred,original),_mm_set1_ps(amount)));
            }
            uint32_t pixel=pixel_pack(blurred)|0xff000000u;memcpy(m->backdrop+at*4,&pixel,4);
        }
        m->backdrop_valid=TRUE;
    }
    memcpy(m->pixels,m->foreground,bytes);
    for (size_t at=0;at<bytes;at+=4) {
        const uint8_t *bg=m->backdrop+at;uint8_t *dst=(uint8_t *)m->pixels+at;
        if (!bg[3])continue;
        unsigned transparent=255-dst[3];
        for (int c=0;c<3;c++)dst[c]=(uint8_t)(dst[c]+(transparent*bg[c]+127)/255);
        dst[3]=255;
    }
    return 1;
}

static int stage(MenuWindow *m,const Frame *frame)
{
    int x=frame->bounds.left,y=frame->bounds.top;
    int w=frame->bounds.right-x,h=frame->bounds.bottom-y;
    const char *events=frame->events;
    double gamma=frame->gamma,black=frame->black;
    if (frame->panel_count<0 || frame->panel_count>8) return 0;
    if (m->panel_count!=frame->panel_count || w!=m->width || h!=m->height ||
        (frame->panel_count && memcmp(m->panels,frame->panels,(size_t)frame->panel_count*6*sizeof(double))))
        m->mask_valid=m->backdrop_valid=FALSE;
    if (!EqualRect(&frame->bounds,&m->last_bounds)) m->backdrop_valid=FALSE;
    m->panel_count=frame->panel_count;
    if (m->panel_count) memcpy(m->panels,frame->panels,(size_t)m->panel_count*6*sizeof(double));
    if (m->last_events && m->width==w && m->height==h &&
        m->last_gamma==gamma && m->last_black==black && !strcmp(events,m->last_events)) {
        if (!EqualRect(&frame->bounds,&m->last_bounds)) m->dirty=TRUE;
        m->last_bounds=frame->bounds;
        return 1;
    }
    free(m->last_events);
    m->last_events=NULL;
    if (!m->raster) m->raster=menu_raster_create();
    if (!m->raster) return 0;
    if (m->width!=w || m->height!=h) {
        BITMAPINFO info={0};
        info.bmiHeader=(BITMAPINFOHEADER){.biSize=sizeof(BITMAPINFOHEADER),.biWidth=w,
            .biHeight=-h,.biPlanes=1,.biBitCount=32,.biCompression=BI_RGB};
        void *pixels=NULL;
        HBITMAP bitmap=CreateDIBSection(m->dc,&info,DIB_RGB_COLORS,&pixels,NULL,0);
        if (!bitmap) return 0;
        HBITMAP previous=SelectObject(m->dc,bitmap);
        if (m->bitmap) DeleteObject(m->bitmap);
        else m->previous=previous;
        m->bitmap=bitmap;
        m->pixels=pixels;
        m->width=w;
        m->height=h;
    }
    set_transfer(m->raster,gamma,black);
    if (!raster_region(m->raster,w,h,0,0,w,h,events,m->pixels)) return 0;
    size_t bytes=(size_t)w*h*4;
    if (bytes>m->foreground_capacity) {
        uint8_t *next=realloc(m->foreground,bytes);
        if (!next) return 0;
        m->foreground=next;m->foreground_capacity=bytes;
    }
    memcpy(m->foreground,m->pixels,bytes);
    m->last_events=strdup(events);
    m->last_bounds=frame->bounds;
    m->last_gamma=gamma;
    m->last_black=black;
    m->dirty=TRUE;
    return 1;
}

static int commit(MenuWindow *m)
{
    if (!m->last_events) return 0;
    if (m->panel_count) {
        if (!m->dirty && m->captured_at && IsWindowVisible(m->window)) return 1;
        if (!compose_backdrop(m,FALSE)) return 0;
        m->dirty=TRUE;
    }
    if (m->dirty) {
        POINT dest={m->last_bounds.left,m->last_bounds.top}, src={0,0};
        SIZE size={m->width,m->height};
        BLENDFUNCTION blend={AC_SRC_OVER,0,255,AC_SRC_ALPHA};
        if (!UpdateLayeredWindow(m->window,NULL,&dest,&size,m->dc,&src,0,&blend,ULW_ALPHA)) return 0;
        m->dirty=FALSE;
    }
    int shown=SetWindowPos(m->window,HWND_TOP,0,0,0,0,
        SWP_NOACTIVATE|SWP_SHOWWINDOW|SWP_NOMOVE|SWP_NOSIZE);
    if (shown && m->panel_count && !m->refresh_timer) m->refresh_timer=SetTimer(m->window,1,16,NULL)!=0;
    return shown;
}

static LRESULT CALLBACK menu_proc(HWND window,UINT msg,WPARAM wp,LPARAM lp)
{
    if (msg==WM_NCCREATE) {
        CREATESTRUCTW *cs=(CREATESTRUCTW *)lp;
        SetWindowLongPtrW(window,GWLP_USERDATA,(LONG_PTR)cs->lpCreateParams);
    }
    MenuWindow *m=(MenuWindow *)GetWindowLongPtrW(window,GWLP_USERDATA);
    if (!m) return DefWindowProcW(window,msg,wp,lp);
    POINT pt={GET_X_LPARAM(lp),GET_Y_LPARAM(lp)};
    switch (msg) {
    case PRESENT: return stage(m,(const Frame *)lp) && commit(m);
    case STAGE_MENU: return stage(m,(const Frame *)lp);
    case COMMIT_MENU: return commit(m);
    case WM_TIMER:
        if (wp==1 && m->panel_count && IsWindowVisible(window)) {
            m->captured_at=0;
            commit(m);
        }
        return 0;
    case HIDE_MENU:
        KillTimer(window,1);
        m->refresh_timer=FALSE;
        m->captured_at=0;
        ShowWindow(window,SW_HIDE);
        if (GetCapture()==window) ReleaseCapture();
        m->pressed=FALSE;
        AcquireSRWLockExclusive(&m->lock);
        m->first=m->count=0;
        ReleaseSRWLockExclusive(&m->lock);
        return 0;
    case STOP_MENU: DestroyWindow(window); return 0;
    case WM_MOUSEACTIVATE: return MA_NOACTIVATE;
    case WM_MOUSEMOVE:
        ClientToScreen(window,&pt); enqueue(m,MOVE,pt); return 0;
    case WM_LBUTTONDOWN:
        m->pressed=TRUE; SetCapture(window); return 0;
    case WM_LBUTTONUP:
        if (m->pressed) {
            m->pressed=FALSE;
            if (GetCapture()==window) ReleaseCapture();
            ClientToScreen(window,&pt); enqueue(m,SELECT_ITEM,pt);
        }
        return 0;
    case WM_CAPTURECHANGED: m->pressed=FALSE; return 0;
    case WM_RBUTTONDOWN: case WM_CANCELMODE: case WM_CLOSE:
        enqueue(m,DISMISS,(POINT){0,0}); return 0;
    case WM_MOUSEWHEEL:
        enqueue(m,GET_WHEEL_DELTA_WPARAM(wp)>0 ? SCROLL_UP : SCROLL_DOWN,pt); return 0;
    case WM_DESTROY: PostQuitMessage(0); return 0;
    }
    return DefWindowProcW(window,msg,wp,lp);
}

static DWORD WINAPI window_thread(void *arg)
{
    MenuWindow *m=arg;
    HINSTANCE instance=GetModuleHandleW(NULL);
    WNDCLASSW wc={.hInstance=instance,.lpfnWndProc=menu_proc,.lpszClassName=L"UMV.AssMenu",
                  .hCursor=LoadCursor(NULL,IDC_ARROW)};
    if (!RegisterClassW(&wc) && GetLastError()!=ERROR_CLASS_ALREADY_EXISTS) return 1;
    m->dc=CreateCompatibleDC(NULL);
    if (m->dc) m->window=CreateWindowExW(WS_EX_LAYERED|WS_EX_TOOLWINDOW|WS_EX_NOACTIVATE,
        wc.lpszClassName,L"",WS_POPUP,0,0,1,1,m->owner,NULL,instance,m);
    if (m->window) {
        SetEvent(m->ready);
        MSG msg;
        while (GetMessageW(&msg,NULL,0,0)>0) {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }
    if (m->previous) SelectObject(m->dc,m->previous);
    if (m->bitmap) DeleteObject(m->bitmap);
    if (m->dc) DeleteDC(m->dc);
    if (m->capture_previous) SelectObject(m->capture_dc,m->capture_previous);
    if (m->capture_bitmap) DeleteObject(m->capture_bitmap);
    if (m->capture_dc) DeleteDC(m->capture_dc);
    free(m->foreground);free(m->horizontal);free(m->backdrop);free(m->mask);
    menu_raster_free(m->raster);
    free(m->last_events);
    return 0;
}

__declspec(dllexport) void menu_window_destroy(MenuWindow *m)
{
    if (!m) return;
    if (m->thread) {
        if (WaitForSingleObject(m->thread,0)==WAIT_TIMEOUT && m->window)
            PostMessageW(m->window,STOP_MENU,0,0);
        WaitForSingleObject(m->thread,INFINITE);
        CloseHandle(m->thread);
    }
    if (m->ready) CloseHandle(m->ready);
    free(m);
}

__declspec(dllexport) MenuWindow *menu_window_create(HWND owner)
{
    MenuWindow *m=calloc(1,sizeof(*m));
    if (!m) return NULL;
    m->owner=owner;
    m->ready=CreateEventW(NULL,FALSE,FALSE,NULL);
    if (m->ready) m->thread=CreateThread(NULL,0,window_thread,m,0,NULL);
    if (m->thread) {
        HANDLE handles[]={m->ready,m->thread};
        if (WaitForMultipleObjects(2,handles,FALSE,INFINITE)==WAIT_OBJECT_0) return m;
    }
    menu_window_destroy(m);
    return NULL;
}

__declspec(dllexport) int menu_window_present(MenuWindow *m,int x,int y,int w,int h,
                                              double gamma,double black,const char *events)
{
    if (w<=0 || h<=0 || !events || WaitForSingleObject(m->thread,0)!=WAIT_TIMEOUT) return 0;
    Frame frame={{x,y,x+w,y+h},gamma,black,events};
    return (int)SendMessageW(m->window,PRESENT,0,(LPARAM)&frame);
}

__declspec(dllexport) int menu_window_stage(MenuWindow *m,int x,int y,int w,int h,
                                            double gamma,double black,const char *events)
{
    if (w<=0 || h<=0 || !events || WaitForSingleObject(m->thread,0)!=WAIT_TIMEOUT) return 0;
    Frame frame={{x,y,x+w,y+h},gamma,black,events};
    return (int)SendMessageW(m->window,STAGE_MENU,0,(LPARAM)&frame);
}

__declspec(dllexport) int menu_window_stage_glass(MenuWindow *m,int x,int y,int w,int h,
                    double gamma,double black,const char *events,int count,const double *panels)
{
    if (w<=0 || h<=0 || !events || !panels || WaitForSingleObject(m->thread,0)!=WAIT_TIMEOUT) return 0;
    Frame frame={{x,y,x+w,y+h},gamma,black,events,count,panels};
    return (int)SendMessageW(m->window,STAGE_MENU,0,(LPARAM)&frame);
}

__declspec(dllexport) int menu_window_commit(MenuWindow *m)
{
    if (WaitForSingleObject(m->thread,0)!=WAIT_TIMEOUT) return 0;
    return (int)SendMessageW(m->window,COMMIT_MENU,0,0);
}

__declspec(dllexport) void menu_window_hide(MenuWindow *m)
{
    if (WaitForSingleObject(m->thread,0)==WAIT_TIMEOUT) SendMessageW(m->window,HIDE_MENU,0,0);
}

__declspec(dllexport) int menu_window_input(MenuWindow *m,int *x,int *y)
{
    if (WaitForSingleObject(m->thread,0)==WAIT_OBJECT_0) return DISMISS;
    int kind=0;
    AcquireSRWLockExclusive(&m->lock);
    if (m->count) {
        Input item=m->queue[m->first];
        m->first=(m->first+1)%(sizeof(m->queue)/sizeof(m->queue[0]));
        --m->count;
        kind=item.kind; *x=item.pt.x; *y=item.pt.y;
    }
    ReleaseSRWLockExclusive(&m->lock);
    return kind;
}

__declspec(dllexport) int menu_window_bounds(HWND owner,RECT *work,POINT *origin,POINT *cursor)
{
    if (!GetCursorPos(cursor)) return 0;
    MONITORINFO monitor={.cbSize=sizeof(MONITORINFO)};
    if (!GetMonitorInfoW(MonitorFromPoint(*cursor,MONITOR_DEFAULTTONEAREST),&monitor)) return 0;
    *work=monitor.rcWork;
    *origin=(POINT){0,0};
    return ClientToScreen(owner,origin);
}
