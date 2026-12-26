package top.nekoh2o.player.kitkat;

import android.graphics.Path;
import android.graphics.Rect;

/** 对应 5.0 的 android.graphics.Outline。4.4 不画阴影，这里只记下形状，裁剪圆角时用。 */
public final class Outline {
    static final int EMPTY = 0;
    static final int ROUND_RECT = 1;
    static final int PATH = 2;

    int kind = EMPTY;
    final Rect rect = new Rect();
    float radius;
    private float alpha;

    public Outline() {}

    public Outline(Outline other) {
        set(other);
    }

    public void set(Outline other) {
        kind = other.kind;
        rect.set(other.rect);
        radius = other.radius;
        alpha = other.alpha;
    }

    public void setEmpty() {
        kind = EMPTY;
        rect.setEmpty();
        radius = 0;
    }

    public boolean isEmpty() {
        return kind == EMPTY;
    }

    /** 路径形状返回 false，Compose 会改用自己的路径裁剪。 */
    public boolean canClip() {
        return kind != PATH;
    }

    public void setAlpha(float value) {
        alpha = value;
    }

    public float getAlpha() {
        return alpha;
    }

    public void setRect(int left, int top, int right, int bottom) {
        setRoundRect(left, top, right, bottom, 0);
    }

    public void setRect(Rect value) {
        setRect(value.left, value.top, value.right, value.bottom);
    }

    public void setRoundRect(int left, int top, int right, int bottom, float cornerRadius) {
        if (left >= right || top >= bottom) {
            setEmpty();
            return;
        }
        kind = ROUND_RECT;
        rect.set(left, top, right, bottom);
        radius = cornerRadius;
    }

    public void setRoundRect(Rect value, float cornerRadius) {
        setRoundRect(value.left, value.top, value.right, value.bottom, cornerRadius);
    }

    public void setOval(int left, int top, int right, int bottom) {
        if (bottom - top == right - left) {
            setRoundRect(left, top, right, bottom, (bottom - top) / 2f);
        } else {
            setEmpty();
            kind = PATH;
        }
    }

    public void setOval(Rect value) {
        setOval(value.left, value.top, value.right, value.bottom);
    }

    public void setConvexPath(Path path) {
        setEmpty();
        kind = path.isEmpty() ? EMPTY : PATH;
    }

    public void setPath(Path path) {
        setConvexPath(path);
    }

    public void offset(int dx, int dy) {
        rect.offset(dx, dy);
    }
}
