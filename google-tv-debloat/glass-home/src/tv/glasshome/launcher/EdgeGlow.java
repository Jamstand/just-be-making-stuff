package tv.glasshome.launcher;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Shader;
import android.os.SystemClock;
import android.view.View;

/**
 * A soft band of light around the edge of the screen, in the theme's accent.
 * It is the room's main light source now that the background is near-black.
 *
 * The TV cannot hear what is playing, so instead of pulsing to a beat it
 * breathes very slowly, and brightens for a moment whenever a remote button
 * is pressed, so the screen answers you.
 */
final class EdgeGlow extends View {

    private static final long FRAME_MS = 66;
    private static final float BREATH_SECONDS = 9f;
    private static final float BASE = 0.50f;
    private static final float BREATH = 0.14f;
    private static final float BUMP = 0.32f;
    private static final long BUMP_MS = 700;
    /** How far the light reaches in from each edge, as a share of the screen height. */
    private static final float REACH = 0.10f;

    private final Paint top = new Paint(Paint.DITHER_FLAG);
    private final Paint bottom = new Paint(Paint.DITHER_FLAG);
    private final Paint left = new Paint(Paint.DITHER_FLAG);
    private final Paint right = new Paint(Paint.DITHER_FLAG);
    private final Paint rim = new Paint(Paint.ANTI_ALIAS_FLAG);
    private int color = 0xFFFFA24C;
    private boolean running = false;
    private long bumpedAt = 0L;

    private final Runnable tick = new Runnable() {
        @Override
        public void run() {
            if (running) {
                invalidate();
                postDelayed(this, FRAME_MS);
            }
        }
    };

    EdgeGlow(Context context) {
        super(context);
        setFocusable(false);
        setClickable(false);
    }

    void setGlowColor(int newColor) {
        color = newColor;
        buildShaders(getWidth(), getHeight());
        invalidate();
    }

    void setRunning(boolean on) {
        running = on;
        removeCallbacks(tick);
        if (on) {
            post(tick);
        }
    }

    /** A remote button was pressed: brighten briefly. */
    void bump() {
        bumpedAt = SystemClock.uptimeMillis();
        if (!running) {
            invalidate();
        }
    }

    @Override
    protected void onSizeChanged(int w, int h, int oldW, int oldH) {
        buildShaders(w, h);
    }

    private void buildShaders(int w, int h) {
        if (w == 0 || h == 0) {
            return;
        }
        float reach = h * REACH;
        int clear = color & 0x00FFFFFF;
        int[] fade = {color, (color & 0x00FFFFFF) | 0x55000000, clear};
        float[] stops = {0f, 0.35f, 1f};
        top.setShader(new LinearGradient(0, 0, 0, reach, fade, stops, Shader.TileMode.CLAMP));
        bottom.setShader(new LinearGradient(0, h, 0, h - reach, fade, stops, Shader.TileMode.CLAMP));
        left.setShader(new LinearGradient(0, 0, reach, 0, fade, stops, Shader.TileMode.CLAMP));
        right.setShader(new LinearGradient(w, 0, w - reach, 0, fade, stops, Shader.TileMode.CLAMP));
        rim.setColor(color);
        rim.setStyle(Paint.Style.STROKE);
        rim.setStrokeWidth(2 * getResources().getDisplayMetrics().density);
    }

    @Override
    protected void onDetachedFromWindow() {
        removeCallbacks(tick);
        super.onDetachedFromWindow();
    }

    @Override
    protected void onDraw(Canvas canvas) {
        int w = getWidth();
        int h = getHeight();
        if (w == 0 || h == 0 || top.getShader() == null) {
            return;
        }
        float seconds = SystemClock.uptimeMillis() / 1000f;
        float breath = (float) Math.sin(seconds * 2 * Math.PI / BREATH_SECONDS);
        long sinceBump = SystemClock.uptimeMillis() - bumpedAt;
        float bump = sinceBump < BUMP_MS ? 1f - sinceBump / (float) BUMP_MS : 0f;
        float strength = Math.min(1f, BASE + BREATH * breath + BUMP * bump * bump);
        int alpha = Math.round(255 * strength);

        float reach = h * REACH;
        top.setAlpha(alpha);
        bottom.setAlpha(alpha);
        left.setAlpha(alpha);
        right.setAlpha(alpha);
        rim.setAlpha(Math.round(alpha * 0.8f));
        canvas.drawRect(0, 0, w, reach, top);
        canvas.drawRect(0, h - reach, w, h, bottom);
        canvas.drawRect(0, 0, reach, h, left);
        canvas.drawRect(w - reach, 0, w, h, right);
        float inset = rim.getStrokeWidth() / 2f;
        canvas.drawRect(inset, inset, w - inset, h - inset, rim);
    }
}
