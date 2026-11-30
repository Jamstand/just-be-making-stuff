package tv.glasshome.launcher;

import android.animation.ValueAnimator;
import android.content.Context;
import android.graphics.Typeface;
import android.os.Handler;
import android.os.Looper;
import android.text.format.DateFormat;
import android.view.View;
import android.view.animation.DecelerateInterpolator;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.util.ArrayList;
import java.util.Calendar;
import java.util.List;
import java.util.Locale;

/**
 * The clock: tall, thin, condensed numerals in the colour of the room's lamp.
 *
 * Three movements, each tied to something real:
 *   - When the minute changes, only the digits that changed roll: the old one
 *     rises and fades, the new one rises in after it, one digit after another.
 *   - When the home screen comes back, the digits rise in while their stroke
 *     thickens from a hairline to its resting weight.
 *   - The colon fades softly once a second, because the clock is live.
 */
final class RollingClock extends LinearLayout {

    private static final int HAIRLINE = 100;
    private static final int ROLL_MS = 460;
    private static final int STAGGER_MS = 80;
    private static final int ENTRANCE_MS = 560;
    private static final int THICKEN_MS = 900;
    private static final int COLON_FADE_MS = 450;
    private static final float COLON_LOW = 0.3f;
    private static final DecelerateInterpolator EASE = new DecelerateInterpolator(2f);

    private final Typeface face;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private final List<FrameLayout> slots = new ArrayList<>();
    private float sizePx = 120f;
    private int color = 0xFFEDE9E1;
    private int restWeight = 250;
    private float shadowRadius = 0f;
    private float shadowDy = 0f;
    private int shadowColor = 0;
    private boolean colonTick = true;
    private boolean running = false;
    private String shown = "";
    private ValueAnimator thicken;

    private final Runnable tick = new Runnable() {
        @Override
        public void run() {
            if (!running) {
                return;
            }
            update(true);
            if (colonTick) {
                pulseColon();
            }
            // Land the next tick just after the next whole second.
            long now = System.currentTimeMillis();
            handler.postDelayed(this, 1000 - (now % 1000) + 10);
        }
    };

    RollingClock(Context context) {
        super(context);
        setOrientation(HORIZONTAL);
        setClipChildren(false);
        setClipToPadding(false);
        face = Fonts.clock(context);
    }

    void setSizePx(float px) {
        sizePx = px;
        rebuild(shown.isEmpty() ? format() : shown);
    }

    void setRestWeight(int weight) {
        restWeight = weight;
        forEachGlyph(glyph -> setWeight(glyph, restWeight));
    }

    void setColonTick(boolean on) {
        colonTick = on;
    }

    void setClockShadow(float radius, float dy, int shadow) {
        shadowRadius = radius;
        shadowDy = dy;
        shadowColor = shadow;
        forEachGlyph(glyph -> glyph.setShadowLayer(shadowRadius, 0, shadowDy, shadowColor));
    }

    void setClockColor(int newColor) {
        color = newColor;
        forEachGlyph(glyph -> glyph.setTextColor(color));
    }

    /** Starts the once-a-second tick. Call when the clock is on screen. */
    void start() {
        if (running) {
            return;
        }
        running = true;
        update(false);
        handler.post(tick);
    }

    void stop() {
        running = false;
        handler.removeCallbacks(tick);
    }

    @Override
    protected void onDetachedFromWindow() {
        stop();
        super.onDetachedFromWindow();
    }

    // ------------------------------------------------------------------
    // Time
    // ------------------------------------------------------------------

    private String format() {
        Calendar now = Calendar.getInstance();
        int minutes = now.get(Calendar.MINUTE);
        if (DateFormat.is24HourFormat(getContext())) {
            return String.format(Locale.US, "%d:%02d", now.get(Calendar.HOUR_OF_DAY), minutes);
        }
        int hours = now.get(Calendar.HOUR) == 0 ? 12 : now.get(Calendar.HOUR);
        return String.format(Locale.US, "%d:%02d", hours, minutes);
    }

    private void update(boolean animate) {
        String now = format();
        if (now.equals(shown)) {
            return;
        }
        if (shown.length() != now.length()) {
            // 9:59 to 10:00 changes the number of digits: redraw and rise in.
            rebuild(now);
            if (animate) {
                playEntrance();
            }
            return;
        }
        int order = 0;
        for (int i = 0; i < now.length(); i++) {
            if (now.charAt(i) != shown.charAt(i)) {
                if (animate) {
                    roll(slots.get(i), now.charAt(i), order++ * STAGGER_MS);
                } else {
                    replace(slots.get(i), now.charAt(i));
                }
            }
        }
        shown = now;
    }

