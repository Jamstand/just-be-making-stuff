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
 * It holds still. It only brightens for a moment when a remote button is
 * pressed, so the screen answers you, then settles back.
 */
final class EdgeGlow extends View {

    private static final long FRAME_MS = 66;
    private static final float BASE = 0.32f;
    private static final float BUMP = 0.28f;
    private static final long BUMP_MS = 700;
    /** How far the light reaches in from each edge, as a share of the screen height. */
    private static final float REACH = 0.08f;

    private final Paint top = new Paint(Paint.DITHER_FLAG);
    private final Paint bottom = new Paint(Paint.DITHER_FLAG);
    private final Paint left = new Paint(Paint.DITHER_FLAG);
    private final Paint right = new Paint(Paint.DITHER_FLAG);
    private int color = 0xFFFFA24C;
    private boolean running = false;
    private long bumpedAt = 0L;

    private final Runnable tick = new Runnable() {
        @Override
        public void run() {
            invalidate();
            // Only redraw while a brightening is fading; otherwise the glow is still.
            if (running && SystemClock.uptimeMillis() - bumpedAt < BUMP_MS) {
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
        invalidate();
    }

    /** A remote button was pressed: brighten briefly. */
    void bump() {
        bumpedAt = SystemClock.uptimeMillis();
        if (running) {
            removeCallbacks(tick);
            post(tick);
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
        long sinceBump = SystemClock.uptimeMillis() - bumpedAt;
        float bump = sinceBump < BUMP_MS ? 1f - sinceBump / (float) BUMP_MS : 0f;
        float strength = Math.min(1f, BASE + BUMP * bump * bump);
        int alpha = Math.round(255 * strength);

        float reach = h * REACH;
        top.setAlpha(alpha);
        bottom.setAlpha(alpha);
        left.setAlpha(alpha);
        right.setAlpha(alpha);
        canvas.drawRect(0, 0, w, reach, top);
        canvas.drawRect(0, h - reach, w, h, bottom);
        canvas.drawRect(0, 0, reach, h, left);
        canvas.drawRect(w - reach, 0, w, h, right);
    }
}
