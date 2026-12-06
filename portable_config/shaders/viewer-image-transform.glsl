//!PARAM center_x
//!TYPE DYNAMIC float
0.5
//!PARAM center_y
//!TYPE DYNAMIC float
0.5
//!PARAM span_x
//!TYPE DYNAMIC float
1.0
//!PARAM span_y
//!TYPE DYNAMIC float
1.0
//!PARAM margin_left
//!TYPE DYNAMIC float
0
//!PARAM margin_top
//!TYPE DYNAMIC float
0
//!PARAM margin_right
//!TYPE DYNAMIC float
0
//!PARAM margin_bottom
//!TYPE DYNAMIC float
0
//!PARAM layout_width
//!TYPE DYNAMIC float
1
//!PARAM layout_height
//!TYPE DYNAMIC float
1
//!PARAM source_aspect
//!TYPE DYNAMIC float
1
//!PARAM fit_limit_x
//!TYPE DYNAMIC float
0
//!PARAM fit_limit_y
//!TYPE DYNAMIC float
0
//!PARAM auto_view
//!TYPE DYNAMIC float
1
//!PARAM image_rotation
//!TYPE DYNAMIC float
0

//!TEXTURE VIEWER_FRAME_SOURCE
//!SIZE 1 1
//!FORMAT rgba32f
//!STORAGE

//!HOOK MAIN
//!BIND HOOKED
//!BIND VIEWER_FRAME_SOURCE
//!SAVE VIEWER_SOURCE_RECORD
//!WIDTH 1
//!HEIGHT 1
//!COMPUTE 1 1
//!DESC Record current image dimensions
void hook() {
    // GPU-local metadata written by this frame, consumed after its color
    // conversion. No delayed Lua mask or source alpha modification.
    bool packet=all(equal(textureSize(HOOKED_raw,0),ivec2(1024,1025)));
    if(packet)packet=all(equal(texelFetch(HOOKED_raw,ivec2(1,0),0).rg,vec2(877,319)));
    imageStore(VIEWER_FRAME_SOURCE,ivec2(0),vec4(HOOKED_size,packet?1.0:0.0,0));
    imageStore(out_image,ivec2(0),vec4(0));
}

//!HOOK MAIN
//!BIND HOOKED
//!WIDTH OUTPUT.w
//!HEIGHT OUTPUT.h
//!BIND VIEWER_FRAME_SOURCE
//!DESC Viewer subpixel image transform
vec4 hook() {
    // Match OUTPUT.w/h: rotation can reverse a target axis. UV derivatives
    // vary between columns and cannot measure a frame-wide pixel extent.
    vec2 target=abs(target_size);
    bool packet=all(equal(textureSize(HOOKED_raw,0),ivec2(1024,1025)));
    if(packet)packet=all(equal(texelFetch(HOOKED_raw,ivec2(1,0),0).rg,vec2(877,319)));
    if(packet){
        // A hybrid renderer substitutes its reconstructed tile view here.
        // Transport bytes must never enter ordinary photograph sampling.
        return vec4(0); // A native-only renderer must never expose a transport atlas.
    }
    // Keep mpv's source crop and destination rectangle fixed. The original
    // image texture is sampled with one coherent floating-point transform.
    vec2 size=max(vec2(1),target-vec2(margin_left+margin_right,margin_top+margin_bottom));
    vec2 pos=(HOOKED_pos*target-vec2(margin_left,margin_top))/size;
    if(any(lessThan(pos,vec2(0)))||any(greaterThan(pos,vec2(1))))return vec4(0);
    vec2 reference=max(vec2(1),vec2(layout_width,layout_height));
    vec2 source=HOOKED_size;
    bool wide=source.x*9.0>source.y*20.0 && fit_limit_x>0.0 && source.x>fit_limit_x;
    bool tall=source.y*9.0>source.x*20.0 && fit_limit_y>0.0 && source.y>fit_limit_y;
    bool crop=wide||tall;
    float fit=crop?max(size.y,size.x/source_aspect):min(size.y,size.x/source_aspect);
    float oldFit=crop?max(reference.y,reference.x/source_aspect):min(reference.y,reference.x/source_aspect);
    vec2 span=vec2(span_x,span_y)*reference/size*(fit/oldFit);
    vec2 center=vec2(center_x,center_y);
    if(auto_view>0.5){
        // Derive initial fit from THIS frame, not the asynchronously published
        // dimensions of the next file. Old/new frames both retain their aspect.
        float aspect=source.x/source.y;
        float height=crop?max(size.y,size.x/aspect):min(size.y,size.x/aspect);
        span=vec2(height*aspect,height)/size;center=vec2(.5);
        if(wide)center.x=image_rotation>=180.0?1.0-span.x*.5:span.x*.5;
        if(tall)center.y=(image_rotation==90.0||image_rotation==180.0)?1.0-span.y*.5:span.y*.5;
    }
    vec2 uv = (pos - center) / span + 0.5;
    vec2 pixel = 1.0/(size*span);
    if (any(lessThan(min(uv, 1.0-uv), -0.5 * pixel))) return vec4(0.0);
    // Integrate the source footprint during minification. A fixed sample grid
    // changes continuously with scale; switching integer-sized kernels would
    // introduce new shimmer. At 1:1 and above this reduces to bilinear sampling.
    vec2 footprint = max(pixel - HOOKED_pt, vec2(0.0));
    vec4 color = vec4(0.0);
    for (int y=0; y<4; y++) {
        for (int x=0; x<4; x++) {
            vec2 offset = (vec2(float(x),float(y)) - 1.5) * 0.25 * footprint;
            color += HOOKED_tex(clamp(uv+offset, 0.5*HOOKED_pt, 1.0-0.5*HOOKED_pt));
        }
    }
    color /= 16.0;
    return color;
}

