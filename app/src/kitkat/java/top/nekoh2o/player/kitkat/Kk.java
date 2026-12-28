package top.nekoh2o.player.kitkat;

import android.content.Context;
import android.content.res.ColorStateList;
import android.content.res.Resources;
import android.content.res.TypedArray;
import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.PorterDuff;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.drawable.Drawable;
import android.util.TypedValue;
import android.view.InputDevice;
import android.view.View;
import android.view.ViewGroup;
import android.view.inputmethod.InputMethodManager;
import android.widget.EdgeEffect;
import java.util.Locale;
import java.util.Map;
import top.nekoh2o.player.R;

/**
 * 5.0 才有的方法在 4.4 上的替代。编译 4.4 专用包时，所有库里对这些方法的调用都会改成调用这里，
 * 对照表在 kitkat/src/main/java/top/nekoh2o/build/KitKatRewriter.java，两边的签名必须一致。
 */
public final class Kk {
    private Kk() {}

    // ---------- View：没有阴影，圆角裁剪自己做 ----------

    private static final class Clip {
        boolean enabled;
        ViewOutlineProvider provider = ViewOutlineProvider.BACKGROUND;
        final Outline outline = new Outline();
        final Path path = new Path();
        final RectF rect = new RectF();
    }

    private static Clip clip(View view) {
        Clip clip = (Clip) view.getTag(R.id.kitkat_clip);
        if (clip == null) {
            clip = new Clip();
            view.setTag(R.id.kitkat_clip, clip);
        }
        return clip;
    }

    /** 阴影高度永远是 0，Compose 就不会去用 5.0 才有的 Z 轴绘制。 */
    public static float getElevation(View view) {
        return 0;
    }

    public static void setElevation(View view, float value) {}

    public static float getTranslationZ(View view) {
        return 0;
    }

    public static void setTranslationZ(View view, float value) {}

    public static float getZ(View view) {
        return 0;
    }

    public static void setZ(View view, float value) {}

    public static boolean getClipToOutline(View view) {
        Clip clip = (Clip) view.getTag(R.id.kitkat_clip);
        return clip != null && clip.enabled;
    }

    public static void setClipToOutline(View view, boolean value) {
        if (getClipToOutline(view) == value) return;
        clip(view).enabled = value;
        view.invalidate();
    }

    public static ViewOutlineProvider getOutlineProvider(View view) {
        Clip clip = (Clip) view.getTag(R.id.kitkat_clip);
        return clip == null ? ViewOutlineProvider.BACKGROUND : clip.provider;
    }

    public static void setOutlineProvider(View view, ViewOutlineProvider value) {
        clip(view).provider = value;
        invalidateOutline(view);
    }

    public static void invalidateOutline(View view) {
        if (getClipToOutline(view)) view.invalidate();
    }

    /** 在图层画自己的内容之前调用，效果等于 5.0 的 clipToOutline。画布的状态由调用者恢复。 */
    public static void clipToOutline(View view, Canvas canvas) {
        Clip clip = (Clip) view.getTag(R.id.kitkat_clip);
        if (clip == null || !clip.enabled || clip.provider == null) return;
        Outline outline = clip.outline;
        outline.setEmpty();
        clip.provider.getOutline(view, outline);
        if (outline.kind != Outline.ROUND_RECT) return;
        if (outline.radius <= 0) {
            canvas.clipRect(outline.rect);
        } else {
            clip.rect.set(outline.rect);
            clip.path.reset();
            clip.path.addRoundRect(clip.rect, outline.radius, outline.radius, Path.Direction.CW);
            canvas.clipPath(clip.path);
        }
    }

    public static void requestApplyInsets(View view) {
        view.requestFitSystemWindows();
    }

    public static boolean isNestedScrollingEnabled(View view) {
        return false;
    }

    public static void setNestedScrollingEnabled(View view, boolean value) {}

    public static boolean startNestedScroll(View view, int axes) {
        return false;
    }

    public static void stopNestedScroll(View view) {}

    public static boolean hasNestedScrollingParent(View view) {
        return false;
    }

    public static void setBackgroundTintList(View view, ColorStateList tint) {}

    public static boolean isTransitionGroup(ViewGroup group) {
        return false;
    }

    public static void setTransitionGroup(ViewGroup group, boolean value) {}

    public static boolean supportsSource(InputDevice device, int source) {
        return (device.getSources() & source) == source;
    }

    public static void updateCursorAnchorInfo(InputMethodManager manager, View view, CursorAnchorInfo info) {}

    // ---------- 画布和路径：四个坐标换成矩形 ----------

    private static final ThreadLocal<RectF> RECT = new ThreadLocal<RectF>() {
        @Override
        protected RectF initialValue() {
            return new RectF();
        }
    };

    private static RectF rect(float left, float top, float right, float bottom) {
        RectF rect = RECT.get();
        rect.set(left, top, right, bottom);
        return rect;
    }

    public static void drawArc(Canvas canvas, float left, float top, float right, float bottom,
            float start, float sweep, boolean useCenter, Paint paint) {
        canvas.drawArc(rect(left, top, right, bottom), start, sweep, useCenter, paint);
    }

    public static void drawOval(Canvas canvas, float left, float top, float right, float bottom, Paint paint) {
        canvas.drawOval(rect(left, top, right, bottom), paint);
    }

    public static void drawRoundRect(Canvas canvas, float left, float top, float right, float bottom,
            float rx, float ry, Paint paint) {
        canvas.drawRoundRect(rect(left, top, right, bottom), rx, ry, paint);
    }

