package app.xrcinema;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.SurfaceTexture;
import android.hardware.display.DisplayManager;
import android.media.MediaPlayer;
import android.net.Uri;
import android.opengl.GLSurfaceView;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Display;
import android.view.Gravity;
import android.view.Surface;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import android.view.KeyEvent;
import android.widget.Button;
import android.widget.CompoundButton;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.SeekBar;
import android.widget.Switch;
import android.widget.TextView;
import android.widget.Toast;

/** The phone is the remote control; the picture goes to the glasses (or a preview here). */
public class MainActivity extends Activity implements VideoRenderer.Listener {
    private static final int PICK_VIDEO = 1;
    private static final int NONE = 0, VIDEO = 1, WEB = 2;
    private static final String YOUTUBE = "https://m.youtube.com/";

    private final Handler main = new Handler(Looper.getMainLooper());
    private DisplayManager displays;

    private int mode = NONE;
    private Uri videoUri;
    private int videoPosition;
    private boolean videoPaused;
    private String webUrl = YOUTUBE;

    private GlassesWindow glasses;
    private GLSurfaceView output;
    private VideoRenderer renderer;
    private SurfaceTexture sourceTexture;
    private Surface sourceSurface;
    private MediaPlayer player;
    private boolean prepared;
    private WebScreen web;
    private boolean started;

