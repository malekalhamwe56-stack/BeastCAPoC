package app.xrcinema;

import android.app.Presentation;
import android.content.Context;
import android.os.Bundle;
import android.view.Display;
import android.view.Window;
import android.view.WindowManager;

/** Full-screen window on the glasses, asking for the fastest display mode. */
final class GlassesWindow extends Presentation {
    GlassesWindow(Context context, Display display) {
        super(context, display, android.R.style.Theme_Material_NoActionBar_Fullscreen);
    }

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        Window window = getWindow();
        if (window == null) return;
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        Display.Mode best = bestMode(getDisplay());
        if (best != null) {
            WindowManager.LayoutParams lp = window.getAttributes();
            lp.preferredDisplayModeId = best.getModeId();
            window.setAttributes(lp);
        }
    }

    /** Highest refresh rate up to 1920 wide (ultrawide modes are skipped), then most pixels. */
    private static Display.Mode bestMode(Display display) {
        Display.Mode best = null;
        for (Display.Mode m : display.getSupportedModes()) {
            if (m.getPhysicalWidth() > 1920) continue;
            if (best == null || m.getRefreshRate() > best.getRefreshRate() + 1
                    || (Math.abs(m.getRefreshRate() - best.getRefreshRate()) <= 1
                    && m.getPhysicalWidth() * m.getPhysicalHeight()
                    > best.getPhysicalWidth() * best.getPhysicalHeight())) {
                best = m;
            }
        }
        return best;
    }
}
