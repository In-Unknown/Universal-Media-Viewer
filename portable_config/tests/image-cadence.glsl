//!PARAM sample_ms
//!TYPE DYNAMIC float
0.0
//!HOOK OUTPUT
//!BIND HOOKED
//!DESC Test-only frame clock
vec4 hook() {
    vec2 p = HOOKED_pos * HOOKED_size;
    if (p.y > 32.0) return HOOKED_tex(HOOKED_pos);
    float n = p.x < 80.0 ? float(frame) : sample_ms;
    return vec4(mod(floor(n),256.0),mod(floor(n/256.0),256.0),mod(floor(n/65536.0),256.0),255.0)/255.0;
}
