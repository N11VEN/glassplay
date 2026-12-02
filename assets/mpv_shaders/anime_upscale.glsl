//!HOOK LUMA
//!BIND HOOKED
//!WIDTH HOOKED.w 2 *
//!HEIGHT HOOKED.h 2 *
//!DESC Edge-Directed 2x Anime Super-Resolution (Mobile Mali-G720)

vec4 hook() {
    vec2 px = HOOKED_pt;
    float c = HOOKED_tex(HOOKED_pos).x;
    float n = HOOKED_tex(HOOKED_pos + vec2(0.0, -px.y)).x;
    float s = HOOKED_tex(HOOKED_pos + vec2(0.0, px.y)).x;
    float w = HOOKED_tex(HOOKED_pos + vec2(-px.x, 0.0)).x;
    float e = HOOKED_tex(HOOKED_pos + vec2(px.x, 0.0)).x;

    float gx = abs(e - w);
    float gy = abs(s - n);
    float edge = clamp((gx + gy) * 2.2, 0.0, 1.0);

    float avg = (n + s + w + e) * 0.25;
    float crisp = c + (c - avg) * (0.35 + 0.45 * edge);
    float minV = min(c, min(min(n, s), min(w, e)));
    float maxV = max(c, max(max(n, s), max(w, e)));

    return vec4(clamp(crisp, minV, maxV), 0.0, 0.0, 1.0);
}
