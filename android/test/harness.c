/* Runs the app's own GLSL files on two still frames with a real GLES 3 compiler. */
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl3.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct { GLuint tex, fbo; int w, h; } Target;

static char *slurp(const char *name) {
    char path[512]; snprintf(path, sizeof path, "../assets/%s", name);
    FILE *f = fopen(path, "rb"); if (!f) { perror(path); exit(1); }
    fseek(f, 0, SEEK_END); long n = ftell(f); rewind(f);
    char *s = calloc(n + 1, 1); if (fread(s, 1, n, f) != (size_t)n) exit(1); fclose(f); return s;
}
static GLuint shader(GLenum type, const char *name) {
    char *src = slurp(name); const char *p = src;
    GLuint s = glCreateShader(type); glShaderSource(s, 1, &p, NULL); glCompileShader(s);
    GLint ok; glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
    if (!ok) { char log[4096]; glGetShaderInfoLog(s, sizeof log, NULL, log); printf("%s: %s\n", name, log); exit(1); }
    free(src); return s;
}
static GLuint program(const char *frag) {
    GLuint p = glCreateProgram();
    glAttachShader(p, shader(GL_VERTEX_SHADER, "quad.vert"));
    glAttachShader(p, shader(GL_FRAGMENT_SHADER, frag));
    glLinkProgram(p);
    GLint ok; glGetProgramiv(p, GL_LINK_STATUS, &ok); if (!ok) { printf("link %s\n", frag); exit(1); }
    return p;
}
static Target target(int w, int h, GLenum fmt, GLenum filter) {
    Target t = {0, 0, w, h};
    glGenTextures(1, &t.tex); glBindTexture(GL_TEXTURE_2D, t.tex);
    glTexStorage2D(GL_TEXTURE_2D, 1, fmt, w, h);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, filter);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, filter);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    glGenFramebuffers(1, &t.fbo); glBindFramebuffer(GL_FRAMEBUFFER, t.fbo);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, t.tex, 0);
    return t;
}
static void use(GLuint p, Target t) { glBindFramebuffer(GL_FRAMEBUFFER, t.fbo); glViewport(0, 0, t.w, t.h); glUseProgram(p); }
static void bindt(GLuint p, const char *n, int unit, GLuint tex) {
    glActiveTexture(GL_TEXTURE0 + unit); glBindTexture(GL_TEXTURE_2D, tex); glUniform1i(glGetUniformLocation(p, n), unit);
}
static void draw(void) { glDrawArrays(GL_TRIANGLES, 0, 3); }

