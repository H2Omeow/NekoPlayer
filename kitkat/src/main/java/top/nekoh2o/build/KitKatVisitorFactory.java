package top.nekoh2o.build;

import com.android.build.api.instrumentation.AsmClassVisitorFactory;
import com.android.build.api.instrumentation.ClassContext;
import com.android.build.api.instrumentation.ClassData;
import com.android.build.api.instrumentation.InstrumentationParameters;
import org.objectweb.asm.ClassVisitor;

/** Android 构建插件的接口层，真正的改写在 {@link KitKatRewriter}。 */
public abstract class KitKatVisitorFactory implements AsmClassVisitorFactory<InstrumentationParameters.None> {
    @Override
    public ClassVisitor createClassVisitor(ClassContext context, ClassVisitor next) {
        return KitKatRewriter.create(next, (name, parent) -> {
            if (name.equals(parent)) return true;
            ClassData data = context.loadClassData(name.replace('/', '.'));
            String wanted = parent.replace('/', '.');
            return data != null && (data.getSuperClasses().contains(wanted) || data.getInterfaces().contains(wanted));
        });
    }

    @Override
    public boolean isInstrumentable(ClassData data) {
        return KitKatRewriter.shouldRewrite(data.getClassName().replace('.', '/'));
    }
}