    // ------------------------------------------------------------------
    // Building and animating digits
    // ------------------------------------------------------------------

    private void rebuild(String text) {
        removeAllViews();
        slots.clear();
        for (int i = 0; i < text.length(); i++) {
            FrameLayout slot = new FrameLayout(getContext());
            // Each digit is clipped to its own slot, so a rolling digit leaves at the
            // clock's top edge like a counter wheel instead of drifting into the date.
            slot.setClipChildren(true);
            slot.addView(glyph(text.charAt(i)));
            slots.add(slot);
            addView(slot, new LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT));
        }
        shown = text;
    }

    private TextView glyph(char c) {
        TextView glyph = new TextView(getContext());
        glyph.setText(String.valueOf(c));
        glyph.setTypeface(face);
        glyph.setTextColor(color);
        glyph.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, sizePx);
        glyph.setIncludeFontPadding(false);
        // Every digit the same width, so a change never shifts its neighbours.
        glyph.setFontFeatureSettings("'tnum'");
        setWeight(glyph, restWeight);
        if (shadowColor != 0) {
            glyph.setShadowLayer(shadowRadius, 0, shadowDy, shadowColor);
        }
        return glyph;
    }

    private static void setWeight(TextView glyph, int weight) {
        glyph.setFontVariationSettings("'wght' " + weight);
    }

    private void replace(FrameLayout slot, char c) {
        slot.removeAllViews();
        slot.addView(glyph(c));
    }

    /** The old digit rises and fades; the new one rises into its place. */
    private void roll(final FrameLayout slot, char c, long delay) {
        final View old = slot.getChildCount() > 0 ? slot.getChildAt(slot.getChildCount() - 1) : null;
        // Short travel, so the outgoing digit has faded before it reaches the date above.
        final float travel = sizePx * 0.26f;
        final TextView next = glyph(c);
        next.setAlpha(0f);
        next.setTranslationY(travel);
        slot.addView(next);
        if (old != null) {
            old.animate().translationY(-travel).alpha(0f)
                    .setStartDelay(delay).setDuration(ROLL_MS).setInterpolator(EASE)
                    .withEndAction(() -> slot.removeView(old)).start();
        }
        next.animate().translationY(0f).alpha(1f)
                .setStartDelay(delay + ROLL_MS / 3).setDuration(ROLL_MS).setInterpolator(EASE)
                .start();
    }

    /** Digits rise in one after another while the stroke thickens from a hairline. */
    void playEntrance() {
        float travel = sizePx * 0.3f;
        for (int i = 0; i < slots.size(); i++) {
            FrameLayout slot = slots.get(i);
            slot.setAlpha(0f);
            slot.setTranslationY(travel);
            slot.animate().alpha(1f).translationY(0f)
                    .setStartDelay(i * (long) STAGGER_MS).setDuration(ENTRANCE_MS)
                    .setInterpolator(EASE).start();
        }
        if (thicken != null) {
            thicken.cancel();
        }
        thicken = ValueAnimator.ofInt(HAIRLINE, restWeight);
        thicken.setDuration(THICKEN_MS);
        thicken.setInterpolator(EASE);
        thicken.addUpdateListener(animation -> {
            int weight = (int) animation.getAnimatedValue();
            forEachGlyph(glyph -> setWeight(glyph, weight));
        });
        thicken.start();
    }

    private void pulseColon() {
        int index = shown.indexOf(':');
        if (index < 0 || index >= slots.size()) {
            return;
        }
        final View colon = slots.get(index);
        colon.animate().alpha(COLON_LOW).setStartDelay(0).setDuration(COLON_FADE_MS)
                .setInterpolator(EASE)
                .withEndAction(() -> colon.animate().alpha(1f).setDuration(COLON_FADE_MS).start())
                .start();
    }

    private interface GlyphAction {
        void apply(TextView glyph);
    }

    private void forEachGlyph(GlyphAction action) {
        for (FrameLayout slot : slots) {
            for (int i = 0; i < slot.getChildCount(); i++) {
                if (slot.getChildAt(i) instanceof TextView) {
                    action.apply((TextView) slot.getChildAt(i));
                }
            }
        }
    }
}
