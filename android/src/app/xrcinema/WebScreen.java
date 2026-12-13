package app.xrcinema;

import android.app.Presentation;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.hardware.display.DisplayManager;
import android.hardware.display.VirtualDisplay;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.view.InputDevice;
import android.view.MotionEvent;
import android.view.Surface;
import android.view.View;
import android.view.Window;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;

/**
 * A web page drawn on a private virtual display whose pixels feed the video pipeline,
 * so web video gets the same smoothing and colour controls as local files.
 */
final class WebScreen {
    static final int WIDTH = 1920, HEIGHT = 1080;

    private final Handler main = new Handler(Looper.getMainLooper());
    private VirtualDisplay display;
    private Presentation window;
    private FrameLayout root;
    private WebView web;
    private View cursor;
    private View fullscreen;
    private WebChromeClient.CustomViewCallback fullscreenDone;
    private float x = WIDTH / 2f, y = HEIGHT / 2f;
    private long dragStart;
    private float dragX, dragY;
    private boolean dragging;

    WebScreen(Context context, Surface surface, String url) {
        DisplayManager dm = (DisplayManager) context.getSystemService(Context.DISPLAY_SERVICE);
        display = dm.createVirtualDisplay("xrcinema-web", WIDTH, HEIGHT, 240, surface,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_PRESENTATION
                        | DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY);
        window = new Presentation(context, display.getDisplay()) {
            @Override
            protected void onCreate(Bundle state) {
                super.onCreate(state);
                build(getContext());
                setContentView(root);
                Window w = getWindow();
                if (w != null) w.setLayout(-1, -1);
            }
        };
        window.show();
        web.loadUrl(url);
    }

    private void build(Context c) {
        root = new FrameLayout(c);
        root.setBackgroundColor(Color.BLACK);
        web = new WebView(c);
        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setMediaPlaybackRequiresUserGesture(false);
        s.setAllowFileAccess(false);
        s.setAllowContentAccess(false);
        web.setWebViewClient(new WebViewClient() {
            @Override
            @SuppressWarnings("deprecation")
            public boolean shouldOverrideUrlLoading(WebView view, String url) {
                // Stay in the page: ignore app links such as intent: and vnd.youtube:
                return !(url.startsWith("https://") || url.startsWith("http://"));
            }
        });
        web.setWebChromeClient(new WebChromeClient() {
            @Override
            public void onShowCustomView(View view, CustomViewCallback callback) {
                leaveFullscreen();
                fullscreen = view;
                fullscreenDone = callback;
                root.addView(view, new FrameLayout.LayoutParams(-1, -1));
                cursor.bringToFront();
            }

            @Override
            public void onHideCustomView() {
                if (fullscreen != null) root.removeView(fullscreen);
                fullscreen = null;
                fullscreenDone = null;
            }
        });
        root.addView(web, new FrameLayout.LayoutParams(-1, -1));

        cursor = new View(c) {
            private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);

            @Override
            protected void onDraw(Canvas canvas) {
                float r = getWidth() / 2f;
                paint.setColor(0xAA000000);
                canvas.drawCircle(r, r, r, paint);
                paint.setColor(0xFFFFFFFF);
                canvas.drawCircle(r, r, r * 0.65f, paint);
            }
        };
        root.addView(cursor, new FrameLayout.LayoutParams(28, 28));
        placeCursor();
        hideCursorLater();
    }

    private final Runnable hideCursor = new Runnable() {
        @Override
        public void run() {
            if (cursor != null) cursor.setVisibility(View.INVISIBLE);
        }
    };

    private void hideCursorLater() {
        main.removeCallbacks(hideCursor);
        main.postDelayed(hideCursor, 3000);
    }

    private void placeCursor() {
        cursor.setTranslationX(x - 14);
        cursor.setTranslationY(y - 14);
        cursor.setVisibility(View.VISIBLE);
    }

    void move(float dx, float dy) {
        if (cursor == null) return;
        x = Math.max(0, Math.min(WIDTH - 1, x + dx));
        y = Math.max(0, Math.min(HEIGHT - 1, y + dy));
        placeCursor();
        hideCursorLater();
    }

    void click() {
        final long down = SystemClock.uptimeMillis();
        final float cx = x, cy = y;
        send(down, MotionEvent.ACTION_DOWN, cx, cy);
        main.postDelayed(new Runnable() {
            @Override
            public void run() {
                send(down, MotionEvent.ACTION_UP, cx, cy);
            }
        }, 60);
        placeCursor();
        hideCursorLater();
    }

    /** Scrolls by dragging a virtual finger that starts under the cursor. */
    void scroll(float dx, float dy) {
        if (!dragging) {
            dragging = true;
            dragStart = SystemClock.uptimeMillis();
            dragX = x;
            dragY = y;
            send(dragStart, MotionEvent.ACTION_DOWN, dragX, dragY);
        }
        dragX += dx;
        dragY += dy;
        send(dragStart, MotionEvent.ACTION_MOVE, dragX, dragY);
    }

    void scrollEnd() {
        if (!dragging) return;
        dragging = false;
        send(dragStart, MotionEvent.ACTION_UP, dragX, dragY);
    }

    private void send(long down, int action, float px, float py) {
        if (root == null) return;
        MotionEvent e = MotionEvent.obtain(down, SystemClock.uptimeMillis(), action, px, py, 0);
        e.setSource(InputDevice.SOURCE_TOUCHSCREEN);
        root.dispatchTouchEvent(e);
        e.recycle();
    }

    void load(String url) {
        leaveFullscreen();
        if (web != null) web.loadUrl(url);
    }

    private boolean leaveFullscreen() {
        if (fullscreen == null) return false;
        WebChromeClient.CustomViewCallback done = fullscreenDone;
        root.removeView(fullscreen);
        fullscreen = null;
        fullscreenDone = null;
        if (done != null) done.onCustomViewHidden();
        return true;
    }

    void back() {
        if (!leaveFullscreen() && web != null && web.canGoBack()) web.goBack();
    }

    String url() {
        return web == null ? null : web.getUrl();
    }

    void destroy() {
        main.removeCallbacksAndMessages(null);
        leaveFullscreen();
        if (window != null) window.dismiss();
        if (web != null) {
            root.removeView(web);
            web.destroy();
        }
        if (display != null) display.release();
        window = null;
        web = null;
        root = null;
        cursor = null;
        display = null;
    }
}
