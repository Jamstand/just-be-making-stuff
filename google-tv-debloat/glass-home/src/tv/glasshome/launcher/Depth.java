package tv.glasshome.launcher;

import android.animation.Animator;
import android.animation.AnimatorListenerAdapter;
import android.animation.ObjectAnimator;
import android.animation.PropertyValuesHolder;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.graphics.Shader;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.LayerDrawable;
import android.os.Build;
import android.os.SystemClock;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.animation.DecelerateInterpolator;
import android.widget.FrameLayout;

/**
 * The "lit glass" depth language. Every tile and button is a slab of glass lit
 * from one lamp above and to the left: a bright top edge, a darker bottom edge,
 * a soft shadow that deepens when it lifts, a tilt toward the arrow that was
 * just pressed, and one sweep of light across it when it is focused.
 *
 * Nothing here loops. Each effect runs once, in answer to a key press.
 */
final class Depth {

    private Depth() {
    }

    private static final int NONE = 0;
    private static final int LEFT = 1;
    private static final int RIGHT = 2;
    private static final int UP = 3;
    private static final int DOWN = 4;

    /** A key press older than this did not cause the focus change. */
    private static final long KEY_WINDOW_MS = 400;
    private static final float TILT_Y_DEG = 7f;
    private static final float TILT_X_DEG = 5f;
    private static final int LIFT_DP = 24;
    private static final int LIFT_MS = 140;
    private static final int SETTLE_MS = 420;
    private static final int SWEEP_MS = 650;
    private static final DecelerateInterpolator SETTLE = new DecelerateInterpolator(2f);

    private static int lastDirection = NONE;
    private static long lastKeyAt = 0L;

    /** Called for every key press, so a focus change knows which way it came from. */
    static void noteKey(int keyCode) {
        switch (keyCode) {
            case KeyEvent.KEYCODE_DPAD_LEFT: lastDirection = LEFT; break;
            case KeyEvent.KEYCODE_DPAD_RIGHT: lastDirection = RIGHT; break;
            case KeyEvent.KEYCODE_DPAD_UP: lastDirection = UP; break;
            case KeyEvent.KEYCODE_DPAD_DOWN: lastDirection = DOWN; break;
            default: lastDirection = NONE;
        }
        lastKeyAt = SystemClock.uptimeMillis();
    }

    private static int recentDirection() {
        return SystemClock.uptimeMillis() - lastKeyAt < KEY_WINDOW_MS ? lastDirection : NONE;
    }

    private static float density(View view) {
        return view.getResources().getDisplayMetrics().density;
    }

    // ------------------------------------------------------------------
    // Tiles
    // ------------------------------------------------------------------

