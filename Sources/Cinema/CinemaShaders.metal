// Motion estimation, frame interpolation, sharpening and colour controls for video.
// Ported from the GLSL used by the Android build (android/assets).
#include <metal_stdlib>
using namespace metal;

struct CinemaVertex {
    float4 position [[position]];
    float2 uv;            // (0, 0) is the top-left texel
};

vertex CinemaVertex cinema_vertex(uint vid [[vertex_id]]) {
    float2 uv = float2(float((vid << 1) & 2), float(vid & 2));
    CinemaVertex out;
    out.uv = uv;
    out.position = float4(uv.x * 2.0f - 1.0f, 1.0f - uv.y * 2.0f, 0.0f, 1.0f);
    return out;
}

constexpr sampler linearClamp(address::clamp_to_edge, filter::linear);
constexpr sampler nearestClamp(address::clamp_to_edge, filter::nearest);

// rotation: quarter turns clockwise needed to show the frame upright.
fragment float4 cinema_copy(CinemaVertex in [[stage_in]],
                            texture2d<float> src [[texture(0)]],
                            constant int &rotation [[buffer(0)]]) {
    float2 uv = in.uv;
    if (rotation == 1) uv = float2(in.uv.y, 1.0f - in.uv.x);
    else if (rotation == 2) uv = 1.0f - in.uv;
    else if (rotation == 3) uv = float2(1.0f - in.uv.y, in.uv.x);
    return float4(src.sample(linearClamp, uv).rgb, 1.0f);
}

// offset: a quarter of one output texel.
fragment float4 cinema_luma(CinemaVertex in [[stage_in]],
                            texture2d<float> src [[texture(0)]],
                            constant float2 &offset [[buffer(0)]]) {
    float3 c = src.sample(linearClamp, in.uv + float2(-offset.x, -offset.y)).rgb
             + src.sample(linearClamp, in.uv + float2( offset.x, -offset.y)).rgb
             + src.sample(linearClamp, in.uv + float2(-offset.x,  offset.y)).rgb
             + src.sample(linearClamp, in.uv + float2( offset.x,  offset.y)).rgb;
    return float4(dot(c * 0.25f, float3(0.299f, 0.587f, 0.114f)));
}

// Bilateral block matching: v is the motion from the previous to the next frame, in texels.
static float sad(texture2d<float> prev, texture2d<float> next, float2 uv, float2 v, float2 px) {
    float s = 0.0f;
    for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
            float2 c = uv + float2(float(i), float(j)) * 1.5f * px;
            s += abs(prev.sample(linearClamp, c - v * 0.5f * px).r
                   - next.sample(linearClamp, c + v * 0.5f * px).r);
        }
    }
    return s / 9.0f;
}

static float2 decodeVector(float2 rg) { return (rg * 255.0f - 128.0f) / 5.0f; }

static float4 encodeVector(float2 v, float cost) {
    return float4((v * 5.0f + 128.0f) / 255.0f, clamp(cost * 2.0f, 0.0f, 1.0f), 1.0f);
}

fragment float4 cinema_coarse(CinemaVertex in [[stage_in]],
                              texture2d<float> prev [[texture(0)]],
                              texture2d<float> next [[texture(1)]]) {
    float2 px = 1.0f / float2(prev.get_width(), prev.get_height());
    float2 best = float2(0.0f);
    float bestCost = sad(prev, next, in.uv, best, px);
    for (int y = -8; y <= 8; y += 2) {
        for (int x = -8; x <= 8; x += 2) {
            float2 v = float2(float(x), float(y));
            float c = sad(prev, next, in.uv, v, px) + 0.0015f * length(v);
            if (c < bestCost) { bestCost = c; best = v; }
        }
    }
    float2 center = best;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            float2 v = center + float2(float(x), float(y));
            float c = sad(prev, next, in.uv, v, px) + 0.0015f * length(v);
            if (c < bestCost) { bestCost = c; best = v; }
        }
    }
    return encodeVector(best * 2.0f, bestCost);   // in fine-level texels
}

fragment float4 cinema_fine(CinemaVertex in [[stage_in]],
                            texture2d<float> prev [[texture(0)]],
                            texture2d<float> next [[texture(1)]],
                            texture2d<float> coarse [[texture(2)]]) {
    float2 px = 1.0f / float2(prev.get_width(), prev.get_height());
    float2 step = 1.0f / float2(coarse.get_width(), coarse.get_height());
    float2 best = float2(0.0f);
    float bestCost = sad(prev, next, in.uv, best, px);

    const float2 around[5] = { float2(0, 0), float2(1, 0), float2(-1, 0), float2(0, 1), float2(0, -1) };
    for (int i = 0; i < 5; i++) {
        float2 v = decodeVector(coarse.sample(nearestClamp, in.uv + around[i] * step).rg);
        float c = sad(prev, next, in.uv, v, px) + 0.0008f * length(v);
        if (c < bestCost) { bestCost = c; best = v; }
    }
    for (float s = 1.0f; s >= 0.4f; s *= 0.5f) {
        float2 center = best;
        for (int y = -1; y <= 1; y++) {
            for (int x = -1; x <= 1; x++) {
                if (x == 0 && y == 0) continue;
                float2 v = center + float2(float(x), float(y)) * s;
                float c = sad(prev, next, in.uv, v, px) + 0.0008f * length(v);
                if (c < bestCost) { bestCost = c; best = v; }
            }
        }
    }
    return encodeVector(best, sad(prev, next, in.uv, best, px));
}

