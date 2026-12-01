/* SPDX-License-Identifier: LGPL-2.1-or-later */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <d3d11_1.h>
#include <dxgi1_2.h>
#include <dcomp.h>
#include <algorithm>
#include "viewer_composition.h"

template<class T> static void release(T *&p) { if (p) p->Release(); p=nullptr; }
struct viewer_composition {
    IDCompositionDevice *device=nullptr;
    IDCompositionTarget *target=nullptr;
    IDCompositionVisual *root=nullptr, *picture=nullptr, *background=nullptr;
    IDCompositionSurface *fill=nullptr;
    IUnknown *chain=nullptr;
    ID3D11Device *gpu=nullptr;
    int source_w=0, source_h=0;
    float color[4]={-1,-1,-1,-1};
    ~viewer_composition() {
        if (target) target->SetRoot(nullptr);
        if (device) device->Commit();
        release(chain);release(fill);release(background);release(picture);
        release(root);release(target);release(device);release(gpu);
    }
};

static bool create(viewer_composition &c, HWND hwnd, IDXGISwapChain *swapchain)
{
    IDXGIDevice *dxgi=nullptr;
    HRESULT hr=swapchain->GetDevice(__uuidof(IDXGIDevice),reinterpret_cast<void **>(&dxgi));
    if (FAILED(hr)) return false;
    hr=DCompositionCreateDevice(dxgi,__uuidof(IDCompositionDevice),reinterpret_cast<void **>(&c.device));
    dxgi->QueryInterface(__uuidof(ID3D11Device),reinterpret_cast<void **>(&c.gpu));
    release(dxgi);
    if (FAILED(hr) || !c.gpu) return false;
    // Native child controls must remain above the composed player surface.
    if (FAILED(c.device->CreateTargetForHwnd(hwnd,FALSE,&c.target)) ||
        FAILED(c.device->CreateVisual(&c.root)) ||
        FAILED(c.device->CreateVisual(&c.picture)) ||
        FAILED(c.device->CreateVisual(&c.background)) ||
        FAILED(c.device->CreateSurface(1,1,DXGI_FORMAT_B8G8R8A8_UNORM,
               DXGI_ALPHA_MODE_PREMULTIPLIED,&c.fill))) return false;
    if (FAILED(c.background->SetContent(c.fill)) ||
        FAILED(c.root->AddVisual(c.background,FALSE,nullptr)) ||
        FAILED(c.root->AddVisual(c.picture,TRUE,c.background)) ||
        FAILED(c.target->SetRoot(c.root))) return false;
    return true;
}

static bool paint_background(viewer_composition &c, const float rgba[4])
{
    if (std::equal(c.color,c.color+4,rgba)) return true;
    IDXGISurface *surface=nullptr;
    ID3D11Texture2D *texture=nullptr;
    ID3D11RenderTargetView *rtv=nullptr;
    ID3D11DeviceContext *context=nullptr;
    ID3D11DeviceContext1 *context1=nullptr;
    POINT offset={};
    HRESULT hr=c.fill->BeginDraw(nullptr,__uuidof(IDXGISurface),reinterpret_cast<void **>(&surface),&offset);
    if (FAILED(hr)) return false;
    hr=surface->QueryInterface(__uuidof(ID3D11Texture2D),reinterpret_cast<void **>(&texture));
    if (SUCCEEDED(hr)) hr=c.gpu->CreateRenderTargetView(texture,nullptr,&rtv);
    if (SUCCEEDED(hr)) {
        c.gpu->GetImmediateContext(&context);
        hr=context->QueryInterface(__uuidof(ID3D11DeviceContext1),reinterpret_cast<void **>(&context1));
        if (SUCCEEDED(hr)) {
            D3D11_RECT rect={offset.x,offset.y,offset.x+1,offset.y+1};
            context1->ClearView(rtv,rgba,&rect,1);
            context1->Flush();
        }
    }
    release(context1);release(context);release(rtv);release(texture);release(surface);
    HRESULT end=c.fill->EndDraw();
    if (FAILED(hr) || FAILED(end)) return false;
    std::copy(rgba,rgba+4,c.color);
    return true;
}

static bool mapping(viewer_composition &c, int width, int height)
{
    if (width<=0 || height<=0 || c.source_w<=0 || c.source_h<=0) return false;
    float scale=std::min(float(width)/c.source_w,float(height)/c.source_h);
    D2D_MATRIX_3X2_F image={scale,0,0,scale,
        (width-c.source_w*scale)*0.5f,(height-c.source_h*scale)*0.5f};
    D2D_MATRIX_3X2_F backdrop={float(width),0,0,float(height),0,0};
    return SUCCEEDED(c.picture->SetTransform(image)) &&
           SUCCEEDED(c.background->SetTransform(backdrop));
}

extern "C" bool viewer_composition_submit(viewer_composition **out, void *window,
    void *opaque, int width, int height, const float background[4], bool initial)
{
    auto chain=static_cast<IDXGISwapChain *>(opaque);
    HWND hwnd=static_cast<HWND>(window);
    if (!*out) {
        auto c=new viewer_composition;
        if (!create(*c,hwnd,chain)) {delete c;return false;}
        *out=c;
    }
    auto &c=**out;
    if (!paint_background(c,background)) return false;
    RECT client={};
    if (!GetClientRect(hwnd,&client)) return false;
    if (FAILED(c.picture->SetContent(chain))) return false;
    c.source_w=width;c.source_h=height;
    if (!mapping(c,client.right,client.bottom) || FAILED(c.device->Commit())) return false;
    if (initial && FAILED(c.device->WaitForCommitCompletion())) return false;
    if (c.chain!=chain) {release(c.chain);c.chain=chain;c.chain->AddRef();}
    return true;
}

extern "C" bool viewer_composition_resize(viewer_composition *c, int w, int h)
{
    return c && mapping(*c,w,h) && SUCCEEDED(c->device->Commit());
}
extern "C" void viewer_composition_destroy(viewer_composition **c)
{
    delete *c;*c=nullptr;
}
