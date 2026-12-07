// Runs the real ChromaShader.metal source on the CPU (via shim/metal_stdlib) against synthetic
// images. Checks the correction maths only: not Metal compilation, not the iPhone, not the glasses.
#include "ChromaShader_cpu.cpp"
#include <cstdio>

using namespace metal;

static int failures = 0;
static void check(const char *name, bool ok) {
    std::printf("%s: %s\n", ok ? "PASS" : "FAIL", name);
    if (!ok) failures++;
}

typedef float (*Level)(int x, int y);

static texture2d<float> image(int w, int h, Level level) {
    texture2d<float> t;
    t.w = w; t.h = h; t.px.resize(w * h);
    for (int y = 0; y < h; ++y)
        for (int x = 0; x < w; ++x) {
            float v = level(x, y);
            t.px[y * w + x] = float4(v, v, v, 1);
        }
    return t;
}

static ChromaUniforms make(float rx, float ry, float bx, float by, float rr = 0, float br = 0,
                           uint filter = 2, uint compare = 0) {
    ChromaUniforms u;
    u.redOffset = float2(rx, ry);
    u.blueOffset = float2(bx, by);
    u.redRadial = rr;
    u.blueRadial = br;
    u.filterMode = filter;
    u.compareMode = compare;
    return u;
}

// Renders a full frame exactly as the fragment stage would (pixel centres at +0.5).
static texture2d<float> run(const texture2d<float> &src, const ChromaUniforms &u) {
    texture2d<float> out = src;
    for (int y = 0; y < src.h; ++y)
        for (int x = 0; x < src.w; ++x)
            out.px[y * src.w + x] = chromaPixel(src, float2(x + 0.5f, y + 0.5f), u);
    return out;
}

static float at(const texture2d<float> &t, int x, int y, int c) { return t.px[y * t.w + x][c]; }

static float lineV(int x, int) { return x == 20 ? 1.f : 0.f; }
static float lineH(int, int y) { return y == 10 ? 1.f : 0.f; }
static float edge(int x, int) { return x >= 20 ? 1.f : 0.f; }
static float stripes(int x, int y) { return ((x / 3 + y / 5) % 2) ? 0.9f : 0.1f; }

int main() {
    const int W = 48, H = 24;

    // Integer shifts are exact copies, every filter.
    for (uint f = 0; f < 3; ++f) {
        auto out = run(image(W, H, lineV), make(2, 0, -3, 0, 0, 0, f));
        bool ok = at(out, 22, 5, 0) == 1 && at(out, 20, 5, 0) == 0 &&
                  at(out, 17, 5, 2) == 1 && at(out, 20, 5, 2) == 0 &&
                  at(out, 20, 5, 1) == 1;
        check(f == 0 ? "integer X shift exact (whole pixel)" : f == 1 ? "integer X shift exact (bilinear)"
                                                                   : "integer X shift exact (sharp)", ok);
    }
    {
        auto out = run(image(W, H, lineH), make(0, 2, 0, -3));
        check("integer Y shift: +y moves red down, -y moves blue up",
              at(out, 5, 12, 0) == 1 && at(out, 5, 7, 2) == 1 && at(out, 5, 10, 1) == 1);
    }

    // Half-pixel: split symmetric, nothing negative, no energy gain.
    {
        auto out = run(image(W, H, lineV), make(0.5f, 0, 0, 0));
        float a = at(out, 20, 5, 0), b = at(out, 21, 5, 0), sum = 0, lowest = 1;
        for (int x = 0; x < W; ++x) { sum += at(out, x, 5, 0); lowest = min(lowest, at(out, x, 5, 0)); }
        std::printf("      half-pixel red taps: %.4f %.4f, row sum %.4f\n", a, b, sum);
        check("half-pixel shift splits symmetrically", abs(a - b) < 1e-6f && a > 0.5f);
        check("no negative ringing", lowest >= 0);
    }

    // Overshoot clamp: a hard edge shifted by 0.3 px stays inside [0,1].
    {
        auto out = run(image(W, H, edge), make(0.3f, 0, -0.7f, 0));
        float lo = 1, hi = 0;
        for (int x = 0; x < W; ++x) for (int c = 0; c < 3; c += 2) {
            lo = min(lo, at(out, x, 5, c)); hi = max(hi, at(out, x, 5, c));
        }
        check("no halo / overshoot at hard edges", lo >= 0 && hi <= 1);
    }

    // Simulator idea from the spec: apply artificial CA, then correct it with the opposite values.
    {
        auto clean = image(W, H, stripes);
        auto aberrated = run(clean, make(-1, 1, 2, -1));          // whole-pixel misalignment
        auto restored = run(aberrated, make(1, -1, -2, 1));
        float worst = 0;
        for (int y = 3; y < H - 3; ++y) for (int x = 4; x < W - 4; ++x) for (int c = 0; c < 3; ++c)
            worst = max(worst, abs(at(restored, x, y, c) - at(clean, x, y, c)));
        check("artificial whole-pixel CA fully reversed", worst == 0);

        auto sub = run(clean, make(0.4f, 0, -0.6f, 0.3f));
        auto back = run(sub, make(-0.4f, 0, 0.6f, -0.3f));
        float before = 0, after = 0;
        for (int y = 3; y < H - 3; ++y) for (int x = 4; x < W - 4; ++x) for (int c = 0; c < 3; c += 2) {
            before = max(before, abs(at(sub, x, y, c) - at(clean, x, y, c)));
            after = max(after, abs(at(back, x, y, c) - at(clean, x, y, c)));
        }
        std::printf("      subpixel CA error before %.3f, after correction %.3f\n", before, after);
        check("artificial subpixel CA reduced by correction", after < before * 0.75f);
    }

    // Radial: zero at the centre, opposite signs on the two sides, full value at the edge.
    {
        const int RW = 101, RH = 21;
        auto src = image(RW, RH, [](int x, int) { return float(x); });   // red value = source x
        auto out = run(src, make(0, 0, 0, 0, 2.0f, 0, 1));
        float centre = at(out, 50, 10, 0) - 50;
        float left = at(out, 1, 10, 0) - 1;
        float right = at(out, 99, 10, 0) - 99;
        std::printf("      radial red displacement: left %.3f, centre %.3f, right %.3f px\n", -left, -centre, -right);
        check("radial correction is centred", abs(centre) < 0.03f);
        check("radial pushes outward on both sides", left > 1.8f && right < -1.8f);
    }

    // Compare modes.
    {
        auto src = image(W, H, lineV);
        auto orig = run(src, make(2, 0, -3, 0, 0, 0, 2, 1));
        check("'Original' is bit-identical to the input", at(orig, 20, 5, 0) == 1 && at(orig, 22, 5, 0) == 0);
        auto split = run(src, make(4, 0, 0, 0, 0, 0, 0, 2));
        check("split: left half untouched", at(split, 20, 5, 0) == 1);
        check("split: divider drawn at centre", at(split, 24, 5, 1) == 0.25f);
    }

    std::printf("\n%s (%d failure%s)\n", failures ? "SOME TESTS FAILED" : "ALL TESTS PASSED",
                failures, failures == 1 ? "" : "s");
    return failures ? 1 : 0;
}