    public static int saveLayer(Canvas canvas, float left, float top, float right, float bottom, Paint paint) {
        return canvas.saveLayer(left, top, right, bottom, paint, Canvas.ALL_SAVE_FLAG);
    }

    public static int saveLayer(Canvas canvas, RectF bounds, Paint paint) {
        return canvas.saveLayer(bounds, paint, Canvas.ALL_SAVE_FLAG);
    }

    public static int saveLayerAlpha(Canvas canvas, float left, float top, float right, float bottom, int alpha) {
        return canvas.saveLayerAlpha(left, top, right, bottom, alpha, Canvas.ALL_SAVE_FLAG);
    }

    public static int saveLayerAlpha(Canvas canvas, RectF bounds, int alpha) {
        return canvas.saveLayerAlpha(bounds, alpha, Canvas.ALL_SAVE_FLAG);
    }

    /** 一律当成不是凸的，Compose 就会用路径裁剪，而不是交给系统。 */
    public static boolean isConvex(Path path) {
        return false;
    }

    public static void addArc(Path path, float left, float top, float right, float bottom, float start, float sweep) {
        path.addArc(rect(left, top, right, bottom), start, sweep);
    }

    public static void addOval(Path path, float left, float top, float right, float bottom, Path.Direction direction) {
        path.addOval(rect(left, top, right, bottom), direction);
    }

    public static void addRoundRect(Path path, float left, float top, float right, float bottom,
            float rx, float ry, Path.Direction direction) {
        path.addRoundRect(rect(left, top, right, bottom), rx, ry, direction);
    }

    public static void addRoundRect(Path path, float left, float top, float right, float bottom,
            float[] radii, Path.Direction direction) {
        path.addRoundRect(rect(left, top, right, bottom), radii, direction);
    }

    public static void arcTo(Path path, float left, float top, float right, float bottom,
            float start, float sweep, boolean forceMoveTo) {
        path.arcTo(rect(left, top, right, bottom), start, sweep, forceMoveTo);
    }

    // ---------- 文字：没有字间距和字体特性 ----------

    public static float getLetterSpacing(Paint paint) {
        return 0;
    }

    public static void setLetterSpacing(Paint paint, float value) {}

    public static String getFontFeatureSettings(Paint paint) {
        return null;
    }

    public static void setFontFeatureSettings(Paint paint, String value) {}

    // ---------- 图片和资源 ----------

    public static ColorFilter getColorFilter(Drawable drawable) {
        return null;
    }

    public static Rect getDirtyBounds(Drawable drawable) {
        return drawable.getBounds();
    }

    public static void setHotspot(Drawable drawable, float x, float y) {}

    public static void setTint(Drawable drawable, int color) {
        drawable.setColorFilter(color, PorterDuff.Mode.SRC_IN);
    }

    public static void setTintList(Drawable drawable, ColorStateList tint) {
        if (tint == null) drawable.clearColorFilter(); else setTint(drawable, tint.getDefaultColor());
    }

    public static void setTintMode(Drawable drawable, PorterDuff.Mode mode) {}

    public static void setColor(EdgeEffect effect, int color) {}

    public static Drawable getDrawable(Context context, int id) {
        return context.getResources().getDrawable(id);
    }

    public static Drawable getDrawable(Resources resources, int id, Resources.Theme theme) {
        return resources.getDrawable(id);
    }

    public static int getType(TypedArray array, int index) {
        TypedValue value = array.peekValue(index);
        return value == null ? TypedValue.TYPE_NULL : value.type;
    }

    public static int getChangingConfigurations(TypedArray array) {
        return 0;
    }

    // ---------- 语言标签（zh-Hans-CN 这类） ----------

    public static String toLanguageTag(Locale locale) {
        String language = locale.getLanguage();
        if (language.length() == 0) return "und";
        // Java 里几个旧代码，标准写法不一样
        if (language.equals("iw")) language = "he";
        else if (language.equals("in")) language = "id";
        else if (language.equals("ji")) language = "yi";
        return locale.getCountry().length() == 0 ? language : language + "-" + locale.getCountry();
    }

    /** 4.4 的 Locale 存不下文字（Hans、Hant），简繁按地区区分。 */
    public static Locale forLanguageTag(String tag) {
        String[] parts = tag.replace('_', '-').split("-");
        String script = "";
        String region = "";
        for (int i = 1; i < parts.length; i++) {
            String part = parts[i];
            if (part.length() == 1) break; // 后面是扩展
            if (part.length() == 4 && Character.isLetter(part.charAt(0)) && script.isEmpty()) script = part;
            else if ((part.length() == 2 || part.length() == 3 && Character.isDigit(part.charAt(0))) && region.isEmpty()) region = part;
        }
        String language = parts[0].equalsIgnoreCase("und") ? "" : parts[0].toLowerCase(Locale.ROOT);
        if (region.isEmpty() && language.equals("zh")) {
            region = script.equalsIgnoreCase("Hant") ? "TW" : script.equalsIgnoreCase("Hans") ? "CN" : "";
        }
        return new Locale(language, region.toUpperCase(Locale.ROOT));
    }

    public static Object getOrDefault(Map map, Object key, Object fallback) {
        Object value = map.get(key);
        return value != null || map.containsKey(key) ? value : fallback;
    }

    public static String getScript(Locale locale) {
        return "";
    }
}
