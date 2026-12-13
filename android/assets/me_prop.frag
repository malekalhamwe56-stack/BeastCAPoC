#version 300 es
// Lets good vectors spread to neighbours, which repairs object edges.
precision highp float;
precision highp sampler2D;
in vec2 vUv;
uniform sampler2D uPrev;
uniform sampler2D uNext;
uniform sampler2D uVectors;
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
vec2 at(vec2 offset) {
    vec2 step_ = 1.0 / vec2(textureSize(uVectors, 0));
    return (texture(uVectors, vUv + offset * step_).rg * 255.0 - 128.0) / 5.0;
}
void main() {
    px = 1.0 / vec2(textureSize(uPrev, 0));
    best = at(vec2(0.0));
    bestCost = sad(best) + 0.0008 * length(best);
    for (float d = 2.0; d <= 8.0; d *= 2.0) {
        tryVector(at(vec2(d, 0.0)));
        tryVector(at(vec2(-d, 0.0)));
        tryVector(at(vec2(0.0, d)));
        tryVector(at(vec2(0.0, -d)));
    }
    vec2 center = best;
    for (int y = -1; y <= 1; y++)
        for (int x = -1; x <= 1; x++)
            if (x != 0 || y != 0) tryVector(center + vec2(float(x), float(y)) * 0.4);
    o = vec4((best * 5.0 + 128.0) / 255.0, clamp(sad(best) * 2.0, 0.0, 1.0), 1.0);
}
