#version 300 es
// Bilateral block matching on the small luma level. Vector = motion from previous to next frame.
precision highp float;
precision highp sampler2D;
in vec2 vUv;
uniform sampler2D uPrev;
uniform sampler2D uNext;
out vec4 o;
vec2 px;
float sad(vec2 v) {
    float s = 0.0;
    for (int j = -1; j <= 1; j++)
        for (int i = -1; i <= 1; i++) {
            vec2 c = vUv + vec2(float(i), float(j)) * 1.5 * px;
            s += abs(texture(uPrev, c - v * 0.5 * px).r - texture(uNext, c + v * 0.5 * px).r);
        }
    return s / 9.0;
}
void main() {
    px = 1.0 / vec2(textureSize(uPrev, 0));
    vec2 best = vec2(0.0);
    float bestCost = sad(best);
    for (int y = -8; y <= 8; y += 2)
        for (int x = -8; x <= 8; x += 2) {
            vec2 v = vec2(float(x), float(y));
            float c = sad(v) + 0.0015 * length(v);
            if (c < bestCost) { bestCost = c; best = v; }
        }
    vec2 center = best;
    for (int y = -1; y <= 1; y++)
        for (int x = -1; x <= 1; x++) {
            vec2 v = center + vec2(float(x), float(y));
            float c = sad(v) + 0.0015 * length(v);
            if (c < bestCost) { bestCost = c; best = v; }
        }
    vec2 fineUnits = best * 2.0;
    o = vec4((fineUnits * 5.0 + 128.0) / 255.0, clamp(bestCost * 2.0, 0.0, 1.0), 1.0);
}
