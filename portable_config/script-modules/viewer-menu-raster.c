/* Rasterize the menu's original ASS events using the player's libass DLL.
 * Coordinates and output are physical pixels. The caller owns the BGRA DIB.
 */
#include <ass/ass.h>
#include <stdint.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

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
enum { PRESENT=WM_APP+1, HIDE_MENU, STOP_MENU };
typedef struct {
    RECT bounds;
    double gamma, black;
    const char *events;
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

static int present(MenuWindow *m,const Frame *frame)
{
    int x=frame->bounds.left,y=frame->bounds.top;
    int w=frame->bounds.right-x,h=frame->bounds.bottom-y;
    const char *events=frame->events;
    double gamma=frame->gamma,black=frame->black;
    if (m->last_events && EqualRect(&frame->bounds,&m->last_bounds) &&
        m->last_gamma==gamma && m->last_black==black && !strcmp(events,m->last_events))
        goto show;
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
    POINT dest={x,y}, src={0,0};
    SIZE size={w,h};
    BLENDFUNCTION blend={AC_SRC_OVER,0,255,AC_SRC_ALPHA};
    if (!UpdateLayeredWindow(m->window,NULL,&dest,&size,m->dc,&src,0,&blend,ULW_ALPHA)) return 0;
    m->last_events=strdup(events);
    m->last_bounds=frame->bounds;
    m->last_gamma=gamma;
    m->last_black=black;
show:
    return SetWindowPos(m->window,HWND_TOP,0,0,0,0,
        SWP_NOACTIVATE|SWP_SHOWWINDOW|SWP_NOMOVE|SWP_NOSIZE);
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
    case PRESENT: return present(m,(const Frame *)lp);
    case HIDE_MENU:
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
