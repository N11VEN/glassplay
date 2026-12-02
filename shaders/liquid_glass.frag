#version 460 core

#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;
uniform float uRadius;
uniform float uTime;
uniform float uIntensity;
uniform vec4 uTint;

out vec4 fragColor;

float sdRoundedBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + vec2(r);
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

void main() {
  vec2 pos = FlutterFragCoord().xy;
  vec2 halfSize = max(uSize * 0.5, vec2(1.0));
  float r = min(uRadius, min(halfSize.x, halfSize.y));
  vec2 centered = pos - halfSize;

  float d = sdRoundedBox(centered, halfSize - vec2(0.5), r);
  float inside = 1.0 - smoothstep(-1.0, 0.75, d);

  if (inside <= 0.001) {
    fragColor = vec4(0.0);
    return;
  }

  vec2 uv = pos / max(uSize, vec2(1.0));
  vec2 n = normalize(centered / max(halfSize, vec2(1.0)) + vec2(0.0001));

  // Luminous Fresnel rim
  float edgeBand = 1.0 - smoothstep(0.0, 3.2, -d);
  float innerGlow = 1.0 - smoothstep(0.0, 18.0, -d);

  // Top-left primary specular & bottom-right counter-reflection
  float topLeft = clamp(dot(n, normalize(vec2(-0.72, -0.70))), 0.0, 1.0);
  float bottomRight = clamp(dot(n, normalize(vec2(0.70, 0.72))), 0.0, 1.0);

  // Subtle chromatic dispersion along the glass bevel
  vec3 prism = vec3(
    0.72 + 0.28 * topLeft,
    0.92 + 0.08 * (topLeft + bottomRight),
    1.0
  );
  vec3 cyanRim = vec3(0.45, 0.92, 1.0) * pow(topLeft, 1.4);
  vec3 violetRim = vec3(0.66, 0.58, 1.0) * pow(bottomRight, 1.8) * 0.65;

  // Curved caustic sheen across upper surface
  float wave = sin(uv.x * 3.14159 + uTime * 0.65) * 0.06;
  float caustic = smoothstep(0.55, 0.0, uv.y + wave) * 0.14 * uIntensity;

  vec3 baseRgb = uTint.rgb + vec3(caustic) + innerGlow * vec3(0.12, 0.18, 0.26) * uIntensity;
  vec3 rimRgb = (prism * 0.42 + cyanRim * 0.75 + violetRim) * edgeBand * uIntensity;

  vec3 finalRgb = clamp(baseRgb + rimRgb, 0.0, 1.0);
  float alpha = clamp(uTint.a + edgeBand * 0.42 * uIntensity + caustic * 0.5, 0.0, 1.0) * inside;

  fragColor = vec4(finalRgb * alpha, alpha);
}
