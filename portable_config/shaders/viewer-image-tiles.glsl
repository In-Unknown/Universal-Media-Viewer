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
//!PARAM crop_view
//!TYPE DYNAMIC float
0
//!PARAM audit_pages
//!TYPE DYNAMIC float
0.0
//!PARAM margin_left
//!TYPE DYNAMIC float
0.0
//!PARAM margin_top
//!TYPE DYNAMIC float
0.0
//!PARAM margin_right
//!TYPE DYNAMIC float
0.0
//!PARAM margin_bottom
//!TYPE DYNAMIC float
0.0
//!PARAM layout_width
//!TYPE DYNAMIC float
1.0
//!PARAM layout_height
//!TYPE DYNAMIC float
1.0

//!TEXTURE PIXELS
//!SIZE @CACHE_WIDTH@ @CACHE_HEIGHT@
//!FORMAT rgba16f
//!STORAGE

//!TEXTURE PAGES
//!SIZE 1024 @TABLE_HEIGHT@
//!FORMAT r32f
//!STORAGE
@PAGE_ZERO@

//!TEXTURE SLOTS
//!SIZE @SLOT_COUNT@ 1
//!FORMAT rgba32f
//!STORAGE
@SLOT_ZERO@

//!TEXTURE SLOT_GENERATIONS
//!SIZE @SLOT_COUNT@ 1
//!FORMAT r32f
//!STORAGE
@SLOT_GENERATION_ZERO@

//!HOOK MAIN
//!BIND HOOKED
//!BIND PIXELS
//!BIND PAGES
//!BIND SLOTS
//!BIND SLOT_GENERATIONS
//!SAVE PAGE_UPLOAD
//!WIDTH 1024
//!HEIGHT 1024
//!COMPUTE 8 8
//!DESC Upload missing image tiles @PASS_TOKEN@
void hook(){
    ivec2 p=ivec2(gl_GlobalInvocationID.xy);
    imageStore(out_image,p,vec4(0));
    if(any(notEqual(textureSize(HOOKED_raw,0),ivec2(1024,1025))))return;
    if(any(notEqual(texelFetch(HOOKED_raw,ivec2(1,0),0).rg,vec2(877,319))))return;
    if(any(notEqual(texelFetch(HOOKED_raw,ivec2(34,0),0).rgb,vec3(@PACKET_LOW@,@PACKET_MID@,@PACKET_HIGH@))))return;
    vec4 header=texelFetch(HOOKED_raw,ivec2(0),0);
    int item=(p.y/256)*4+p.x/256;
    float serial=header.r+header.g*1024.0;
    if(item<int(header.b+.5)){
        ivec3 key=ivec3(texelFetch(HOOKED_raw,ivec2(2+item*2,0),0).rgb+0.5);
        int slot=int(texelFetch(HOOKED_raw,ivec2(3+item*2,0),0).r+.5);
        if(key.x<0 || key.x>=@LEVEL_COUNT@ || key.y<0 || key.z<0)return;
        ivec2 dim=ivec2(@SOURCE_WIDTH@,@SOURCE_HEIGHT@);int first=0;
        for(int i=0;i<key.x;++i){ivec2 count=(dim+255)/256;first+=count.x*count.y;dim=(dim+1)/2;}
        if(any(greaterThanEqual(key.yz,(dim+255)/256)))return;
        // Redraws can replay the current packet. Equal generations are
        // idempotent; older packets must never overwrite a reused slot.
        if(slot<0 || slot>=@SLOT_COUNT@ || serial<imageLoad(SLOTS,ivec2(slot,0)).a)return;
        ivec2 local=p%256;
        vec4 c=texelFetch(HOOKED_raw,p+ivec2(0,1),0);
        imageStore(PIXELS,ivec2(slot%@CACHE_COLUMNS@,slot/@CACHE_COLUMNS@)*256+local,c);
        if(all(equal(local,ivec2(0)))){
            int index=first+key.z*((dim.x+255)/256)+key.y;
            imageStore(PAGES,ivec2(index%1024,index/1024),vec4(float(slot+1),0,0,1));
            imageStore(SLOTS,ivec2(slot,0),vec4(vec3(key),serial));
            imageStore(SLOT_GENERATIONS,ivec2(slot,0),vec4(header.a));
        }
    }
}

