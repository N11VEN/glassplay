//!HOOK MAIN
//!BIND HOOKED
//!DESC FidelityFX Contrast Adaptive Sharpening (Mobile-Optimized)

#define SHARPNESS 0.45

float getLuma(vec3 rgb) {
    return dot(rgb, vec3(0.299, 0.587, 0.114));
}

vec4 hook() {
    vec4 center = HOOKED_tex(HOOKED_pos);
    vec2 px = HOOKED_pt;

    vec3 n = HOOKED_tex(HOOKED_pos + vec2(0.0, -px.y)).rgb;
    vec3 s = HOOKED_tex(HOOKED_pos + vec2(0.0, px.y)).rgb;
    vec3 w = HOOKED_tex(HOOKED_pos + vec2(-px.x, 0.0)).rgb;
    vec3 e = HOOKED_tex(HOOKED_pos + vec2(px.x, 0.0)).rgb;

    float lc = getLuma(center.rgb);
    float ln = getLuma(n);
    float ls = getLuma(s);
    float lw = getLuma(w);
    float le = getLuma(e);

    float minL = min(lc, min(min(ln, ls), min(lw, le)));
    float maxL = max(lc, max(max(ln, ls), max(lw, le)));
    float range = maxL - minL;

    float amp = clamp(min(minL, 1.0 - maxL) / max(maxL, 0.001), 0.0, 1.0);
    float weight = -sqrt(amp) * mix(0.08, 0.16, SHARPNESS) * smoothstep(0.0, 0.25, range);

    vec3 outRgb = (center.rgb + (n + s + w + e) * weight) / (1.0 + 4.0 * weight);
    return vec4(clamp(outRgb, 0.0, 1.0), center.a);
}