//!HOOK PREOUTPUT
//!BIND HOOKED
//!BIND VIEWER_FRAME_SOURCE
//!COMPONENTS 4
//!DESC Viewer image coverage over native canvas
vec4 hook() {
    vec2 target=abs(target_size);
    if(imageLoad(VIEWER_FRAME_SOURCE,ivec2(0)).z>0.5)return HOOKED_tex(HOOKED_pos);
    vec2 size=max(vec2(1),target-vec2(margin_left+margin_right,margin_top+margin_bottom));
    vec2 pos=(HOOKED_pos*target-vec2(margin_left,margin_top))/size;
    if(any(lessThan(pos,vec2(0)))||any(greaterThan(pos,vec2(1))))return vec4(0);
    vec2 reference=max(vec2(1),vec2(layout_width,layout_height));
    vec2 source=imageLoad(VIEWER_FRAME_SOURCE,ivec2(0)).xy;
    bool wide=source.x*9.0>source.y*20.0 && fit_limit_x>0.0 && source.x>fit_limit_x;
    bool tall=source.y*9.0>source.x*20.0 && fit_limit_y>0.0 && source.y>fit_limit_y;
    bool crop=wide||tall;
    float fit=crop?max(size.y,size.x/source_aspect):min(size.y,size.x/source_aspect);
    float oldFit=crop?max(reference.y,reference.x/source_aspect):min(reference.y,reference.x/source_aspect);
    vec2 span=vec2(span_x,span_y)*reference/size*(fit/oldFit);
    vec2 center=vec2(center_x,center_y);
    if(auto_view>0.5){
        float aspect=source.x/source.y;
        float height=crop?max(size.y,size.x/aspect):min(size.y,size.x/aspect);
        span=vec2(height*aspect,height)/size;center=vec2(.5);
        if(wide)center.x=image_rotation>=180.0?1.0-span.x*.5:span.x*.5;
        if(tall)center.y=(image_rotation==90.0||image_rotation==180.0)?1.0-span.y*.5:span.y*.5;
    }
    vec2 uv=(pos-center)/span+.5;
    // Analytic derivative avoids D3D11's prohibition on derivatives of UAV
    // loads. The transform is affine, so one output pixel is exactly this UV.
    vec2 pixel=1.0/(size*span);
    vec2 edge=clamp(min(uv,1.0-uv)/pixel+.5,0.0,1.0);
    float coverage=edge.x*edge.y;
    vec4 c = HOOKED_tex(HOOKED_pos);
    // Apply synthetic coverage only after color management, including images
    // with native transparency. Their original alpha remains part of c.
    return c * coverage;
}
