package app.xrcinema;

import android.content.res.AssetManager;
import android.graphics.SurfaceTexture;
import android.opengl.GLES11Ext;
import android.opengl.GLES30;
import android.opengl.GLSurfaceView;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import android.view.Surface;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.concurrent.atomic.AtomicInteger;

import javax.microedition.khronos.egl.EGLConfig;
import javax.microedition.khronos.opengles.GL10;

/** Source frames -> motion estimation -> in-between frame -> sharpen and colour -> display. */
final class VideoRenderer implements GLSurfaceView.Renderer {
    interface Listener {
        void onSourceSurface(VideoRenderer r, SurfaceTexture texture, Surface surface);
        void onStats(float outputFps, float sourceFps);
        void onError(String message);
    }

    private static final class Target {
        int tex, fbo, w, h;
    }

    private final AssetManager assets;
    private final Listener listener;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final AtomicInteger pending = new AtomicInteger();

    private volatile int srcW = 1920, srcH = 1080;
    private volatile boolean skipRepeats;

    private int oesTex;
    private SurfaceTexture surfaceTexture;
    private final float[] stMatrix = new float[16];

    private int copyP, lumaP, diffP, coarseP, fineP, propP, medianP, interpP, presentP;
    private final Target[] frame = new Target[3];
    private final Target[] lumaBig = new Target[3];
    private final Target[] lumaSmall = new Target[3];
    private Target mvCoarse, mvFine, mvProp, mvSmooth, diffT, mid;
    private final ByteBuffer diffPixels = ByteBuffer.allocateDirect(16 * 9 * 4).order(ByteOrder.nativeOrder());

    private int surfaceW, surfaceH;
    private int allocW, allocH;
    private int prev = 0, cur = 1, spare = 2;
    private int history;
    private boolean motionValid;
    private long lastStamp;
    private double interval = 1.0 / 30;
    private long phaseStart;

    private long statsStart;
    private int drawn, received;
    private boolean broken;

    VideoRenderer(AssetManager assets, Listener listener) {
        this.assets = assets;
        this.listener = listener;
    }

    void setSourceSize(int w, int h) {
        if (w > 0 && h > 0) {
            srcW = w;
            srcH = h;
        }
    }

    /** Web pages redraw identical frames; local files do not, so only the web needs the check. */
    void setSkipRepeats(boolean on) {
        skipRepeats = on;
    }

    @Override
    public void onSurfaceCreated(GL10 gl, EGLConfig config) {
        try {
            String vert = load("quad.vert");
            copyP = program(vert, load("copy.frag"));
            lumaP = program(vert, load("luma.frag"));
            diffP = program(vert, load("diff.frag"));
            coarseP = program(vert, load("me_coarse.frag"));
            fineP = program(vert, load("me_fine.frag"));
            propP = program(vert, load("me_prop.frag"));
            medianP = program(vert, load("median.frag"));
            interpP = program(vert, load("interp.frag"));
            presentP = program(vert, load("present.frag"));
        } catch (Exception e) {
            fail("GL: " + e.getMessage());
            return;
        }
        int[] t = new int[1];
        GLES30.glGenTextures(1, t, 0);
        oesTex = t[0];
        GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oesTex);
        params(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES30.GL_LINEAR);