    private TextView status, info;
    private FrameLayout preview;
    private LinearLayout videoControls, webControls, sliders;
    private SeekBar position;
    private Button playButton;
    private EditText search;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        displays = (DisplayManager) getSystemService(DISPLAY_SERVICE);
        loadSettings();
        setContentView(buildUi());
        showControls();
    }

    // ---------- lifecycle ----------

    private final DisplayManager.DisplayListener displayListener = new DisplayManager.DisplayListener() {
        @Override
        public void onDisplayAdded(int id) {
            if (glasses == null && findGlasses() != null) restartOutput();
        }

        @Override
        public void onDisplayRemoved(int id) {
            if (glasses != null && glasses.getDisplay().getDisplayId() == id) {
                videoPaused = true;
                restartOutput();
            }
        }

        @Override
        public void onDisplayChanged(int id) {
        }
    };

    @Override
    protected void onStart() {
        super.onStart();
        started = true;
        displays.registerDisplayListener(displayListener, main);
        openOutput();
        main.post(tick);
    }

    @Override
    protected void onStop() {
        started = false;
        main.removeCallbacks(tick);
        displays.unregisterDisplayListener(displayListener);
        closeOutput();
        saveSettings();
        super.onStop();
    }

    private Display findGlasses() {
        for (Display d : displays.getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION)) {
            if (!"xrcinema-web".equals(d.getName())) return d;
        }
        return null;
    }

    // ---------- output and sources ----------

    private void openOutput() {
        if (mode == NONE || output != null) return;
        Display external = findGlasses();
        android.content.Context context = this;
        if (external != null) {
            glasses = new GlassesWindow(this, external);
            context = glasses.getContext();
        }
        renderer = new VideoRenderer(getAssets(), this);
        renderer.setSkipRepeats(mode == WEB);
        output = new GLSurfaceView(context);
        output.setEGLContextClientVersion(3);
        output.setRenderer(renderer);
        if (glasses != null) {
            preview.setVisibility(View.GONE);
            glasses.setContentView(output);
            try {
                glasses.show();
            } catch (WindowManager.InvalidDisplayException e) {
                toast("تعذّر الفتح على النظارة");
            }
            Display.Mode m = external.getMode();
            status.setText("النظارة متصلة: " + external.getName() + " — "
                    + m.getPhysicalWidth() + "×" + m.getPhysicalHeight()
                    + " @ " + Math.round(external.getRefreshRate()) + "Hz");
        } else {
            preview.setVisibility(View.VISIBLE);
            preview.addView(output, new FrameLayout.LayoutParams(-1, -1));
            status.setText("ما في نظارة موصولة: عرض تجريبي على التلفون");
        }
    }

    private void closeOutput() {
        releaseSource();
        if (output != null) output.onPause();
        if (sourceSurface != null) sourceSurface.release();
        if (sourceTexture != null) sourceTexture.release();
        sourceSurface = null;
        sourceTexture = null;
        if (glasses != null) glasses.dismiss();
        glasses = null;
        preview.removeAllViews();
        preview.setVisibility(View.GONE);
        output = null;
        renderer = null;
        info.setText("");
    }

    private void restartOutput() {
        closeOutput();
        if (started) openOutput();
    }

    @Override
    public void onSourceSurface(VideoRenderer r, SurfaceTexture texture, Surface surface) {
        if (r != renderer) {
            surface.release();
            return;
        }
        releaseSource();
        sourceTexture = texture;
        sourceSurface = surface;
        if (mode == VIDEO) startVideo();
        if (mode == WEB) {
            texture.setDefaultBufferSize(WebScreen.WIDTH, WebScreen.HEIGHT);
            renderer.setSourceSize(WebScreen.WIDTH, WebScreen.HEIGHT);
            try {
                web = new WebScreen(this, surface, webUrl);
            } catch (RuntimeException e) {
                toast("تعذّر فتح المتصفح: " + e.getMessage());
            }
        }
    }

    private void startVideo() {
        player = new MediaPlayer();
        prepared = false;
        try {
            player.setDataSource(this, videoUri);
            player.setSurface(sourceSurface);
            player.setOnVideoSizeChangedListener(new MediaPlayer.OnVideoSizeChangedListener() {
                @Override
                public void onVideoSizeChanged(MediaPlayer mp, int w, int h) {
                    if (renderer != null) renderer.setSourceSize(w, h);
                }
            });
            player.setOnPreparedListener(new MediaPlayer.OnPreparedListener() {
                @Override
                public void onPrepared(MediaPlayer mp) {
                    prepared = true;
                    position.setMax(Math.max(0, mp.getDuration()));
                    if (videoPosition > 0) mp.seekTo(videoPosition);
                    if (!videoPaused) mp.start();
                    playButton.setText(videoPaused ? "تشغيل" : "إيقاف مؤقت");
                }
            });
            player.setOnErrorListener(new MediaPlayer.OnErrorListener() {
                @Override
                public boolean onError(MediaPlayer mp, int what, int extra) {
                    toast("هالفيديو ما اشتغل (" + what + "/" + extra + ")");
                    return true;
                }
            });
            player.prepareAsync();
        } catch (Exception e) {
            toast("ما قدرت أفتح الملف: " + e.getMessage());
        }
    }

    private void releaseSource() {
        if (player != null) {
            if (prepared) videoPosition = player.getCurrentPosition();
            player.release();
            player = null;
            prepared = false;
        }
        if (web != null) {
            if (web.url() != null) webUrl = web.url();
            web.destroy();
            web = null;
        }
    }

    @Override
    public void onStats(float outputFps, float sourceFps) {
        if (output == null) return;
        Display d = output.getDisplay();
        String hz = d == null ? "?" : String.valueOf(Math.round(d.getRefreshRate()));
        info.setText("الشاشة " + hz + "Hz • المرسوم " + Math.round(outputFps)
                + " فريم/ث • المصدر " + Math.round(sourceFps));
    }

    @Override
    public void onError(String message) {
        status.setText(message);
    }

    private final Runnable tick = new Runnable() {
        @Override
        public void run() {
            if (player != null && prepared && !position.isPressed()) {
                position.setProgress(player.getCurrentPosition());
            }
            main.postDelayed(this, 500);
        }
    };

    // ---------- actions ----------

    private void pickVideo() {
        Intent i = new Intent(Intent.ACTION_OPEN_DOCUMENT);
        i.addCategory(Intent.CATEGORY_OPENABLE);
        i.setType("video/*");
        startActivityForResult(i, PICK_VIDEO);
    }

    @Override
    protected void onActivityResult(int request, int result, Intent data) {
        if (request != PICK_VIDEO || result != RESULT_OK || data == null || data.getData() == null) return;
        releaseSource();
        videoUri = data.getData();
        videoPosition = 0;
        videoPaused = false;
        mode = VIDEO;
        showControls();
        restartOutput();
    }

    private void openWeb(String url) {
        if (mode == WEB && web != null) {
            web.load(url);
            return;
        }
        releaseSource();
        webUrl = url;
        mode = WEB;
        showControls();
        restartOutput();
    }

    /** Official apps are mirrored by the phone; their protected picture is left untouched. */
    private void openApp(String pkg, String name) {
        Intent i = getPackageManager().getLaunchIntentForPackage(pkg);
        if (i == null) {
            toast("تطبيق " + name + " مو منزّل على التلفون");
            return;
        }
        mode = NONE;
        closeOutput();
        showControls();
        status.setText("تطبيق " + name + " بينعرض على النظارة بانعكاس شاشة التلفون");
        try {
            startActivity(i);
        } catch (ActivityNotFoundException e) {
            toast("ما قدرت أفتح " + name);
        }
    }

    private void togglePlay() {
        if (player == null || !prepared) return;
        videoPaused = player.isPlaying();
        if (videoPaused) player.pause();
        else player.start();
        playButton.setText(videoPaused ? "تشغيل" : "إيقاف مؤقت");
    }

    private void skip(int ms) {
        if (player == null || !prepared) return;
        player.seekTo(Math.max(0, Math.min(player.getDuration(), player.getCurrentPosition() + ms)));
    }

    private void runSearch() {
        String q = search.getText().toString().trim();
        if (q.isEmpty()) return;
        InputMethodManager im = (InputMethodManager) getSystemService(INPUT_METHOD_SERVICE);
        im.hideSoftInputFromWindow(search.getWindowToken(), 0);
        openWeb(YOUTUBE + "results?search_query=" + Uri.encode(q));
    }

    private void toast(String s) {
        Toast.makeText(this, s, Toast.LENGTH_LONG).show();
    }

    // ---------- UI ----------

    private void showControls() {
        videoControls.setVisibility(mode == VIDEO ? View.VISIBLE : View.GONE);
        webControls.setVisibility(mode == WEB ? View.VISIBLE : View.GONE);
    }

    private View buildUi() {
        LinearLayout col = column();
        int pad = dp(16);
        col.setPadding(pad, pad, pad, pad);
        col.setLayoutDirection(View.LAYOUT_DIRECTION_RTL);

        TextView title = text("سينما XR", 24);
        col.addView(title);
        status = text("وصّل النظارة بمنفذ USB-C واختار شو بدك تحضر", 14);
        col.addView(status);
        info = text("", 13);
        info.setTextColor(0xFF7FD18B);
        col.addView(info);

        preview = new FrameLayout(this);
        preview.setVisibility(View.GONE);
        col.addView(preview, new LinearLayout.LayoutParams(-1, dp(200)));

        col.addView(row(
                button("فيديو من التلفون", new View.OnClickListener() {
                    public void onClick(View v) {
                        pickVideo();
                    }
                }),
                button("يوتيوب (مع معالجة)", new View.OnClickListener() {
                    public void onClick(View v) {
                        openWeb(YOUTUBE);
                    }
                })));
        col.addView(row(
                button("نتفلكس", new View.OnClickListener() {
                    public void onClick(View v) {
                        openApp("com.netflix.mediaclient", "نتفلكس");
                    }
                }),
                button("تطبيق يوتيوب", new View.OnClickListener() {
                    public void onClick(View v) {
                        openApp("com.google.android.youtube", "يوتيوب");
                    }
                })));

        videoControls = column();
        playButton = button("إيقاف مؤقت", new View.OnClickListener() {
            public void onClick(View v) {
                togglePlay();
            }
        });
        videoControls.addView(row(
                button("-10 ث", new View.OnClickListener() {
                    public void onClick(View v) {
                        skip(-10000);
                    }
                }),
                playButton,
                button("+10 ث", new View.OnClickListener() {
                    public void onClick(View v) {
                        skip(10000);
                    }
                })));
        position = new SeekBar(this);
        position.setLayoutDirection(View.LAYOUT_DIRECTION_LTR);
        position.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            public void onProgressChanged(SeekBar bar, int value, boolean fromUser) {
                if (fromUser && player != null && prepared) player.seekTo(value);
            }

            public void onStartTrackingTouch(SeekBar bar) {
            }

            public void onStopTrackingTouch(SeekBar bar) {
            }
        });
        videoControls.addView(position);
        col.addView(videoControls);

        webControls = column();
        search = new EditText(this);
        search.setHint("ابحث في يوتيوب");
        search.setSingleLine(true);
        search.setImeOptions(EditorInfo.IME_ACTION_SEARCH);
        search.setOnEditorActionListener(new TextView.OnEditorActionListener() {
            public boolean onEditorAction(TextView v, int action, KeyEvent event) {
                runSearch();
                return true;
            }
        });
        webControls.addView(search);
        webControls.addView(row(
                button("بحث", new View.OnClickListener() {
                    public void onClick(View v) {
                        runSearch();
                    }
                }),
                button("رجوع", new View.OnClickListener() {
                    public void onClick(View v) {
                        if (web != null) web.back();
                    }
                })));
        TouchPad pad2 = new TouchPad(this, new TouchPad.Listener() {
            public void move(float dx, float dy) {
                if (web != null) web.move(dx, dy);
            }

            public void click() {
                if (web != null) web.click();
            }

            public void scroll(float dx, float dy) {
                if (web != null) web.scroll(dx, dy);
            }

            public void scrollEnd() {
                if (web != null) web.scrollEnd();
            }
        });
        webControls.addView(pad2, new LinearLayout.LayoutParams(-1, dp(220)));
        col.addView(webControls);

        Switch smooth = new Switch(this);
        smooth.setText("سلاسة الحركة (رفع الفريمات حتى 120)");
        smooth.setChecked(Tuning.smooth);
        smooth.setPadding(0, dp(12), 0, dp(12));
        smooth.setOnCheckedChangeListener(new CompoundButton.OnCheckedChangeListener() {
            public void onCheckedChanged(CompoundButton b, boolean on) {
                Tuning.smooth = on;
            }
        });
        col.addView(smooth);

        sliders = column();
        buildSliders();
        col.addView(sliders);
        col.addView(button("رجّع الألوان للوضع الأصلي", new View.OnClickListener() {
            public void onClick(View v) {
                Tuning.sharp = 0.35f;
                Tuning.bright = 0;
                Tuning.contrast = 1;
                Tuning.sat = 1;
                Tuning.warm = 0;
                Tuning.gamma = 1;
                buildSliders();
            }
        }));

        ScrollView scroll = new ScrollView(this);
        scroll.addView(col);
        return scroll;
    }

    private interface Value {
        void set(float v);
    }

    private void buildSliders() {
        sliders.removeAllViews();
        slider("الحدة", 0f, 1f, Tuning.sharp, new Value() {
            public void set(float v) {
                Tuning.sharp = v;
            }
        });
        slider("السطوع", -0.2f, 0.2f, Tuning.bright, new Value() {
            public void set(float v) {
                Tuning.bright = v;
            }
        });
        slider("التباين", 0.7f, 1.3f, Tuning.contrast, new Value() {
            public void set(float v) {
                Tuning.contrast = v;
            }
        });
        slider("تشبّع الألوان", 0f, 2f, Tuning.sat, new Value() {
            public void set(float v) {
                Tuning.sat = v;
            }
        });
        slider("الدفء (أزرق ← → أصفر)", -1f, 1f, Tuning.warm, new Value() {
            public void set(float v) {
                Tuning.warm = v;
            }
        });
        slider("غاما", 0.7f, 1.4f, Tuning.gamma, new Value() {
            public void set(float v) {
                Tuning.gamma = v;
            }
        });
    }

    private void slider(String label, final float min, final float max, float now, final Value value) {
        sliders.addView(text(label, 14));
        SeekBar bar = new SeekBar(this);
        bar.setLayoutDirection(View.LAYOUT_DIRECTION_LTR);
        bar.setMax(100);
        bar.setProgress(Math.round((now - min) / (max - min) * 100));
        bar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            public void onProgressChanged(SeekBar b, int p, boolean fromUser) {
                if (fromUser) value.set(min + (max - min) * p / 100f);
            }

            public void onStartTrackingTouch(SeekBar b) {
            }

            public void onStopTrackingTouch(SeekBar b) {
            }
        });
        sliders.addView(bar);
    }

    private void loadSettings() {
        SharedPreferences p = getPreferences(MODE_PRIVATE);
        Tuning.smooth = p.getBoolean("smooth", true);
        Tuning.sharp = p.getFloat("sharp", 0.35f);
        Tuning.bright = p.getFloat("bright", 0f);
        Tuning.contrast = p.getFloat("contrast", 1f);
        Tuning.sat = p.getFloat("sat", 1f);
        Tuning.warm = p.getFloat("warm", 0f);
        Tuning.gamma = p.getFloat("gamma", 1f);
    }

    private void saveSettings() {
        getPreferences(MODE_PRIVATE).edit()
                .putBoolean("smooth", Tuning.smooth)
                .putFloat("sharp", Tuning.sharp)
                .putFloat("bright", Tuning.bright)
                .putFloat("contrast", Tuning.contrast)
                .putFloat("sat", Tuning.sat)
                .putFloat("warm", Tuning.warm)
                .putFloat("gamma", Tuning.gamma)
                .apply();
    }

    private int dp(int v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }

    private LinearLayout column() {
        LinearLayout l = new LinearLayout(this);
        l.setOrientation(LinearLayout.VERTICAL);
        return l;
    }

    private LinearLayout row(View... views) {
        LinearLayout l = new LinearLayout(this);
        l.setGravity(Gravity.CENTER_VERTICAL);
        for (View v : views) l.addView(v, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1));
        return l;
    }

    private TextView text(String s, int sp) {
        TextView t = new TextView(this);
        t.setText(s);
        t.setTextSize(sp);
        t.setPadding(0, dp(4), 0, dp(4));
        return t;
    }

    private Button button(String s, View.OnClickListener l) {
        Button b = new Button(this);
        b.setText(s);
        b.setAllCaps(false);
        b.setOnClickListener(l);
        return b;
    }
}
