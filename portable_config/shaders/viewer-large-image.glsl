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

//!HOOK MAIN
//!BIND HOOKED
//!WIDTH OUTPUT.w
//!HEIGHT OUTPUT.h
//!DESC Large image coherent viewport
// Color contract: premultiplied extended sRGB float32 at MAIN. The mip
// builder already area-filters in linear light. Interpolation here must use
// that same space; magnification of original pixels uses exact texel values.
vec3 toLinear(vec3 c) {
    vec3 a=abs(c);
    return sign(c)*mix(pow((a+0.055)/1.055,vec3(2.4)),a/12.92,lessThanEqual(a,vec3(0.04045)));
}
vec3 toEncoded(vec3 c) {
    vec3 a=abs(c);
    return sign(c)*mix(1.055*pow(a,vec3(1.0/2.4))-0.055,a*12.92,lessThanEqual(a,vec3(0.0031308)));
}
vec4 linearPixel(ivec2 p) {
    vec4 c=texelFetch(HOOKED_raw,p,0);
    return vec4(toLinear(c.rgb/max(c.a,1e-20))*c.a,c.a);
}
vec4 samplePixels(vec2 p,ivec2 origin,ivec2 dimensions,bool original) {
    p=clamp(p,vec2(0.5),vec2(dimensions)-0.5);
    if(original) return texelFetch(HOOKED_raw,origin+ivec2(floor(p)),0);
    vec2 f=fract(p-0.5);ivec2 lo=ivec2(floor(p-0.5));
    ivec2 hi=min(lo+1,dimensions-1);
    vec4 c=mix(mix(linearPixel(origin+lo),linearPixel(origin+ivec2(hi.x,lo.y)),f.x),
               mix(linearPixel(origin+ivec2(lo.x,hi.y)),linearPixel(origin+hi),f.x),f.y);
    return vec4(toEncoded(c.rgb/max(c.a,1e-20))*c.a,c.a);
}
vec4 hook() {
    vec2 uv=(HOOKED_pos-vec2(center_x,center_y))/vec2(span_x,span_y)+0.5;
    vec2 edge=clamp(min(uv,1.0-uv)/fwidth(uv)+0.5,0.0,1.0);
    float coverage=edge.x*edge.y;
    vec4 rect=texelFetch(HOOKED_raw,ivec2(0,0),0);
    vec4 size=texelFetch(HOOKED_raw,ivec2(1,0),0);
    vec4 preview=texelFetch(HOOKED_raw,ivec2(2,0),0);
    rect.rgb+=texelFetch(HOOKED_raw,ivec2(4,0),0).rgb/4096.0;
    size.rgb+=texelFetch(HOOKED_raw,ivec2(5,0),0).rgb/4096.0;
    preview.rgb+=texelFetch(HOOKED_raw,ivec2(6,0),0).rgb/4096.0;
    vec2 source=(texelFetch(HOOKED_raw,ivec2(3,0),0).xy+texelFetch(HOOKED_raw,ivec2(7,0),0).xy/4096.0)*1048576.0;
    vec2 local=(uv-rect.xy)/max(vec2(rect.z,size.x),vec2(1e-20));
    if(size.y>0.0 && all(greaterThanEqual(local,vec2(0.0))) && all(lessThanEqual(local,vec2(1.0)))) {
        vec2 sourceStep=vec2(rect.z,size.x)*source/size.yz;
        bool original=all(lessThanEqual(sourceStep,vec2(1.0001))) && all(lessThanEqual(fwidth(HOOKED_pos)*source/vec2(span_x,span_y),vec2(1.001)));
        return samplePixels(local*size.yz,ivec2(0,1),ivec2(size.yz),original)*coverage;
    }
    return samplePixels(uv*preview.xy,ivec2(0,int(preview.z+0.5)),ivec2(preview.xy),false)*coverage;
}
