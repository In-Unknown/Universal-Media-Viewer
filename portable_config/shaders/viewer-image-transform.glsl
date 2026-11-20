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
//!PARAM source_alpha
//!TYPE int
0

//!HOOK MAIN
//!BIND HOOKED
//!WIDTH OUTPUT.w
//!HEIGHT OUTPUT.h
//!DESC Viewer subpixel image transform
vec4 hook() {
    // Keep mpv's source crop and destination rectangle fixed. The original
    // image texture is sampled with one coherent floating-point transform.
    vec2 uv = (HOOKED_pos - vec2(center_x, center_y)) / vec2(span_x, span_y) + 0.5;
    vec2 pixel = fwidth(uv);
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
    // Alpha-bearing sources already have a native premultiplied MAIN path.
    if (source_alpha != 0) {
        vec2 edge = clamp(min(uv, 1.0-uv) / pixel + 0.5, 0.0, 1.0);
        color *= edge.x * edge.y;
    }
    return color;
}

//!HOOK PREOUTPUT
//!WHEN source_alpha 0 =
//!BIND HOOKED
//!COMPONENTS 4
//!DESC Viewer image coverage over native canvas
vec4 hook() {
    // Still in the camera's unrotated viewport, but now in target RGB.
    vec2 uv = (HOOKED_pos - vec2(center_x, center_y)) / vec2(span_x, span_y) + 0.5;
    vec2 edge = clamp(min(uv, 1.0-uv) / fwidth(uv) + 0.5, 0.0, 1.0);
    float coverage = edge.x * edge.y;
    vec4 c = HOOKED_tex(HOOKED_pos);
    // An opaque source retains its "no alpha" metadata with COMPONENTS 4;
    // provide premultiplied RGB for the native background blend ourselves.
    return vec4(c.rgb * coverage, coverage);
}
