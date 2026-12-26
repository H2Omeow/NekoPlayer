package top.nekoh2o.player.kitkat;

import android.graphics.Path;
import android.graphics.PathMeasure;
import android.view.animation.Interpolator;

/** 对应 5.0 的 PathInterpolator：沿着从 (0,0) 到 (1,1) 的曲线取值。 */
public class PathInterpolator implements Interpolator {
    private static final int STEPS = 500;
    private final float[] x = new float[STEPS + 1];
    private final float[] y = new float[STEPS + 1];

    public PathInterpolator(Path path) {
        PathMeasure measure = new PathMeasure(path, false);
        float[] point = new float[2];
        for (int i = 0; i <= STEPS; i++) {
            measure.getPosTan(measure.getLength() * i / STEPS, point, null);
            x[i] = point[0];
            y[i] = point[1];
        }
    }

    public PathInterpolator(float controlX, float controlY) {
        this(quad(controlX, controlY));
    }

    public PathInterpolator(float x1, float y1, float x2, float y2) {
        this(cubic(x1, y1, x2, y2));
    }

    private static Path quad(float controlX, float controlY) {
        Path path = new Path();
        path.quadTo(controlX, controlY, 1, 1);
        return path;
    }

    private static Path cubic(float x1, float y1, float x2, float y2) {
        Path path = new Path();
        path.cubicTo(x1, y1, x2, y2, 1, 1);
        return path;
    }

    @Override
    public float getInterpolation(float t) {
        if (t <= 0) return 0;
        if (t >= 1) return 1;
        int low = 0;
        int high = STEPS;
        while (high - low > 1) {
            int middle = (low + high) / 2;
            if (t < x[middle]) high = middle; else low = middle;
        }
        float range = x[high] - x[low];
        return range == 0 ? y[low] : y[low] + (t - x[low]) / range * (y[high] - y[low]);
    }
}
