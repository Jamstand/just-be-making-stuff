package tv.glasshome.launcher;

import android.content.Context;
import android.graphics.Typeface;

/**
 * Red Hat Display for the clock and big titles, Red Hat Text for everything
 * else (the theme sets Text as the default). Bundled in res/font, licence in
 * FONT-LICENSE.txt.
 */
final class Fonts {

    private Fonts() {
    }

    private static Typeface displayLight;
    private static Typeface textRegular;
    private static Typeface textMedium;
    private static Typeface clock;
    private static Typeface displayHeavy;

    /** Red Hat Display ExtraBold: row titles and panel titles. */
    static synchronized Typeface displayHeavy(Context context) {
        if (displayHeavy == null) {
            displayHeavy = load(context, R.font.redhat_display_extrabold, "sans-serif-black");
        }
        return displayHeavy;
    }

    static synchronized Typeface displayLight(Context context) {
        if (displayLight == null) {
            displayLight = load(context, R.font.redhat_display_light, "sans-serif-light");
        }
        return displayLight;
    }

    static synchronized Typeface textRegular(Context context) {
        if (textRegular == null) {
            textRegular = load(context, R.font.redhat_text_regular, "sans-serif");
        }
        return textRegular;
    }

    static synchronized Typeface textMedium(Context context) {
        if (textMedium == null) {
            textMedium = load(context, R.font.redhat_text_medium, "sans-serif-medium");
        }
        return textMedium;
    }

    /** Big Shoulders Display, a variable font: the clock sets its weight per frame. */
    static synchronized Typeface clock(Context context) {
        if (clock == null) {
            clock = load(context, R.font.bigshoulders_clock, "sans-serif-condensed-light");
        }
        return clock;
    }

    private static Typeface load(Context context, int id, String fallback) {
        try {
            return context.getResources().getFont(id);
        } catch (RuntimeException e) {
            return Typeface.create(fallback, Typeface.NORMAL);
        }
    }
}
