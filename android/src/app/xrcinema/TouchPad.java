package app.xrcinema;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewConfiguration;

/** One finger moves the pointer, a tap clicks, two fingers scroll. */
final class TouchPad extends View {
    interface Listener {
        void move(float dx, float dy);
        void click();
        void scroll(float dx, float dy);
        void scrollEnd();
    }

    private final Listener listener;
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final int slop;
    private float lastX, lastY, travelled;
    private long downTime;
    private boolean twoFingers;

    TouchPad(Context context, Listener listener) {
        super(context);
        this.listener = listener;
        slop = ViewConfiguration.get(context).getScaledTouchSlop();
        setBackgroundColor(0xFF262A33);
    }

    @Override
    protected void onDraw(Canvas canvas) {
        paint.setColor(0xFF8A91A0);
        paint.setTextSize(14 * getResources().getDisplayMetrics().scaledDensity);
        paint.setTextAlign(Paint.Align.CENTER);
        canvas.drawText("إصبع: تحريك • لمسة: ضغط • إصبعين: تمرير", getWidth() / 2f, getHeight() / 2f, paint);
    }

    @Override
    public boolean onTouchEvent(MotionEvent e) {
        getParent().requestDisallowInterceptTouchEvent(true);
        switch (e.getActionMasked()) {
            case MotionEvent.ACTION_DOWN:
                lastX = e.getX();
                lastY = e.getY();
                travelled = 0;
                twoFingers = false;
                downTime = e.getEventTime();
                break;
            case MotionEvent.ACTION_POINTER_DOWN:
                twoFingers = true;
                lastX = e.getX(0);
                lastY = e.getY(0);
                break;
            case MotionEvent.ACTION_MOVE: {
                float dx = e.getX(0) - lastX, dy = e.getY(0) - lastY;
                lastX = e.getX(0);
                lastY = e.getY(0);
                travelled += Math.abs(dx) + Math.abs(dy);
                if (twoFingers) {
                    if (e.getPointerCount() > 1) listener.scroll(dx * 1.5f, dy * 1.5f);
                } else {
                    listener.move(dx * 1.8f, dy * 1.8f);
                }
                break;
            }
            case MotionEvent.ACTION_POINTER_UP:
                listener.scrollEnd();
                break;
            case MotionEvent.ACTION_UP:
                listener.scrollEnd();
                if (!twoFingers && travelled < slop && e.getEventTime() - downTime < 300) listener.click();
                break;
            case MotionEvent.ACTION_CANCEL:
                listener.scrollEnd();
                break;
            default:
                break;
        }
        return true;
    }
}
