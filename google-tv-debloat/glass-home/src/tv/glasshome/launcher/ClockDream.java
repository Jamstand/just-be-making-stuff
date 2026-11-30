package tv.glasshome.launcher;

import android.graphics.Color;
import android.graphics.Typeface;
import android.os.Handler;
import android.os.Looper;
import android.service.dreams.DreamService;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextClock;

import java.util.Random;

/**
 * The screensaver: the same drifting gradient as the home screen with a large
 * clock. The clock moves to a new spot every minute so nothing stays lit in
 * one place on the panel.
 */
public class ClockDream extends DreamService {

    private static final long MOVE_EVERY_MS = 60 * 1000L;
    private static final long MOVE_DURATION_MS = 4000L;

    private final Handler handler = new Handler(Looper.getMainLooper());
    private final Random random = new Random();
    private GradientView background;
    private LinearLayout clock;
    private RollingClock time;
    private EdgeGlow glow;

    private final Runnable moveClock = new Runnable() {
        @Override
        public void run() {
            if (clock != null && background != null && background.getWidth() > 0) {
                // Wander within the middle half of the screen.
                // The clock is large, so it only wanders a little.
                float rangeX = background.getWidth() * 0.10f;
                float rangeY = background.getHeight() * 0.06f;
                clock.animate()
                        .translationX((random.nextFloat() * 2f - 1f) * rangeX)
                        .translationY((random.nextFloat() * 2f - 1f) * rangeY)
                        .setDuration(MOVE_DURATION_MS).start();
            }
            handler.postDelayed(this, MOVE_EVERY_MS);
        }
    };

    @Override
    public void onAttachedToWindow() {
        super.onAttachedToWindow();
        setInteractive(false); // Any button press ends the screensaver.
        setFullscreen(true);
        setScreenBright(false);

        Apps.Prefs prefs = new Apps.Prefs(this);
        FrameLayout root = new FrameLayout(this);

        background = new GradientView(this);
        background.setPalette(prefs.palette());
        background.setMotion(true); // Always moving here, whatever the home screen setting.
        background.setDim(0.45f);
        root.addView(background, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        glow = new EdgeGlow(this);
        glow.setGlowColor(GradientView.accentColor(prefs.palette()));
        root.addView(glow, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        clock = new LinearLayout(this);
        clock.setOrientation(LinearLayout.VERTICAL);
        clock.setGravity(Gravity.CENTER_HORIZONTAL);

        int lamp = GradientView.clockColor(prefs.palette());
        float density = getResources().getDisplayMetrics().density;

        // The date sits small above the time, both lit by the theme's lamp.
        TextClock date = new TextClock(this);
        date.setFormat12Hour("EEEE, MMMM d");
        date.setFormat24Hour("EEEE, MMMM d");
        date.setTextColor((lamp & 0x00FFFFFF) | 0xC0000000);
        date.setTextSize(TypedValue.COMPLEX_UNIT_SP, 22);
        date.setTypeface(Fonts.textMedium(this));
        date.setShadowLayer(12 * density, 0, 4 * density, 0x80000000);
        clock.addView(date);

        // The time fills about half the screen's height.
        time = new RollingClock(this);
        time.setSizePx(getResources().getDisplayMetrics().heightPixels * 0.5f);
        time.setRestWeight(180);
        time.setClockColor(lamp);
        time.setClockShadow(32 * density, 12 * density, 0x99000000);
        time.setColonTick(true);
        clock.addView(time);

        FrameLayout.LayoutParams clockParams = new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        clockParams.gravity = Gravity.CENTER;
        root.addView(clock, clockParams);

        setContentView(root);
    }

    @Override
    public void onDreamingStarted() {
        super.onDreamingStarted();
        if (background != null) {
            background.setRunning(true);
        }
        handler.postDelayed(moveClock, 2000L);
        if (time != null) {
            time.start();
            time.playEntrance();
        }
        if (glow != null) {
            glow.setRunning(true);
        }
    }

    @Override
    public void onDreamingStopped() {
        handler.removeCallbacks(moveClock);
        if (time != null) {
            time.stop();
        }
        if (glow != null) {
            glow.setRunning(false);
        }
        if (background != null) {
            background.setRunning(false);
        }
        super.onDreamingStopped();
    }

    @Override
    public void onDetachedFromWindow() {
        handler.removeCallbacks(moveClock);
        super.onDetachedFromWindow();
    }
}
