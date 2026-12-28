package top.nekoh2o.build;

import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;
import java.util.function.BiPredicate;
import org.objectweb.asm.ClassVisitor;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.Type;
import org.objectweb.asm.commons.ClassRemapper;
import org.objectweb.asm.commons.SimpleRemapper;

/**
 * 让面向 Android 5.0 编译的库能在 4.4 上运行。
 *
 * <p>4.4 没有的类换成 app/src/kitkat 里的同名兼容类；4.4 没有的方法换成对兼容类 Kk 静态方法的调用，
 * 第一个参数是原来的对象。只改调用的地方，不改库的源码，所以升级库版本时这里基本不用动。
 */
public final class KitKatRewriter extends ClassVisitor {
    static final String COMPAT = "top/nekoh2o/player/kitkat/";
    static final String KK = COMPAT + "Kk";

    private static final String[] CLASSES = {
        "android/graphics/Outline",
        "android/graphics/drawable/RippleDrawable",
        "android/graphics/drawable/VectorDrawable",
        "android/text/style/TtsSpan",
        "android/text/style/TtsSpan$Builder",
        "android/text/style/TtsSpan$SemioticClassBuilder",
        "android/text/style/TtsSpan$VerbatimBuilder",
        "android/util/Size",
        "android/util/SizeF",
        "android/view/ViewOutlineProvider",
        "android/view/animation/PathInterpolator",
        "android/view/inputmethod/CursorAnchorInfo",
        "android/view/inputmethod/CursorAnchorInfo$Builder",
    };

    private static final String MAP = "java/util/Map";

    /** 声明方法的类、方法名、参数和返回值。调用者写成子类也算。 */
    private static final String[] METHODS = {
        "android/view/View getElevation ()F",
        "android/view/View setElevation (F)V",
        "android/view/View getTranslationZ ()F",
        "android/view/View setTranslationZ (F)V",
        "android/view/View getZ ()F",
        "android/view/View setZ (F)V",
        "android/view/View getClipToOutline ()Z",
        "android/view/View setClipToOutline (Z)V",
        "android/view/View getOutlineProvider ()Landroid/view/ViewOutlineProvider;",
        "android/view/View setOutlineProvider (Landroid/view/ViewOutlineProvider;)V",
        "android/view/View invalidateOutline ()V",
        "android/view/View requestApplyInsets ()V",
        "android/view/View isNestedScrollingEnabled ()Z",
        "android/view/View setNestedScrollingEnabled (Z)V",
        "android/view/View startNestedScroll (I)Z",
        "android/view/View stopNestedScroll ()V",
        "android/view/View hasNestedScrollingParent ()Z",
        "android/view/View setBackgroundTintList (Landroid/content/res/ColorStateList;)V",
        "android/view/ViewGroup isTransitionGroup ()Z",
        "android/view/ViewGroup setTransitionGroup (Z)V",
        "android/view/InputDevice supportsSource (I)Z",
        "android/view/inputmethod/InputMethodManager updateCursorAnchorInfo (Landroid/view/View;Landroid/view/inputmethod/CursorAnchorInfo;)V",
        "android/graphics/Canvas drawArc (FFFFFFZLandroid/graphics/Paint;)V",
        "android/graphics/Canvas drawOval (FFFFLandroid/graphics/Paint;)V",
        "android/graphics/Canvas drawRoundRect (FFFFFFLandroid/graphics/Paint;)V",
        "android/graphics/Canvas saveLayer (FFFFLandroid/graphics/Paint;)I",
        "android/graphics/Canvas saveLayer (Landroid/graphics/RectF;Landroid/graphics/Paint;)I",
        "android/graphics/Canvas saveLayerAlpha (FFFFI)I",
        "android/graphics/Canvas saveLayerAlpha (Landroid/graphics/RectF;I)I",
        "android/graphics/Path isConvex ()Z",
        "android/graphics/Path addArc (FFFFFF)V",
        "android/graphics/Path addOval (FFFFLandroid/graphics/Path$Direction;)V",
        "android/graphics/Path addRoundRect (FFFFFFLandroid/graphics/Path$Direction;)V",
        "android/graphics/Path addRoundRect (FFFF[FLandroid/graphics/Path$Direction;)V",
        "android/graphics/Path arcTo (FFFFFFZ)V",
        "android/graphics/Paint getLetterSpacing ()F",
        "android/graphics/Paint setLetterSpacing (F)V",
        "android/graphics/Paint getFontFeatureSettings ()Ljava/lang/String;",
        "android/graphics/Paint setFontFeatureSettings (Ljava/lang/String;)V",
        "android/graphics/drawable/Drawable getColorFilter ()Landroid/graphics/ColorFilter;",
        "android/graphics/drawable/Drawable getDirtyBounds ()Landroid/graphics/Rect;",
        "android/graphics/drawable/Drawable setHotspot (FF)V",
        "android/graphics/drawable/Drawable setTint (I)V",
        "android/graphics/drawable/Drawable setTintList (Landroid/content/res/ColorStateList;)V",
        "android/graphics/drawable/Drawable setTintMode (Landroid/graphics/PorterDuff$Mode;)V",
        "android/widget/EdgeEffect setColor (I)V",
        "android/content/Context getDrawable (I)Landroid/graphics/drawable/Drawable;",
        "android/content/res/Resources getDrawable (ILandroid/content/res/Resources$Theme;)Landroid/graphics/drawable/Drawable;",
        "android/content/res/TypedArray getType (I)I",
        "android/content/res/TypedArray getChangingConfigurations ()I",
        "java/util/Locale toLanguageTag ()Ljava/lang/String;",
        "java/util/Locale getScript ()Ljava/lang/String;",
        "static java/util/Locale forLanguageTag (Ljava/lang/String;)Ljava/util/Locale;",
        MAP + " getOrDefault (Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;",
    };

