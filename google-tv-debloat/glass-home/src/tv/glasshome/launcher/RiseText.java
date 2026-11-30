package tv.glasshome.launcher;

import android.animation.ValueAnimator;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.text.TextPaint;
import android.view.animation.DecelerateInterpolator;
import android.widget.TextView;

/**
 * A one-line label whose letters can rise into place one after another. Used
 * for row titles when you move onto a row. At rest it draws like any TextView.
 */
final class RiseText extends TextView {

    private static final int BASE_MS = 260;
    private static final int PER_LETTER_MS = 28;
    /** Each letter animates over this share of the whole run; the rest is stagger. */
    private static final float LETTER_SHARE = 0.5f;

    private float progress = 1f;
    private ValueAnimator animator;

    RiseText(Context context) {
        super(context);
        setSingleLine(true);
    }

    void rise() {
        CharSequence text = getText();
        if (text == null || text.length() == 0) {
            return;
        }
        if (animator != null) {
            animator.cancel();
        }
        animator = ValueAnimator.ofFloat(0f, 1f);
        animator.setDuration(BASE_MS + PER_LETTER_MS * (long) text.length());
        animator.setInterpolator(new DecelerateInterpolator(1.5f));
        animator.addUpdateListener(animation -> {
            progress = (float) animation.getAnimatedValue();
            invalidate();
        });
        progress = 0f;
        animator.start();
    }

    @Override
    protected void onDraw(Canvas canvas) {
        if (progress >= 1f) {
            super.onDraw(canvas);
            return;
        }
        String text = getText().toString();
        int count = text.length();
        TextPaint paint = getPaint();
        int color = getCurrentTextColor();
        paint.setColor(color);
        float baseAlpha = Color.alpha(color) / 255f;
        float rise = getTextSize() * 0.6f;
        float stagger = count > 1 ? (1f - LETTER_SHARE) / (count - 1) : 0f;
        float x = getCompoundPaddingLeft();
        float baseline = getBaseline();
        for (int i = 0; i < count; i++) {
            float t = (progress - i * stagger) / LETTER_SHARE;
            t = Math.max(0f, Math.min(1f, t));
            float eased = 1f - (1f - t) * (1f - t) * (1f - t);
            paint.setAlpha(Math.round(255 * baseAlpha * t));
            canvas.drawText(text, i, i + 1, x, baseline + (1f - eased) * rise, paint);
            x += paint.measureText(text, i, i + 1);
        }
        paint.setAlpha(Math.round(255 * baseAlpha));
    }
}