        allocW = allocH = 0;
        surfaceTexture = new SurfaceTexture(oesTex);
        surfaceTexture.setOnFrameAvailableListener(new SurfaceTexture.OnFrameAvailableListener() {
            @Override
            public void onFrameAvailable(SurfaceTexture st) {
                pending.incrementAndGet();
            }
        });
        final SurfaceTexture st = surfaceTexture;
        main.post(new Runnable() {
            @Override
            public void run() {
                listener.onSourceSurface(VideoRenderer.this, st, new Surface(st));
            }
        });
    }

    @Override
    public void onSurfaceChanged(GL10 gl, int width, int height) {
        surfaceW = width;
        surfaceH = height;
    }

    @Override
    public void onDrawFrame(GL10 gl) {
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, 0);
        GLES30.glViewport(0, 0, surfaceW, surfaceH);
        GLES30.glClearColor(0, 0, 0, 1);
        GLES30.glClear(GLES30.GL_COLOR_BUFFER_BIT);
        if (broken || surfaceTexture == null) return;

        allocate();
        long now = System.nanoTime();
        int n = pending.getAndSet(0);
        if (n > 0) {
            for (int i = 0; i < n; i++) surfaceTexture.updateTexImage();
            surfaceTexture.getTransformMatrix(stMatrix);
            ingest(surfaceTexture.getTimestamp(), now);
        }
        report(now);
        if (history == 0) return;

        // Fit the picture inside the display.
        float aspect = (float) srcW / srcH;
        int vw = surfaceW, vh = Math.round(surfaceW / aspect);
        if (vh > surfaceH) {
            vh = surfaceH;
            vw = Math.round(surfaceH * aspect);
        }
        if (mid == null || mid.w != vw || mid.h != vh) {
            release(mid);
            mid = target(vw, vh, GLES30.GL_RGBA8, GLES30.GL_LINEAR);
        }

        float t = 1f;
        if (Tuning.smooth && motionValid && interval > 1.0 / 90 && interval < 1.0 / 15) {
            t = (float) Math.max(0, Math.min(1, (now - phaseStart) / 1e9 / interval));
        }

        use(interpP, mid);
        bind(interpP, "uPrev", 0, frame[history > 1 ? prev : cur].tex);
        bind(interpP, "uNext", 1, frame[cur].tex);
        bind(interpP, "uMotion", 2, mvSmooth.tex);
        GLES30.glUniform2f(loc(interpP, "uLumaSize"), lumaBig[0].w, lumaBig[0].h);
        GLES30.glUniform1f(loc(interpP, "uT"), t);
        draw();

        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, 0);
        GLES30.glViewport((surfaceW - vw) / 2, (surfaceH - vh) / 2, vw, vh);
        GLES30.glUseProgram(presentP);
        bind(presentP, "uTex", 0, mid.tex);
        GLES30.glUniform2f(loc(presentP, "uTexel"), 1f / vw, 1f / vh);
        GLES30.glUniform1f(loc(presentP, "uSharp"), Tuning.sharp);
        GLES30.glUniform1f(loc(presentP, "uBright"), Tuning.bright);
        GLES30.glUniform1f(loc(presentP, "uContrast"), Tuning.contrast);
        GLES30.glUniform1f(loc(presentP, "uSat"), Tuning.sat);
        GLES30.glUniform1f(loc(presentP, "uWarm"), Tuning.warm);
        GLES30.glUniform1f(loc(presentP, "uGamma"), Tuning.gamma);
        draw();
        drawn++;
    }

    /** Takes a new source frame into the history unless it repeats the last one. */
    private void ingest(long stamp, long now) {
        use(copyP, frame[spare]);
        GLES30.glActiveTexture(GLES30.GL_TEXTURE0);
        GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oesTex);
        GLES30.glUniform1i(loc(copyP, "uTex"), 0);
        GLES30.glUniformMatrix4fv(loc(copyP, "uST"), 1, false, stMatrix, 0);
        draw();
        luma(frame[spare], lumaBig[spare]);
        luma(lumaBig[spare], lumaSmall[spare]);

        if (skipRepeats && history > 0 && isDuplicate()) return;

        int old = prev;
        prev = cur;
        cur = spare;
        spare = old;
        history = Math.min(2, history + 1);
        received++;

        double step = (stamp - lastStamp) / 1e9;
        if (step <= 0 || step > 1) step = (now - phaseStart) / 1e9;
        lastStamp = stamp;
        if (step > 0.005 && step < 0.1) interval += 0.2 * (step - interval);

        // A steady clock that follows frame arrival without copying its jitter.
        long expected = phaseStart + (long) (interval * 1e9);
        long error = now - expected;
        phaseStart = Math.abs(error) > interval * 1e9 ? now : expected + error / 8;

        motionValid = false;
        if (history == 2 && Tuning.smooth && interval > 1.0 / 90) {
            estimateMotion();
            motionValid = true;
        }
    }

    private boolean isDuplicate() {
        use(diffP, diffT);
        bind(diffP, "uA", 0, lumaBig[cur].tex);
        bind(diffP, "uB", 1, lumaBig[spare].tex);
        draw();
        diffPixels.position(0);
        GLES30.glReadPixels(0, 0, 16, 9, GLES30.GL_RGBA, GLES30.GL_UNSIGNED_BYTE, diffPixels);
        for (int i = 0; i < 16 * 9; i++) {
            if ((diffPixels.get(i * 4) & 0xff) > 1) return false;
        }
        return true;
    }

    private void estimateMotion() {
        use(coarseP, mvCoarse);
        bind(coarseP, "uPrev", 0, lumaSmall[prev].tex);
        bind(coarseP, "uNext", 1, lumaSmall[cur].tex);
        draw();
        use(fineP, mvFine);
        bind(fineP, "uPrev", 0, lumaBig[prev].tex);
        bind(fineP, "uNext", 1, lumaBig[cur].tex);
        bind(fineP, "uCoarse", 2, mvCoarse.tex);
        draw();
        use(propP, mvProp);
        bind(propP, "uPrev", 0, lumaBig[prev].tex);
        bind(propP, "uNext", 1, lumaBig[cur].tex);
        bind(propP, "uVectors", 2, mvFine.tex);
        draw();
        use(medianP, mvSmooth);
        bind(medianP, "uTex", 0, mvProp.tex);
        draw();
    }

    private void luma(Target from, Target to) {
        use(lumaP, to);
        bind(lumaP, "uTex", 0, from.tex);
        GLES30.glUniform2f(loc(lumaP, "uStep"), 0.25f / to.w, 0.25f / to.h);
        draw();
    }

    private void allocate() {
        int w = srcW, h = srcH;
        float scale = Math.min(1f, Math.min(1920f / w, 1200f / h));
        w = Math.max(2, Math.round(w * scale));
        h = Math.max(2, Math.round(h * scale));
        if (w == allocW && h == allocH) return;
        allocW = w;
        allocH = h;
        int bw = 320, bh = Math.max(36, Math.min(640, Math.round(320f * h / w)));
        for (int i = 0; i < 3; i++) {
            release(frame[i]);
            release(lumaBig[i]);
            release(lumaSmall[i]);
            frame[i] = target(w, h, GLES30.GL_RGBA8, GLES30.GL_LINEAR);
            lumaBig[i] = target(bw, bh, GLES30.GL_R8, GLES30.GL_LINEAR);
            lumaSmall[i] = target(bw / 2, bh / 2, GLES30.GL_R8, GLES30.GL_LINEAR);
        }
        release(mvCoarse);
        release(mvFine);
        release(mvProp);
        release(mvSmooth);
        release(diffT);
        mvCoarse = target(bw / 4, bh / 4, GLES30.GL_RGBA8, GLES30.GL_NEAREST);
        mvFine = target(bw / 2, bh / 2, GLES30.GL_RGBA8, GLES30.GL_NEAREST);
        mvProp = target(bw / 2, bh / 2, GLES30.GL_RGBA8, GLES30.GL_NEAREST);
        mvSmooth = target(bw / 2, bh / 2, GLES30.GL_RGBA8, GLES30.GL_LINEAR);
        diffT = target(16, 9, GLES30.GL_RGBA8, GLES30.GL_NEAREST);
        history = 0;
        motionValid = false;
    }

    private void report(long now) {
        if (statsStart == 0) statsStart = now;
        double s = (now - statsStart) / 1e9;
        if (s < 1) return;
        final float out = (float) (drawn / s), in = (float) (received / s);
        drawn = 0;
        received = 0;
        statsStart = now;
        main.post(new Runnable() {
            @Override
            public void run() {
                listener.onStats(out, in);
            }
        });
    }

    private void fail(final String message) {
        broken = true;
        Log.e("XRCinema", message);
        main.post(new Runnable() {
            @Override
            public void run() {
                listener.onError(message);
            }
        });
    }

    private static void params(int kind, int filter) {
        GLES30.glTexParameteri(kind, GLES30.GL_TEXTURE_MIN_FILTER, filter);
        GLES30.glTexParameteri(kind, GLES30.GL_TEXTURE_MAG_FILTER, filter);
        GLES30.glTexParameteri(kind, GLES30.GL_TEXTURE_WRAP_S, GLES30.GL_CLAMP_TO_EDGE);
        GLES30.glTexParameteri(kind, GLES30.GL_TEXTURE_WRAP_T, GLES30.GL_CLAMP_TO_EDGE);
    }

    private static Target target(int w, int h, int format, int filter) {
        Target t = new Target();
        t.w = w;
        t.h = h;
        int[] id = new int[1];
        GLES30.glGenTextures(1, id, 0);
        t.tex = id[0];
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, t.tex);
        GLES30.glTexStorage2D(GLES30.GL_TEXTURE_2D, 1, format, w, h);
        params(GLES30.GL_TEXTURE_2D, filter);
        GLES30.glGenFramebuffers(1, id, 0);
        t.fbo = id[0];
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, t.fbo);
        GLES30.glFramebufferTexture2D(GLES30.GL_FRAMEBUFFER, GLES30.GL_COLOR_ATTACHMENT0,
                GLES30.GL_TEXTURE_2D, t.tex, 0);
        GLES30.glClear(GLES30.GL_COLOR_BUFFER_BIT);
        return t;
    }

    private static void release(Target t) {
        if (t == null) return;
        GLES30.glDeleteTextures(1, new int[]{t.tex}, 0);
        GLES30.glDeleteFramebuffers(1, new int[]{t.fbo}, 0);
    }

    private static void use(int program, Target to) {
        GLES30.glBindFramebuffer(GLES30.GL_FRAMEBUFFER, to.fbo);
        GLES30.glViewport(0, 0, to.w, to.h);
        GLES30.glUseProgram(program);
    }

    private static int loc(int program, String name) {
        return GLES30.glGetUniformLocation(program, name);
    }

    private static void bind(int program, String name, int unit, int tex) {
        GLES30.glActiveTexture(GLES30.GL_TEXTURE0 + unit);
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, tex);
        GLES30.glUniform1i(loc(program, name), unit);
    }

    private static void draw() {
        GLES30.glDrawArrays(GLES30.GL_TRIANGLES, 0, 3);
    }

    private String load(String name) throws IOException {
        InputStream in = assets.open(name);
        try {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[4096];
            int n;
            while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
            return out.toString("UTF-8");
        } finally {
            in.close();
        }
    }

    private static int program(String vert, String frag) {
        int p = GLES30.glCreateProgram();
        GLES30.glAttachShader(p, shader(GLES30.GL_VERTEX_SHADER, vert));
        GLES30.glAttachShader(p, shader(GLES30.GL_FRAGMENT_SHADER, frag));
        GLES30.glLinkProgram(p);
        int[] ok = new int[1];
        GLES30.glGetProgramiv(p, GLES30.GL_LINK_STATUS, ok, 0);
        if (ok[0] == 0) throw new IllegalStateException(GLES30.glGetProgramInfoLog(p));
        return p;
    }

    private static int shader(int type, String source) {
        int s = GLES30.glCreateShader(type);
        GLES30.glShaderSource(s, source);
        GLES30.glCompileShader(s);
        int[] ok = new int[1];
        GLES30.glGetShaderiv(s, GLES30.GL_COMPILE_STATUS, ok, 0);
        if (ok[0] == 0) throw new IllegalStateException(GLES30.glGetShaderInfoLog(s));
        return s;
    }
}
