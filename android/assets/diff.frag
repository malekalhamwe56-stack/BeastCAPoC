#version 300 es
// Largest luma change per cell of a 16x9 grid: finds duplicated source frames.
precision highp float;
precision highp sampler2D;
precision highp int;
uniform sampler2D uA;
uniform sampler2D uB;
out vec4 o;
void main() {
    ivec2 size = textureSize(uA, 0);
    ivec2 cell = ivec2(gl_FragCoord.xy);
    ivec2 lo = cell * size / ivec2(16, 9);
    ivec2 hi = (cell + 1) * size / ivec2(16, 9);
    float m = 0.0;
    for (int y = lo.y; y < hi.y; y++)
        for (int x = lo.x; x < hi.x; x++)
            m = max(m, abs(texelFetch(uA, ivec2(x, y), 0).r - texelFetch(uB, ivec2(x, y), 0).r));
    o = vec4(m);
}
