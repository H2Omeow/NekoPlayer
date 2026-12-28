package top.nekoh2o.build;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Set;
import java.util.TreeSet;
import java.util.function.BiPredicate;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import org.junit.Test;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassVisitor;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.Type;

public class KitKatRewriterTest {
    private static final Path COMPAT = Path.of("../app/src/kitkat/java/top/nekoh2o/player/kitkat");
    private static final BiPredicate<String, String> SAME = String::equals;

    private interface Body {
        void write(MethodVisitor code);
    }

    /** 造一个只有一个方法的类，改写后列出里面的指令。 */
    private static List<String> rewrite(String className, String parent, String method, String descriptor, Body body, BiPredicate<String, String> isSubclass) {
        ClassWriter writer = new ClassWriter(ClassWriter.COMPUTE_MAXS);
        writer.visit(Opcodes.V1_8, Opcodes.ACC_PUBLIC, className, null, parent, null);
        MethodVisitor code = writer.visitMethod(Opcodes.ACC_PUBLIC, method, descriptor, null, null);
        code.visitCode();
        body.write(code);
        code.visitInsn(Opcodes.RETURN);
        code.visitMaxs(0, 0);
        code.visitEnd();
        writer.visitEnd();

        ClassWriter result = new ClassWriter(0);
        new ClassReader(writer.toByteArray()).accept(KitKatRewriter.create(result, isSubclass), 0);
        List<String> seen = new ArrayList<>();
        new ClassReader(result.toByteArray()).accept(new ClassVisitor(Opcodes.ASM9) {
            @Override
            public void visit(int version, int access, String name, String signature, String superName, String[] interfaces) {
                seen.add("extends " + superName);
            }

            @Override
            public MethodVisitor visitMethod(int access, String name, String desc, String signature, String[] exceptions) {
                return new MethodVisitor(Opcodes.ASM9) {
                    @Override
                    public void visitMethodInsn(int opcode, String owner, String name, String desc, boolean isInterface) {
                        seen.add((opcode == Opcodes.INVOKESTATIC ? "static " : opcode == Opcodes.INVOKESPECIAL ? "special " : "") + owner + "." + name + desc);
                    }

                    @Override
                    public void visitInsn(int opcode) {
                        if (opcode == Opcodes.POP) seen.add("pop");
                    }

                    @Override
                    public void visitLdcInsn(Object value) {
                        seen.add("ldc " + value);
                    }
                };
            }
        }, 0);
        return seen;
    }

    private static List<String> call(int opcode, String owner, String name, String descriptor, BiPredicate<String, String> isSubclass) {
        return rewrite("lib/Sample", "java/lang/Object", "run", "()V", code -> code.visitMethodInsn(opcode, owner, name, descriptor, false), isSubclass);
    }

    @Test
    public void missingMethodsBecomeStaticCalls() {
        assertTrue(call(Opcodes.INVOKEVIRTUAL, "android/view/View", "setElevation", "(F)V", SAME)
            .contains("static top/nekoh2o/player/kitkat/Kk.setElevation(Landroid/view/View;F)V"));
        assertTrue(call(Opcodes.INVOKESTATIC, "java/util/Locale", "forLanguageTag", "(Ljava/lang/String;)Ljava/util/Locale;", SAME)
            .contains("static top/nekoh2o/player/kitkat/Kk.forLanguageTag(Ljava/lang/String;)Ljava/util/Locale;"));
    }

    @Test
    public void subclassesCount() {
        BiPredicate<String, String> hierarchy = (name, parent) -> name.equals("lib/MyView") && parent.equals("android/view/View");
        assertTrue(call(Opcodes.INVOKEVIRTUAL, "lib/MyView", "setClipToOutline", "(Z)V", hierarchy)
            .contains("static top/nekoh2o/player/kitkat/Kk.setClipToOutline(Landroid/view/View;Z)V"));
        assertTrue(call(Opcodes.INVOKEVIRTUAL, "lib/Other", "setClipToOutline", "(Z)V", hierarchy).contains("lib/Other.setClipToOutline(Z)V"));
    }

    @Test
    public void otherOverloadsAndSuperCallsStay() {
        String old = "(Landroid/graphics/RectF;FFLandroid/graphics/Paint;)V";
        assertTrue(call(Opcodes.INVOKEVIRTUAL, "android/graphics/Canvas", "drawRoundRect", old, SAME).contains("android/graphics/Canvas.drawRoundRect" + old));
        assertTrue(call(Opcodes.INVOKESPECIAL, "android/view/View", "setElevation", "(F)V", SAME).contains("special android/view/View.setElevation(F)V"));
    }

    /** 4.4 的 Map 没有默认方法，用 super 调它的类会整个作废。 */
    @Test
    public void mapDefaultsAreReplacedEvenInSuperCalls() {
        BiPredicate<String, String> hierarchy = (name, parent) -> name.equals("lib/MyMap") && parent.equals("java/util/Map");
        String descriptor = "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;";
        for (int opcode : new int[] {Opcodes.INVOKESPECIAL, Opcodes.INVOKEVIRTUAL}) {
            assertTrue(call(opcode, "lib/MyMap", "getOrDefault", descriptor, hierarchy)
                .contains("static top/nekoh2o/player/kitkat/Kk.getOrDefault(Ljava/util/Map;Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;"));
        }
        assertTrue(call(Opcodes.INVOKEVIRTUAL, "lib/Other", "getOrDefault", descriptor, hierarchy).contains("lib/Other.getOrDefault" + descriptor));
    }