//!HOOK MAIN
//!BIND HOOKED
//!BIND PIXELS
//!BIND PAGES
//!BIND SLOTS
//!BIND SLOT_GENERATIONS
//!WIDTH OUTPUT.w
//!HEIGHT OUTPUT.h
//!SAVE VIEWER_TILED
//!COMPONENTS 4
//!DESC Sample resident image pyramid
vec3 encodeRGB(vec3 c){vec3 a=abs(c);return sign(c)*mix(1.055*pow(a,vec3(1.0/2.4))-.055,a*12.92,lessThanEqual(a,vec3(.0031308)));}
vec4 linearRGB(vec4 c){vec3 v=c.rgb/max(c.a,1e-20);vec3 a=abs(v);return vec4(sign(v)*mix(pow((a+.055)/1.055,vec3(2.4)),a/12.92,lessThanEqual(a,vec3(.04045)))*c.a,c.a);}
vec4 texelAt(ivec2 p,int wanted){
    ivec2 dim=ivec2(@SOURCE_WIDTH@,@SOURCE_HEIGHT@);int first=0;
    for(int level=0;level<@LEVEL_COUNT@;++level){
        ivec2 count=(dim+255)/256;
        if(level>=wanted){
            p=clamp(p,ivec2(0),dim-1);
            ivec2 tile=p/256;int index=first+tile.y*count.x+tile.x;
            int slot=int(imageLoad(PAGES,ivec2(index%1024,index/1024)).r+.5)-1;
            if(slot>=0 && slot<@SLOT_COUNT@){
                vec4 key=imageLoad(SLOTS,ivec2(slot,0));
                if(key.a>.5 && imageLoad(SLOT_GENERATIONS,ivec2(slot,0)).r==texelFetch(HOOKED_raw,ivec2(0),0).a
                    && all(equal(ivec3(key.rgb+.5),ivec3(level,tile))))
                    return imageLoad(PIXELS,ivec2(slot%@CACHE_COLUMNS@,slot/@CACHE_COLUMNS@)*256+p%256);
            }
            p/=2;
        }
        first+=count.x*count.y;dim=(dim+1)/2;
    }
    return vec4(0);
}
// Choose one resident resolution for the complete bilinear footprint. The old
// per-texel fallback interpolated coarse texels using fine-level fractions,
// producing huge nearest-neighbor blocks when zooming across a missing mip.
int residentSlot(ivec2 p,int level){
    ivec2 dim=ivec2(@SOURCE_WIDTH@,@SOURCE_HEIGHT@);int first=0;
    for(int i=0;i<level;++i){ivec2 count=(dim+255)/256;first+=count.x*count.y;dim=(dim+1)/2;}
    p=clamp(p,ivec2(0),dim-1);ivec2 tile=p/256;
    int index=first+tile.y*((dim.x+255)/256)+tile.x;
    int slot=int(imageLoad(PAGES,ivec2(index%1024,index/1024)).r+.5)-1;
    if(slot<0||slot>=@SLOT_COUNT@)return -1;
    vec4 key=imageLoad(SLOTS,ivec2(slot,0));
    return key.a>.5&&imageLoad(SLOT_GENERATIONS,ivec2(slot,0)).r==texelFetch(HOOKED_raw,ivec2(0),0).a
        && all(equal(ivec3(key.rgb+.5),ivec3(level,tile)))?slot:-1;
}
bool sampleResident(vec2 pixel,int level,out vec4 color){
    ivec2 dim=ivec2(ceil(vec2(@SOURCE_WIDTH@,@SOURCE_HEIGHT@)/exp2(float(level))));
    vec2 local=pixel/exp2(float(level))-.5;ivec2 lo=ivec2(floor(local));vec2 f=fract(local);
    ivec2 a=clamp(lo,ivec2(0),dim-1),b=clamp(lo+ivec2(1,0),ivec2(0),dim-1);
    ivec2 c=clamp(lo+ivec2(0,1),ivec2(0),dim-1),d=clamp(lo+ivec2(1),ivec2(0),dim-1);
    int sa=residentSlot(a,level),sb=residentSlot(b,level),sc=residentSlot(c,level),sd=residentSlot(d,level);
    if(min(min(sa,sb),min(sc,sd))<0)return false;
    color=mix(mix(linearRGB(imageLoad(PIXELS,ivec2(sa%@CACHE_COLUMNS@,sa/@CACHE_COLUMNS@)*256+a%256)),
                  linearRGB(imageLoad(PIXELS,ivec2(sb%@CACHE_COLUMNS@,sb/@CACHE_COLUMNS@)*256+b%256)),f.x),
              mix(linearRGB(imageLoad(PIXELS,ivec2(sc%@CACHE_COLUMNS@,sc/@CACHE_COLUMNS@)*256+c%256)),
                  linearRGB(imageLoad(PIXELS,ivec2(sd%@CACHE_COLUMNS@,sd/@CACHE_COLUMNS@)*256+d%256)),f.x),f.y);
    return true;
}
vec4 sampleLevel(vec2 pixel,int wanted){
    vec4 color;
    if(sampleResident(pixel,wanted,color))return color;
    // Retain existing fine detail while the new zoom-out level is being built.
    for(int level=wanted-1;level>=0;--level)if(sampleResident(pixel,level,color))return color;
    for(int level=wanted+1;level<@LEVEL_COUNT@;++level)if(sampleResident(pixel,level,color))return color;
    return vec4(0);
}
vec4 hook(){
    // Keep the original MAIN texture intact for the native/packet dispatcher.
    // Uploads validate the source token; an outgoing packet can only display
    // this renderer's already cached image, never its raw transport layout.
    if(any(notEqual(textureSize(HOOKED_raw,0),ivec2(1024,1025))))return vec4(0);
    if(any(notEqual(texelFetch(HOOKED_raw,ivec2(1,0),0).rg,vec2(877,319))))return vec4(0);
    // Test instrumentation: each vertical strip reports an actual GPU page,
    // including its slot identity. CPU "sent" counters alone cannot prove this.
    if(audit_pages>0.0){
        int id=min(int(HOOKED_pos.x*@PAGE_COUNT@),@PAGE_COUNT@-1);
        int slot=int(imageLoad(PAGES,ivec2(id%1024,id/1024)).r+.5)-1;
        bool valid=false;ivec2 dim=ivec2(@SOURCE_WIDTH@,@SOURCE_HEIGHT@);int first=0;
        for(int l=0;l<@LEVEL_COUNT@;++l){
            ivec2 count=(dim+255)/256;
            if(id>=first && id<first+count.x*count.y && slot>=0 && slot<@SLOT_COUNT@){
                vec4 key=imageLoad(SLOTS,ivec2(slot,0));int local=id-first;
                valid=key.a>0.0 && imageLoad(SLOT_GENERATIONS,ivec2(slot,0)).r==texelFetch(HOOKED_raw,ivec2(0),0).a
                    && all(equal(ivec3(key.rgb+.5),ivec3(l,local%count.x,local/count.x)));
            }
            first+=count.x*count.y;dim=(dim+1)/2;
        }
        return valid?vec4(0,1,0,1):vec4(1,0,0,1);
    }
    vec2 source=vec2(@SOURCE_WIDTH@,@SOURCE_HEIGHT@);
    vec2 size=max(vec2(1),target_size-vec2(margin_left+margin_right,margin_top+margin_bottom));
    vec2 pos=(HOOKED_pos*target_size-vec2(margin_left,margin_top))/size;
    if(any(lessThan(pos,vec2(0)))||any(greaterThan(pos,vec2(1))))return vec4(0);
    vec2 reference=max(vec2(1),vec2(layout_width,layout_height));
    float aspect=source.x/source.y;bool crop=crop_view>0.5;
    float fit=crop?max(size.y,size.x/aspect):min(size.y,size.x/aspect);
    float oldFit=crop?max(reference.y,reference.x/aspect):min(reference.y,reference.x/aspect);
    // The target framebuffer changes before Lua receives its resize event.
    // Preserve source aspect in that intervening frame, using current GPU size.
    vec2 span=vec2(span_x,span_y)*reference/size*(fit/oldFit);
    vec2 uv=(pos-vec2(center_x,center_y))/span+.5;
    vec2 footprint=fwidth(HOOKED_pos)*target_size/size*source/span;
    vec2 coverage=clamp(min(uv,1.0-uv)/(footprint/source)+.5,0.0,1.0);
    if(coverage.x*coverage.y<=0.0)return vec4(0);
    float step=max(footprint.x,footprint.y);vec4 color;
    // Pixel-art enlargement belongs to raster images only. Vectors retain
    // antialiasing and coherent fallback at the finest addressable level too.
    if(step<=1.001 && @IS_VECTOR@==0)color=texelAt(ivec2(floor(uv*source)),0);
    else {
        float lod=clamp(log2(step),0.0,float(@LEVEL_COUNT@-1));int level=int(floor(lod));
        color=mix(sampleLevel(uv*source,level),sampleLevel(uv*source,min(level+1,@LEVEL_COUNT@-1)),fract(lod));
        color.rgb=encodeRGB(color.rgb/max(color.a,1e-20))*color.a;
    }
    return color*(coverage.x*coverage.y);
}
