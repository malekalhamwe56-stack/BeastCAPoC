#version 300 es
// Refines the coarse vectors on the larger luma level.
precision highp float;
precision highp sampler2D;
in vec2 vUv;
uniform sampler2D uPrev;
uniform sampler2D uNext;
uniform sampler2D uCoarse;
out vec4 o;
vec2 px;
vec2 best;
float bestCost;
float sad(vec2 v) {
    float s = 0.0;
    for (int j = -1; j <= 1; j++)
        for (int i = -1; i <= 1; i++) {
            vec2 c = vUv + vec2(float(i), float(j)) * 1.5 * px;
            s += abs(texture(uPrev, c - v * 0.5 * px).r - texture(uNext, c + v * 0.5 * px).r);
        }
    return s / 9.0;
}
void tryVector(vec2 v) {
    float c = sad(v) + 0.0008 * length(v);
    if (c < bestCost) { bestCost = c; best = v; }
}
vec2 coarseAt(vec2 offset) {
    vec2 step_ = 1.0 / vec2(textureSize(uCoarse, 0));
    return (texture(uCoarse, vUv + offset * step_).rg * 255.0 - 128.0) / 5.0;
}
void main() {
    px = 1.0 / vec2(textureSize(uPrev, 0));
    best = vec2(0.0);
    bestCost = sad(best);
    tryVector(coarseAt(vec2(0.0, 0.0)));
    tryVector(coarseAt(vec2(1.0, 0.0)));
    tryVector(coarseAt(vec2(-1.0, 0.0)));
    tryVector(coarseAt(vec2(0.0, 1.0)));
    tryVector(coarseAt(vec2(0.0, -1.0)));
    for (float s = 1.0; s >= 0.4; s *= 0.5) {
        vec2 center = best;
        for (int y = -1; y <= 1; y++)
            for (int x = -1; x <= 1; x++)
                if (x != 0 || y != 0) tryVector(center + vec2(float(x), float(y)) * s);
    }
    o = vec4((best * 5.0 + 128.0) / 255.0, clamp(sad(best) * 2.0, 0.0, 1.0), 1.0);
}