    @Test
    public void missingClassesAreReplacedEverywhere() {
        List<String> seen = rewrite("lib/Provider", "android/view/ViewOutlineProvider", "run", "()V", code -> code.visitMethodInsn(
            Opcodes.INVOKEVIRTUAL, "android/view/View", "setOutlineProvider", "(Landroid/view/ViewOutlineProvider;)V", false), SAME);
        assertEquals("extends top/nekoh2o/player/kitkat/ViewOutlineProvider", seen.get(0));
        assertTrue(seen.contains("static top/nekoh2o/player/kitkat/Kk.setOutlineProvider(Landroid/view/View;Ltop/nekoh2o/player/kitkat/ViewOutlineProvider;)V"));
    }

    @Test
    public void edgeEffectDropsTheSecondArgument() {
        List<String> seen = call(Opcodes.INVOKESPECIAL, "android/widget/EdgeEffect", "onPull", "(FF)V", SAME);
        assertEquals(List.of("extends java/lang/Object", "pop", "special android/widget/EdgeEffect.onPull(F)V"), seen);
    }

    @Test
    public void composeLayersClipBeforeDrawing() {
        for (String name : List.of("androidx/compose/ui/platform/ViewLayer", "androidx/compose/ui/graphics/layer/ViewLayer")) {
            assertEquals("static top/nekoh2o/player/kitkat/Kk.clipToOutline(Landroid/view/View;Landroid/graphics/Canvas;)V",
                rewrite(name, "android/view/View", "dispatchDraw", "(Landroid/graphics/Canvas;)V", code -> {}, SAME).get(1));
        }
    }

    /** 少了这两个转发，4.4 上所有文字都不显示。 */
    @Test
    public void composeTextCanvasForwardsTheOldTextRuns() {
        List<String> seen = rewrite("androidx/compose/ui/text/android/TextAndroidCanvas", "android/graphics/Canvas", "run", "()V", code -> {}, SAME);
        for (String descriptor : KitKatRewriter.OLD_TEXT_RUNS) assertTrue(seen.contains("android/graphics/Canvas.drawTextRun" + descriptor));
        assertEquals(List.of("extends android/graphics/Canvas"), rewrite("lib/Canvas", "android/graphics/Canvas", "run", "()V", code -> {}, SAME));
    }

    @Test
    public void rippleAndOkHttpVersionChecks() {
        assertTrue(rewrite("androidx/compose/material/ripple/Ripple_androidKt", "java/lang/Object", "run", "()V", code -> {
            code.visitFieldInsn(Opcodes.GETSTATIC, "android/os/Build", "DEVICE", "Ljava/lang/String;");
            code.visitInsn(Opcodes.POP);
        }, SAME).contains("ldc layoutlib"));
        Body version = code -> {
            code.visitFieldInsn(Opcodes.GETSTATIC, "android/os/Build$VERSION", "SDK_INT", "I");
            code.visitInsn(Opcodes.POP);
        };
        assertTrue(rewrite("okhttp3/internal/platform/AndroidPlatform$Companion", "java/lang/Object", "run", "()V", version, SAME).contains("static java/lang/Math.max(II)I"));
        assertEquals(List.of("extends java/lang/Object", "pop"), rewrite("lib/Other", "java/lang/Object", "run", "()V", version, SAME));
    }

    /** 改写后的调用在 Kk.java 里必须都有，签名一字不差，不然到手机上才会崩。 */
    @Test
    public void everyRedirectHasAnImplementation() throws Exception {
        String source = Files.readString(COMPAT.resolve("Kk.java")).replaceAll("\\s+", " ");
        Set<String> written = new TreeSet<>();
        Matcher matcher = Pattern.compile("public static ([\\w.\\[\\]]+) (\\w+)\\(([^)]*)\\)").matcher(source);
        while (matcher.find()) {
            List<String> types = new ArrayList<>();
            for (String parameter : matcher.group(3).split(",")) {
                if (!parameter.isBlank()) types.add(parameter.trim().split(" ")[0]);
            }
            written.add(matcher.group(1) + " " + matcher.group(2) + types);
        }
        Set<String> missing = new TreeSet<>();
        for (String method : KitKatRewriter.redirects()) {
            int bracket = method.indexOf('(');
            List<String> types = new ArrayList<>();
            for (Type type : Type.getArgumentTypes(method.substring(bracket))) types.add(simple(type));
            String expected = simple(Type.getReturnType(method.substring(bracket))) + " " + method.substring(0, bracket) + types;
            if (!written.contains(expected)) missing.add(expected);
        }
        assertEquals(Set.of(), missing);
    }

    private static String simple(Type type) {
        String name = type.getClassName();
        String shorter = name.substring(name.lastIndexOf('.') + 1).replace('$', '.');
        return shorter;
    }

    @Test
    public void everyReplacedClassExists() {
        for (String name : KitKatRewriter.replacedClasses()) {
            String outer = name.substring(name.lastIndexOf('/') + 1).split("\\$")[0];
            assertTrue(name, Files.isRegularFile(COMPAT.resolve(outer + ".java")));
        }
    }
}
