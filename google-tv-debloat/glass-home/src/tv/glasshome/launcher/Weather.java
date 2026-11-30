package tv.glasshome.launcher;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.IOException;
import java.net.URLEncoder;
import java.util.Locale;

/**
 * The weather beside the date, from Open-Meteo: free, and it needs no key.
 * You give a city or ZIP code once; it is looked up to a place, and the
 * current temperature and conditions are fetched for that place.
 */
final class Weather {

    private Weather() {
    }

    static final String PREF_PLACE = "weather_place";
    static final String PREF_LAT = "weather_lat";
    static final String PREF_LON = "weather_lon";
    static final String PREF_FAHRENHEIT = "weather_fahrenheit";
    static final String PREF_TEXT = "weather_text";
    static final String PREF_TIME = "weather_time";
    static final long REFRESH_MS = 30 * 60 * 1000L;

    /** A place found for what was typed. */
    static final class Place {
        String name = "";
        String lat = "";
        String lon = "";
        boolean fahrenheit;
    }

    /** Finds a city or ZIP code. Throws with a message fit to show if nothing matches. */
    static Place find(String query) throws IOException, JSONException {
        String url = "https://geocoding-api.open-meteo.com/v1/search?count=1&language=en&format=json&name="
                + URLEncoder.encode(query.trim(), "UTF-8");
        JSONArray results = new JSONObject(Videos.get(url, null)).optJSONArray("results");
        if (results == null || results.length() == 0) {
            throw new IOException("No place called \"" + query.trim() + "\" was found");
        }
        JSONObject hit = results.getJSONObject(0);
        Place place = new Place();
        String region = hit.optString("admin1");
        place.name = hit.optString("name") + (region.isEmpty() ? "" : ", " + region);
        place.lat = String.valueOf(hit.getDouble("latitude"));
        place.lon = String.valueOf(hit.getDouble("longitude"));
        // The few countries that use Fahrenheit day to day.
        String country = hit.optString("country_code").toUpperCase(Locale.US);
        place.fahrenheit = country.equals("US") || country.equals("LR") || country.equals("MM")
                || country.equals("BS") || country.equals("KY") || country.equals("PW");
        return place;
    }

    /** Current conditions as short text, like "61° Cloudy". */
    static String current(String lat, String lon, boolean fahrenheit)
            throws IOException, JSONException {
        String url = "https://api.open-meteo.com/v1/forecast?current=temperature_2m,weather_code"
                + "&timezone=auto&latitude=" + URLEncoder.encode(lat, "UTF-8")
                + "&longitude=" + URLEncoder.encode(lon, "UTF-8")
                + (fahrenheit ? "&temperature_unit=fahrenheit" : "");
        JSONObject now = new JSONObject(Videos.get(url, null)).getJSONObject("current");
        long degrees = Math.round(now.getDouble("temperature_2m"));
        return degrees + "° " + describe(now.optInt("weather_code", -1));
    }

    /** Open-Meteo reports conditions as WMO weather codes. */
    static String describe(int code) {
        switch (code) {
            case 0: return "Clear";
            case 1: return "Mostly clear";
            case 2: return "Partly cloudy";
            case 3: return "Cloudy";
            case 45: case 48: return "Fog";
            case 51: case 53: case 55: return "Drizzle";
            case 56: case 57: return "Freezing drizzle";
            case 61: case 63: return "Rain";
            case 65: return "Heavy rain";
            case 66: case 67: return "Freezing rain";
            case 71: case 73: return "Snow";
            case 75: return "Heavy snow";
            case 77: return "Snow grains";
            case 80: case 81: case 82: return "Showers";
            case 85: case 86: return "Snow showers";
            case 95: return "Thunderstorm";
            case 96: case 99: return "Thunderstorm, hail";
            default: return "";
        }
    }

    /** Looks a place up and saves it, so the clock shows its weather from now on. */
    static String setPlace(Apps.Prefs prefs, String query) throws IOException, JSONException {
        if (query == null || query.trim().isEmpty()) {
            prefs.saveText(PREF_PLACE, "");
            prefs.saveText(PREF_TEXT, "");
            return "";
        }
        Place place = find(query);
        prefs.saveText(PREF_PLACE, place.name);
        prefs.saveText(PREF_LAT, place.lat);
        prefs.saveText(PREF_LON, place.lon);
        prefs.saveFlag(PREF_FAHRENHEIT, place.fahrenheit);
        prefs.saveTime(PREF_TIME, 0L);
        return place.name;
    }

    /** Fetches the weather for the saved place and stores it. Slow: call off the main thread. */
    static String refresh(Apps.Prefs prefs) throws IOException, JSONException {
        String lat = prefs.text(PREF_LAT);
        if (prefs.text(PREF_PLACE).isEmpty() || lat.isEmpty()) {
            return "";
        }
        String text = current(lat, prefs.text(PREF_LON), prefs.flag(PREF_FAHRENHEIT));
        prefs.saveText(PREF_TEXT, text);
        prefs.saveTime(PREF_TIME, System.currentTimeMillis());
        return text;
    }
}
