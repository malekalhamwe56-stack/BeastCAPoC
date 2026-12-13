#version 300 es
// 3x3 median removes isolated wrong vectors.
precision highp float;
precision highp sampler2D;
precision highp int;
uniform sampler2D uTex;
out vec4 o;
float median9(float a[9]) {
    for (int i = 1; i < 9; i++) {
        float k = a[i];
        int j = i - 1;
        while (j >= 0 && a[j] > k) { a[j + 1] = a[j]; j--; }
        a[j + 1] = k;
    }
    return a[4];
}
void main() {
    ivec2 p = ivec2(gl_FragCoord.xy);
    ivec2 last = textureSize(uTex, 0) - 1;
    float x[9]; float y[9]; float c[9];
    int n = 0;
    for (int j = -1; j <= 1; j++)
        for (int i = -1; i <= 1; i++) {
            vec4 t = texelFetch(uTex, clamp(p + ivec2(i, j), ivec2(0), last), 0);
            x[n] = t.r; y[n] = t.g; c[n] = t.b; n++;
        }
    o = vec4(median9(x), median9(y), median9(c), 1.0);
}
