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
//!PARAM panel_count
//!TYPE DYNAMIC float
0
//!PARAM center_x2
//!TYPE DYNAMIC float
0
//!PARAM center_y2
//!TYPE DYNAMIC float
0
//!PARAM half_x2
//!TYPE DYNAMIC float
0
//!PARAM half_y2
//!TYPE DYNAMIC float
0
//!PARAM center_x3
//!TYPE DYNAMIC float
0
//!PARAM center_y3
//!TYPE DYNAMIC float
0
//!PARAM half_x3
//!TYPE DYNAMIC float
0
//!PARAM half_y3
//!TYPE DYNAMIC float
0
//!PARAM center_x4
//!TYPE DYNAMIC float
0
//!PARAM center_y4
//!TYPE DYNAMIC float
0
//!PARAM half_x4
//!TYPE DYNAMIC float
0
//!PARAM half_y4
//!TYPE DYNAMIC float
0
//!HOOK OUTPUT
//!BIND HOOKED
//!DESC Viewer menu frosted backdrop (persistent geometry uniforms)
float panel_edge(vec2 p,vec2 center,vec2 half_size) {
    vec2 q=abs(p-center*HOOKED_size)-half_size*HOOKED_size+radius;
    return length(max(q,vec2(0.0)))+min(max(q.x,q.y),0.0)-radius;
}
vec4 hook() {
    vec4 original=HOOKED_tex(HOOKED_pos);
    if (enabled<0.5) return original;
    vec2 p=HOOKED_pos*HOOKED_size;
    float edge=panel_edge(p,vec2(center_x,center_y),vec2(half_x,half_y));
    if (panel_count>=2.0) edge=min(edge,panel_edge(p,vec2(center_x2,center_y2),vec2(half_x2,half_y2)));
    if (panel_count>=3.0) edge=min(edge,panel_edge(p,vec2(center_x3,center_y3),vec2(half_x3,half_y3)));
    if (panel_count>=4.0) edge=min(edge,panel_edge(p,vec2(center_x4,center_y4),vec2(half_x4,half_y4)));
    if(edge>=0.0) return original;
    vec4 blurred=vec4(0.0);float total=0.0;
    for(int y=-3;y<=3;y++) for(int x=-3;x<=3;x++) {
        vec2 delta=vec2(float(x),float(y));float weight=exp(-dot(delta,delta)/5.0);
        blurred+=HOOKED_tex(clamp(HOOKED_pos+delta*spread/HOOKED_size,vec2(0.0),vec2(1.0)))*weight;
        total+=weight;
    }
    return mix(original,blurred/total,smoothstep(0.0,1.5,-edge));
}
