package app.xrcinema;

/** Picture settings shared between the phone UI and the GL thread. */
final class Tuning {
    static volatile boolean smooth = true;
    static volatile float sharp = 0.35f;
    static volatile float bright = 0f;
    static volatile float contrast = 1f;
    static volatile float sat = 1f;
    static volatile float warm = 0f;
    static volatile float gamma = 1f;

    private Tuning() {}
}
