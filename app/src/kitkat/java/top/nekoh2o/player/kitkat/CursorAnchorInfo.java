package top.nekoh2o.player.kitkat;

import android.graphics.Matrix;

/** 对应 5.0 的 CursorAnchorInfo：告诉输入法光标在哪。4.4 的输入法收不到，所以内容都不记。 */
public final class CursorAnchorInfo {
    public static final int FLAG_HAS_VISIBLE_REGION = 1;
    public static final int FLAG_HAS_INVISIBLE_REGION = 2;
    public static final int FLAG_IS_RTL = 4;

    private CursorAnchorInfo() {}

    public static final class Builder {
        public Builder setSelectionRange(int start, int end) {
            return this;
        }

        public Builder setComposingText(int start, CharSequence text) {
            return this;
        }

        public Builder setInsertionMarkerLocation(float x, float top, float baseline, float bottom, int flags) {
            return this;
        }

        public Builder addCharacterBounds(int index, float left, float top, float right, float bottom, int flags) {
            return this;
        }

        public Builder setMatrix(Matrix matrix) {
            return this;
        }

        public CursorAnchorInfo build() {
            return new CursorAnchorInfo();
        }

        public void reset() {}
    }
}