    /** 自己画圆角裁剪的两个图层类：4.4 的 View 不会按轮廓裁剪，得在画内容之前补上。 */
    private static final Set<String> LAYERS = Set.of(
        "androidx/compose/ui/platform/ViewLayer", "androidx/compose/ui/graphics/layer/ViewLayer");

    /**
     * Compose 画文字用的画布，把每个方法转发给真正的画布。4.4 排版带样式的文字时调的是隐藏的
     * drawTextRun，最后的方向是 int；它没有转发这两个，字会画到空画布上，什么都不显示。
     */
    private static final String TEXT_CANVAS = "androidx/compose/ui/text/android/TextAndroidCanvas";
    private static final String CANVAS = "android/graphics/Canvas";
    static final String[] OLD_TEXT_RUNS = {
        "([CIIIIFFILandroid/graphics/Paint;)V", "(Ljava/lang/CharSequence;IIIIFFILandroid/graphics/Paint;)V"};

    private static final class Redirect {
        final String owner;
        final boolean isStatic;

        Redirect(String owner, boolean isStatic) {
            this.owner = owner;
            this.isStatic = isStatic;
        }
    }

    private static final Map<String, Redirect> REDIRECTS = new HashMap<>();
    private static final Set<String> NAMES = new HashSet<>();

    static {
        for (String line : METHODS) {
            boolean isStatic = line.startsWith("static ");
            String[] parts = (isStatic ? line.substring(7) : line).split(" ");
            REDIRECTS.put(parts[1] + parts[2], new Redirect(parts[0], isStatic));
            NAMES.add(parts[1]);
        }
    }

    /** 参数是（类，父类或接口），问前一个是不是后一个，或者继承、实现了它。 */
    private final BiPredicate<String, String> isSubclass;
    private String name;

    private KitKatRewriter(ClassVisitor next, BiPredicate<String, String> isSubclass) {
        super(Opcodes.ASM9, next);
        this.isSubclass = isSubclass;
    }

    /** 给测试用：改写后会出现的所有 Kk 方法，名字后面跟着参数和返回值。 */
    static Set<String> redirects() {
        Set<String> result = new HashSet<>();
        REDIRECTS.forEach((key, redirect) -> result.add(redirect.isStatic ? key : key.replace("(", "(L" + redirect.owner + ";")));
        return result;
    }

    /** 给测试用：换掉的类。 */
    static Set<String> replacedClasses() {
        return Set.of(CLASSES);
    }

    /** 兼容类自己不能改，否则会变成自己调自己。 */
    public static boolean shouldRewrite(String internalName) {
        return !internalName.startsWith(COMPAT);
    }

    public static ClassVisitor create(ClassVisitor next, BiPredicate<String, String> isSubclass) {
        Map<String, String> names = new HashMap<>();
        for (String original : CLASSES) {
            names.put(original, COMPAT + original.substring(original.lastIndexOf('/') + 1));
        }
        // 先改方法调用（还用着原来的类名），再统一换类名
        return new KitKatRewriter(new ClassRemapper(next, new SimpleRemapper(names)), isSubclass);
    }

    @Override
    public void visit(int version, int access, String name, String signature, String superName, String[] interfaces) {
        this.name = name;
        super.visit(version, access, name, signature, superName, interfaces);
    }

