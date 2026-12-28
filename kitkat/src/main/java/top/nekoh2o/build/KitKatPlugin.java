package top.nekoh2o.build;

import com.android.build.api.instrumentation.FramesComputationMode;
import com.android.build.api.instrumentation.InstrumentationScope;
import com.android.build.api.variant.ApplicationAndroidComponentsExtension;
import kotlin.Unit;
import org.gradle.api.Plugin;
import org.gradle.api.Project;

/** 编安卓 4.4 专用包时，把应用和所有库的字节码都过一遍 {@link KitKatRewriter}。 */
public final class KitKatPlugin implements Plugin<Project> {
    @Override
    public void apply(Project project) {
        ApplicationAndroidComponentsExtension android =
            project.getExtensions().getByType(ApplicationAndroidComponentsExtension.class);
        android.onVariants(android.selector().all(), variant -> {
            variant.getInstrumentation().transformClassesWith(
                KitKatVisitorFactory.class, InstrumentationScope.ALL, parameters -> Unit.INSTANCE);
            variant.getInstrumentation().setAsmFramesComputationMode(FramesComputationMode.COPY_FRAMES);
        });
    }
}