    /**
     * Turns a tile's card into a glass slab: lit edges, a real shadow, room to
     * tilt in 3D, and a sheen layer on top. Call after the card's other layers
     * have been added, so the sheen sits above them.
     */
    static void prepare(FrameLayout card, float radiusPx) {
        float d = density(card);
        // Far enough away that a small tilt looks like a slab turning, not a fisheye.
        card.setCameraDistance(9000 * d);
        if (Build.VERSION.SDK_INT >= 28) {
            card.setOutlineSpotShadowColor(0xFF000000);
            card.setOutlineAmbientShadowColor(0xFF000000);
        }
        card.setForeground(new SlabEdges(radiusPx, d));
        card.addView(new Sheen(card.getContext()), new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
    }

    /** Lifts and tilts a focused card, or sets it back down. */
    static void focus(final View card, boolean focused, float scale) {
        float d = density(card);
        Object running = card.getTag(R.id.depth_tilt);
        if (running instanceof Animator) {
            ((Animator) running).cancel();
        }
        card.animate().cancel();

        if (!focused) {
            card.animate().scaleX(1f).scaleY(1f).translationZ(0f)
                    .rotationX(0f).rotationY(0f)
                    .setDuration(LIFT_MS).setInterpolator(SETTLE).start();
            return;
        }

        // The lift is quick, so the remote feels instant.
        card.animate().scaleX(scale).scaleY(scale).translationZ(LIFT_DP * d)
                .setDuration(LIFT_MS).setInterpolator(SETTLE).start();

        // The tilt brings the slab's leading edge toward you, then lets it settle flat.
        float rotationX = 0f;
        float rotationY = 0f;
        switch (recentDirection()) {
            case RIGHT: rotationY = -TILT_Y_DEG; break;
            case LEFT: rotationY = TILT_Y_DEG; break;
            // Positive rotationX brings the top edge forward (Skia's camera maths),
            // so moving down tips the bottom edge toward you, as right does the right edge.
            case DOWN: rotationX = -TILT_X_DEG; break;
            case UP: rotationX = TILT_X_DEG; break;
            default: break;
        }
        if (rotationX != 0f || rotationY != 0f) {
            ObjectAnimator tilt = ObjectAnimator.ofPropertyValuesHolder(card,
                    PropertyValuesHolder.ofFloat(View.ROTATION_X, rotationX, 0f),
                    PropertyValuesHolder.ofFloat(View.ROTATION_Y, rotationY, 0f));
            tilt.setDuration(SETTLE_MS);
            tilt.setInterpolator(SETTLE);
            card.setTag(R.id.depth_tilt, tilt);
            tilt.start();
        }

        if (card instanceof ViewGroup) {
            ViewGroup group = (ViewGroup) card;
            for (int i = group.getChildCount() - 1; i >= 0; i--) {
                if (group.getChildAt(i) instanceof Sheen) {
                    ((Sheen) group.getChildAt(i)).sweep();
                    break;
                }
            }
        }
    }

    /** One diagonal band of light that crosses the card once. */
    private static final class Sheen extends View {
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private Animator running;

        Sheen(Context context) {
            super(context);
            setVisibility(INVISIBLE);
            setFocusable(false);
            setClickable(false);
        }

        @Override
        protected void onSizeChanged(int w, int h, int oldW, int oldH) {
            float band = w * 0.45f;
            paint.setShader(new LinearGradient(0f, 0f, band, band * 0.36f,
                    new int[] {0x00FFFFFF, 0x42FFFFFF, 0x00FFFFFF},
                    new float[] {0f, 0.5f, 1f}, Shader.TileMode.CLAMP));
        }

        @Override
        protected void onDraw(Canvas canvas) {
            canvas.drawRect(0f, 0f, getWidth() * 0.45f, getHeight(), paint);
        }

        void sweep() {
            if (getWidth() == 0) {
                return;
            }
            if (running != null) {
                running.cancel();
            }
            setVisibility(VISIBLE);
            ObjectAnimator move = ObjectAnimator.ofFloat(this, View.TRANSLATION_X,
                    -getWidth() * 0.5f, getWidth() * 1.05f);
            move.setDuration(SWEEP_MS);
            move.setInterpolator(SETTLE);
            move.addListener(new AnimatorListenerAdapter() {
                @Override
                public void onAnimationEnd(Animator animation) {
                    setVisibility(INVISIBLE);
                }
            });
            running = move;
            move.start();
        }
    }

    /** The lit top edge and the shaded bottom edge that make a flat card read as a slab. */
    private static final class SlabEdges extends Drawable {
        private final Paint light = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint shade = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final float radius;
        private final float density;

        SlabEdges(float radiusPx, float density) {
            this.radius = radiusPx;
            this.density = density;
            light.setColor(0x52FFFFFF);
            shade.setColor(0x4D000000);
        }

        @Override
        public void draw(Canvas canvas) {
            Rect b = getBounds();
            if (b.isEmpty()) {
                return;
            }
            float inset = radius * 0.8f;
            canvas.drawRect(b.left + inset, b.top, b.right - inset, b.top + density, light);
            canvas.drawRect(b.left + inset, b.bottom - 2 * density, b.right - inset, b.bottom, shade);
        }

        @Override
        public void setAlpha(int alpha) {
            light.setAlpha(alpha * 0x52 / 255);
            shade.setAlpha(alpha * 0x4D / 255);
        }

        @Override
        public void setColorFilter(ColorFilter filter) {
            light.setColorFilter(filter);
            shade.setColorFilter(filter);
        }

        @Override
        public int getOpacity() {
            return PixelFormat.TRANSLUCENT;
        }
    }

    // ------------------------------------------------------------------
    // Buttons and panels
    // ------------------------------------------------------------------

    /**
     * A glass button body: a faint top-to-bottom tone shift within white, a
     * hairline edge, and a lit top edge. Brighter when focused.
     */
    static Drawable chip(float radiusPx, float density, boolean focused) {
        GradientDrawable body = new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,
                focused ? new int[] {0x47FFFFFF, 0x29FFFFFF} : new int[] {0x1AFFFFFF, 0x0BFFFFFF});
        body.setCornerRadius(radiusPx);
        body.setStroke(Math.max(1, Math.round(density)), focused ? 0x52FFFFFF : 0x1AFFFFFF);
        return withLitEdge(body, radiusPx, density, focused ? 0x8CFFFFFF : 0x47FFFFFF);
    }

    /** A large panel. Frosted when the screen behind it can be blurred, solid otherwise. */
    static Drawable panel(float radiusPx, float density, boolean frosted) {
        GradientDrawable body = new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,
                frosted ? new int[] {0x29FFFFFF, 0x12FFFFFF} : new int[] {0xF01A1A1F, 0xF0121216});
        body.setCornerRadius(radiusPx);
        body.setStroke(Math.max(1, Math.round(density)), 0x1FFFFFFF);
        return withLitEdge(body, radiusPx, density, 0x47FFFFFF);
    }

    private static Drawable withLitEdge(GradientDrawable body, float radiusPx, float density,
            int edgeColor) {
        GradientDrawable edge = new GradientDrawable();
        edge.setColor(edgeColor);
        LayerDrawable layers = new LayerDrawable(new Drawable[] {body, edge});
        int inset = Math.round(radiusPx * 0.8f);
        layers.setLayerGravity(1, Gravity.TOP | Gravity.FILL_HORIZONTAL);
        layers.setLayerHeight(1, Math.max(1, Math.round(density)));
        layers.setLayerInsetLeft(1, inset);
        layers.setLayerInsetRight(1, inset);
        return layers;
    }
}
