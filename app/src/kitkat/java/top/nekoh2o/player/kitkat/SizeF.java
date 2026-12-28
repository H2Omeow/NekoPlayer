package top.nekoh2o.player.kitkat;

/** 对应 5.0 的 android.util.SizeF。 */
public final class SizeF {
    private final float width;
    private final float height;

    public SizeF(float width, float height) {
        this.width = width;
        this.height = height;
    }

    public float getWidth() {
        return width;
    }

    public float getHeight() {
        return height;
    }

    @Override
    public boolean equals(Object other) {
        return other instanceof SizeF && ((SizeF) other).width == width && ((SizeF) other).height == height;
    }

    @Override
    public int hashCode() {
        return Float.floatToIntBits(width) ^ Float.floatToIntBits(height);
    }

    @Override
    public String toString() {
        return width + "x" + height;
    }
}
