package top.nekoh2o.player.kitkat;

import android.content.res.ColorStateList;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.LayerDrawable;

/** 对应 5.0 的 RippleDrawable。4.4 上水波纹走 Compose 自己画的版本，这个类只让引用它的代码能加载。 */
public class RippleDrawable extends LayerDrawable {
    public static final int RADIUS_AUTO = -1;

    public RippleDrawable(ColorStateList color, Drawable content, Drawable mask) {
        super(new Drawable[] {content != null ? content : new ColorDrawable(0)});
    }

    public void setColor(ColorStateList color) {}

    public void setRadius(int radius) {}
}