// Lets good vectors spread to neighbours, which repairs object edges.
fragment float4 cinema_propagate(CinemaVertex in [[stage_in]],
                                 texture2d<float> prev [[texture(0)]],
                                 texture2d<float> next [[texture(1)]],
                                 texture2d<float> vectors [[texture(2)]]) {
    float2 px = 1.0f / float2(prev.get_width(), prev.get_height());
    float2 step = 1.0f / float2(vectors.get_width(), vectors.get_height());
    float2 best = decodeVector(vectors.sample(nearestClamp, in.uv).rg);
    float bestCost = sad(prev, next, in.uv, best, px) + 0.0008f * length(best);

    const float2 directions[4] = { float2(1, 0), float2(-1, 0), float2(0, 1), float2(0, -1) };
    for (float d = 2.0f; d <= 8.0f; d *= 2.0f) {
        for (int i = 0; i < 4; i++) {
            float2 v = decodeVector(vectors.sample(nearestClamp, in.uv + directions[i] * d * step).rg);
            float c = sad(prev, next, in.uv, v, px) + 0.0008f * length(v);
            if (c < bestCost) { bestCost = c; best = v; }
        }
    }
    float2 center = best;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            if (x == 0 && y == 0) continue;
            float2 v = center + float2(float(x), float(y)) * 0.4f;
            float c = sad(prev, next, in.uv, v, px) + 0.0008f * length(v);
            if (c < bestCost) { bestCost = c; best = v; }
        }
    }
    return encodeVector(best, sad(prev, next, in.uv, best, px));
}

static float median9(thread float *a) {
    for (int i = 1; i < 9; i++) {
        float k = a[i];
        int j = i - 1;
        while (j >= 0 && a[j] > k) { a[j + 1] = a[j]; j--; }
        a[j + 1] = k;
    }
    return a[4];
}

fragment float4 cinema_median(CinemaVertex in [[stage_in]],
                              texture2d<float> src [[texture(0)]]) {
    int2 p = int2(in.position.xy);
    int2 last = int2(src.get_width(), src.get_height()) - 1;
    float x[9], y[9], c[9];
    int n = 0;
    for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
            float4 t = src.read(uint2(clamp(p + int2(i, j), int2(0), last)));
            x[n] = t.r; y[n] = t.g; c[n] = t.b; n++;
        }
    }
    return float4(median9(x), median9(y), median9(c), 1.0f);
}

struct InterpUniforms {
    float2 lumaSize;
    float t;              // 0 previous frame, 1 next frame
    float unused;
};

static float brightnessOf(float3 c) { return dot(c, float3(0.299f, 0.587f, 0.114f)); }

fragment float4 cinema_interpolate(CinemaVertex in [[stage_in]],
                                   texture2d<float> prev [[texture(0)]],
                                   texture2d<float> next [[texture(1)]],
                                   texture2d<float> motion [[texture(2)]],
                                   constant InterpUniforms &u [[buffer(0)]]) {
    float3 m = motion.sample(linearClamp, in.uv).rgb;
    float2 v = decodeVector(m.rg) / u.lumaSize;
    float3 a = prev.sample(linearClamp, in.uv - v * u.t).rgb;
    float3 b = next.sample(linearClamp, in.uv + v * (1.0f - u.t)).rgb;
    float3 p = prev.sample(linearClamp, in.uv).rgb;
    float3 n = next.sample(linearClamp, in.uv).rgb;
    float disagree = brightnessOf(abs(a - b));
    // Unreliable motion (cuts, occlusion): show the nearest real frame instead of ghosting.
    float bad = smoothstep(0.10f, 0.30f, max(disagree, m.b * 0.5f));
    float3 nearest = u.t < 0.5f ? p : n;
    float3 c = mix(mix(a, b, u.t), nearest, bad);
    // Keep still overlays (subtitles, logos) from being dragged by the background.
    float still = (1.0f - smoothstep(0.015f, 0.05f, brightnessOf(abs(p - n))))
                * smoothstep(0.02f, 0.08f, disagree);
    return float4(mix(c, mix(p, n, u.t), still), 1.0f);
}

struct PresentUniforms {
    float2 texel;
    float sharpness, brightness, contrast, saturation, warmth, gamma;
};

fragment float4 cinema_present(CinemaVertex in [[stage_in]],
                               texture2d<float> src [[texture(0)]],
                               constant PresentUniforms &u [[buffer(0)]]) {
    float3 c = src.sample(linearClamp, in.uv).rgb;
    float3 n = src.sample(linearClamp, in.uv - float2(0.0f, u.texel.y)).rgb;
    float3 s = src.sample(linearClamp, in.uv + float2(0.0f, u.texel.y)).rgb;
    float3 e = src.sample(linearClamp, in.uv + float2(u.texel.x, 0.0f)).rgb;
    float3 w = src.sample(linearClamp, in.uv - float2(u.texel.x, 0.0f)).rgb;
    float3 mn = min(c, min(min(n, s), min(e, w)));
    float3 mx = max(c, max(max(n, s), max(e, w)));
    float3 amp = sqrt(clamp(min(mn, 1.0f - mx) / max(mx, float3(0.0001f)), 0.0f, 1.0f));
    float3 k = -amp * (0.2f * u.sharpness);
    c = clamp((c + (n + s + e + w) * k) / (1.0f + 4.0f * k), 0.0f, 1.0f);

    c = pow(c, float3(1.0f / u.gamma));
    c = (c - 0.5f) * u.contrast + 0.5f + u.brightness;
    c = mix(float3(dot(c, float3(0.2126f, 0.7152f, 0.0722f))), c, u.saturation);
    c *= float3(1.0f + 0.12f * u.warmth, 1.0f, 1.0f - 0.12f * u.warmth);
    return float4(clamp(c, 0.0f, 1.0f), 1.0f);
}
