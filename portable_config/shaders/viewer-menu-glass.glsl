//!PARAM enabled
//!TYPE DYNAMIC float
0
//!PARAM center_x
//!TYPE DYNAMIC float
0
//!PARAM center_y
//!TYPE DYNAMIC float
0
//!PARAM half_x
//!TYPE DYNAMIC float
0
//!PARAM half_y
//!TYPE DYNAMIC float
0
//!PARAM radius
//!TYPE DYNAMIC float
9
//!PARAM spread
//!TYPE DYNAMIC float
3
//!HOOK OUTPUT
//!BIND HOOKED
//!DESC Viewer menu frosted backdrop (persistent geometry uniforms)
vec4 hook() {
    vec4 original=HOOKED_tex(HOOKED_pos);
    if (enabled<0.5) return original;
    vec2 p=HOOKED_pos*HOOKED_size;
    vec2 q=abs(p-vec2(center_x,center_y)*HOOKED_size)-vec2(half_x,half_y)*HOOKED_size+radius;
    float edge=length(max(q,vec2(0.0)))+min(max(q.x,q.y),0.0)-radius;
    if(edge>=0.0) return original;
    vec4 blurred=vec4(0.0);float total=0.0;
    for(int y=-3;y<=3;y++) for(int x=-3;x<=3;x++) {
        vec2 delta=vec2(float(x),float(y));float weight=exp(-dot(delta,delta)/5.0);
        blurred+=HOOKED_tex(clamp(HOOKED_pos+delta*spread/HOOKED_size,vec2(0.0),vec2(1.0)))*weight;
        total+=weight;
    }
    return mix(original,blurred/total,smoothstep(0.0,1.5,-edge));
}