    @Override
    public MethodVisitor visitMethod(int access, String method, String descriptor, String signature, String[] exceptions) {
        MethodVisitor next = super.visitMethod(access, method, descriptor, signature, exceptions);
        if (next == null) return null;
        boolean clip = LAYERS.contains(name) && method.equals("dispatchDraw") && descriptor.equals("(Landroid/graphics/Canvas;)V");
        return new Calls(next, clip);
    }

    @Override
    public void visitEnd() {
        if (name.equals(TEXT_CANVAS)) for (String descriptor : OLD_TEXT_RUNS) forward("drawTextRun", descriptor);
        super.visitEnd();
    }

    private void forward(String method, String descriptor) {
        MethodVisitor code = super.visitMethod(Opcodes.ACC_PUBLIC, method, descriptor, null, null);
        code.visitCode();
        code.visitVarInsn(Opcodes.ALOAD, 0);
        code.visitFieldInsn(Opcodes.GETFIELD, name, "nativeCanvas", "L" + CANVAS + ";");
        int slot = 1;
        for (Type type : Type.getArgumentTypes(descriptor)) {
            code.visitVarInsn(type.getOpcode(Opcodes.ILOAD), slot);
            slot += type.getSize();
        }
        code.visitMethodInsn(Opcodes.INVOKEVIRTUAL, CANVAS, method, descriptor, false);
        code.visitInsn(Opcodes.RETURN);
        code.visitMaxs(slot, slot);
        code.visitEnd();
    }

    private final class Calls extends MethodVisitor {
        private final boolean clipFirst;

        Calls(MethodVisitor next, boolean clipFirst) {
            super(Opcodes.ASM9, next);
            this.clipFirst = clipFirst;
        }

        @Override
        public void visitCode() {
            super.visitCode();
            if (clipFirst) {
                super.visitVarInsn(Opcodes.ALOAD, 0);
                super.visitVarInsn(Opcodes.ALOAD, 1);
                super.visitMethodInsn(Opcodes.INVOKESTATIC, KK, "clipToOutline",
                    "(Landroid/view/View;Landroid/graphics/Canvas;)V", false);
            }
        }

        @Override
        public void visitMaxs(int maxStack, int maxLocals) {
            super.visitMaxs(maxStack + 2, maxLocals); // 上面和下面插入的指令最多多用两格
        }

        @Override
        public void visitMethodInsn(int opcode, String owner, String method, String descriptor, boolean isInterface) {
            // EdgeEffect.onPull(距离, 位置) 是 5.0 才有的，少传一个参数就是 4.4 的版本
            if (method.equals("onPull") && descriptor.equals("(FF)V") && isSubclass.test(owner, "android/widget/EdgeEffect")) {
                super.visitInsn(Opcodes.POP);
                super.visitMethodInsn(opcode, owner, method, "(F)V", isInterface);
                return;
            }
            if (NAMES.contains(method)) {
                Redirect redirect = REDIRECTS.get(method + descriptor);
                // 用 super 调父类的方法一般不改。接口的默认方法例外：4.4 遇到用 super 调它没有的接口方法，
                // 会判定整个类不合法，Compose 一启动就闪退
                boolean keep = opcode == Opcodes.INVOKESPECIAL && redirect != null && !redirect.owner.equals(MAP);
                if (redirect != null && !keep && redirect.isStatic == (opcode == Opcodes.INVOKESTATIC)
                    && isSubclass.test(owner, redirect.owner)) {
                    String full = redirect.isStatic ? descriptor : "(L" + redirect.owner + ";" + descriptor.substring(1);
                    super.visitMethodInsn(Opcodes.INVOKESTATIC, KK, method, full, false);
                    return;
                }
            }
            super.visitMethodInsn(opcode, owner, method, descriptor, isInterface);
        }

        @Override
        public void visitFieldInsn(int opcode, String owner, String field, String descriptor) {
            // Compose 的水波纹在预览环境里用纯绘制版本，不依赖 5.0 的 RippleDrawable；让它以为自己在预览里
            if (name.equals("androidx/compose/material/ripple/Ripple_androidKt")
                && owner.equals("android/os/Build") && field.equals("DEVICE")) {
                super.visitLdcInsn("layoutlib");
                return;
            }
            super.visitFieldInsn(opcode, owner, field, descriptor);
            // OkHttp 4 一看到低于 21 就拒绝工作，其实用到的接口 4.4 都有
            if (name.startsWith("okhttp3/internal/platform/")
                && owner.equals("android/os/Build$VERSION") && field.equals("SDK_INT")) {
                super.visitIntInsn(Opcodes.BIPUSH, 21);
                super.visitMethodInsn(Opcodes.INVOKESTATIC, "java/lang/Math", "max", "(II)I", false);
            }
        }
    }
}
