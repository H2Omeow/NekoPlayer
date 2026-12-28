package top.nekoh2o.player.kitkat;

import android.view.View;

/** 对应 5.0 的 android.view.ViewOutlineProvider。 */
public abstract class ViewOutlineProvider {
    public static final ViewOutlineProvider BOUNDS = new ViewOutlineProvider() {
        @Override
        public void getOutline(View view, Outline outline) {
            outline.setRect(0, 0, view.getWidth(), view.getHeight());
        }
    };

    public static final ViewOutlineProvider PADDED_BOUNDS = new ViewOutlineProvider() {
        @Override
        public void getOutline(View view, Outline outline) {
            outline.setRect(view.getPaddingLeft(), view.getPaddingTop(),
                view.getWidth() - view.getPaddingRight(), view.getHeight() - view.getPaddingBottom());
        }
    };

    public static final ViewOutlineProvider BACKGROUND = BOUNDS;

    public abstract void getOutline(View view, Outline outline);
}