int main(int argc, char **argv) {
    if (argc != 7) { fprintf(stderr, "prev next w h outprefix t\n"); return 2; }
    int w = atoi(argv[3]), h = atoi(argv[4]); float t = atof(argv[6]);
    PFNEGLGETPLATFORMDISPLAYEXTPROC get = (void *)eglGetProcAddress("eglGetPlatformDisplayEXT");
    EGLDisplay d = get(EGL_PLATFORM_SURFACELESS_MESA, EGL_DEFAULT_DISPLAY, NULL);
    if (!eglInitialize(d, NULL, NULL)) { puts("no egl"); return 1; }
    eglBindAPI(EGL_OPENGL_ES_API);
    EGLint ca[] = {EGL_CONTEXT_CLIENT_VERSION, 3, EGL_NONE};
    EGLContext c = eglCreateContext(d, EGL_NO_CONFIG_KHR, EGL_NO_CONTEXT, ca);
    if (!eglMakeCurrent(d, EGL_NO_SURFACE, EGL_NO_SURFACE, c)) { puts("no context"); return 1; }

    /* copy.frag needs an Android external texture, so only check that the others build and run. */
    GLuint lumaP = program("luma.frag"), diffP = program("diff.frag"), coarseP = program("me_coarse.frag"),
           fineP = program("me_fine.frag"), medianP = program("median.frag"), interpP = program("interp.frag"),
           presentP = program("present.frag"), propP = program("me_prop.frag");
    int bw = 320, bh = (int)lround(320.0 * h / w);
    Target frame[2], big[2], small[2];
    unsigned char *buf = malloc((size_t)w * h * 4);
    for (int i = 0; i < 2; i++) {
        frame[i] = target(w, h, GL_RGBA8, GL_LINEAR);
        big[i] = target(bw, bh, GL_R8, GL_LINEAR);
        small[i] = target(bw / 2, bh / 2, GL_R8, GL_LINEAR);
        FILE *f = fopen(argv[1 + i], "rb"); if (!f || fread(buf, 4, (size_t)w * h, f) != (size_t)w * h) return 1; fclose(f);
        glBindTexture(GL_TEXTURE_2D, frame[i].tex);
        glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, w, h, GL_RGBA, GL_UNSIGNED_BYTE, buf);
        use(lumaP, big[i]); bindt(lumaP, "uTex", 0, frame[i].tex);
        glUniform2f(glGetUniformLocation(lumaP, "uStep"), 0.25f / bw, 0.25f / bh); draw();
        use(lumaP, small[i]); bindt(lumaP, "uTex", 0, big[i].tex);
        glUniform2f(glGetUniformLocation(lumaP, "uStep"), 0.25f / small[i].w, 0.25f / small[i].h); draw();
    }
    Target diffT = target(16, 9, GL_RGBA8, GL_NEAREST), mvC = target(bw / 4, bh / 4, GL_RGBA8, GL_NEAREST),
           mvF = target(bw / 2, bh / 2, GL_RGBA8, GL_NEAREST), mvS = target(bw / 2, bh / 2, GL_RGBA8, GL_LINEAR),
           mid = target(w, h, GL_RGBA8, GL_LINEAR), out = target(w, h, GL_RGBA8, GL_LINEAR);
    unsigned char px[16 * 9 * 4]; int maxd = 0;
    use(diffP, diffT); bindt(diffP, "uA", 0, big[0].tex); bindt(diffP, "uB", 1, big[1].tex); draw();
    glReadPixels(0, 0, 16, 9, GL_RGBA, GL_UNSIGNED_BYTE, px);
    for (int i = 0; i < 16 * 9; i++) if (px[i * 4] > maxd) maxd = px[i * 4];
    use(coarseP, mvC); bindt(coarseP, "uPrev", 0, small[0].tex); bindt(coarseP, "uNext", 1, small[1].tex); draw();
    use(fineP, mvF); bindt(fineP, "uPrev", 0, big[0].tex); bindt(fineP, "uNext", 1, big[1].tex); bindt(fineP, "uCoarse", 2, mvC.tex); draw();
    Target mvP = target(bw / 2, bh / 2, GL_RGBA8, GL_NEAREST);
    use(propP, mvP); bindt(propP, "uPrev", 0, big[0].tex); bindt(propP, "uNext", 1, big[1].tex); bindt(propP, "uVectors", 2, mvF.tex); draw();
    use(medianP, mvS); bindt(medianP, "uTex", 0, mvP.tex); draw();
    use(interpP, mid); bindt(interpP, "uPrev", 0, frame[0].tex); bindt(interpP, "uNext", 1, frame[1].tex); bindt(interpP, "uMotion", 2, mvS.tex);
    glUniform2f(glGetUniformLocation(interpP, "uLumaSize"), bw, bh); glUniform1f(glGetUniformLocation(interpP, "uT"), t); draw();
    char path[512];
    glReadPixels(0, 0, w, h, GL_RGBA, GL_UNSIGNED_BYTE, buf);
    snprintf(path, sizeof path, "%s.mid", argv[5]); FILE *f = fopen(path, "wb"); fwrite(buf, 4, (size_t)w * h, f); fclose(f);
    /* neutral settings, no sharpening: must reproduce the input */
    use(presentP, out); bindt(presentP, "uTex", 0, mid.tex);
    glUniform2f(glGetUniformLocation(presentP, "uTexel"), 1.f / w, 1.f / h);
    const char *names[] = {"uSharp", "uBright", "uContrast", "uSat", "uWarm", "uGamma"};
    float vals[] = {0, 0, 1, 1, 0, 1};
    for (int i = 0; i < 6; i++) glUniform1f(glGetUniformLocation(presentP, names[i]), vals[i]);
    draw();
    glReadPixels(0, 0, w, h, GL_RGBA, GL_UNSIGNED_BYTE, buf);
    snprintf(path, sizeof path, "%s.out", argv[5]); f = fopen(path, "wb"); fwrite(buf, 4, (size_t)w * h, f); fclose(f);
    printf("maxdiff=%d glerror=%d\n", maxd, glGetError());
    return 0;
}
