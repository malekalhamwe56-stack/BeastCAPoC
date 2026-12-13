#version 300 es
// Builds the in-between frame at time uT (0 = previous, 1 = next).
precision highp float;
precision highp sampler2D;
in vec2 vUv;
uniform sampler2D uPrev;
uniform sampler2D uNext;
uniform sampler2D uMotion;
uniform vec2 uLumaSize;
uniform float uT;
out vec4 o;
float luma(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }
void main() {
    vec3 m = texture(uMotion, vUv).rgb;
    vec2 v = (m.rg * 255.0 - 128.0) / 5.0 / uLumaSize;
    vec3 a = texture(uPrev, vUv - v * uT).rgb;
    vec3 b = texture(uNext, vUv + v * (1.0 - uT)).rgb;
    vec3 p = texture(uPrev, vUv).rgb;
    vec3 n = texture(uNext, vUv).rgb;
    float disagree = luma(abs(a - b));
    // Unreliable motion (cuts, occlusion): show the nearest real frame instead of ghosting.
    float bad = smoothstep(0.10, 0.30, max(disagree, m.b * 0.5));
    vec3 c = mix(mix(a, b, uT), uT < 0.5 ? p : n, bad);
    // Keep still overlays (subtitles, logos) from being dragged by the background.
    float still = (1.0 - smoothstep(0.015, 0.05, luma(abs(p - n)))) * smoothstep(0.02, 0.08, disagree);
    o = vec4(mix(c, mix(p, n, uT), still), 1.0);
}
