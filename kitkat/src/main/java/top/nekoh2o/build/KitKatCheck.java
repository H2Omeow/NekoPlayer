package top.nekoh2o.build;

import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Enumeration;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.TreeSet;
import java.util.regex.Pattern;
import java.util.stream.Stream;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassVisitor;
import org.objectweb.asm.FieldVisitor;
import org.objectweb.asm.Handle;
import org.objectweb.asm.Label;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.Type;

/**
 * 找出改写之后仍然引用了 4.4 没有的类、方法或字段的地方。
 *
 * <p>库里有版本判断保护的代码也会列出来：那些是正常的，看的是有没有没保护的。
 */
public final class KitKatCheck {
    private static final class Info {
        String parent;
        String[] interfaces;
        final Set<String> members = new HashSet<>();
    }

    private final Map<String, Info> platform;
    private final Map<String, Info> program = new HashMap<>();
    private final Map<String, byte[]> code = new TreeMap<>();

    KitKatCheck(Path androidJar, List<Path> inputs) throws IOException {
        platform = new HashMap<>();
        read(androidJar, (name, bytes) -> platform.put(name, info(bytes)));
        for (Path input : inputs) {
            read(input, (name, bytes) -> {
                program.put(name, info(bytes));
                code.put(name, bytes);
            });
        }
    }

    private interface Sink {
        void accept(String name, byte[] bytes);
    }

    private static void read(Path input, Sink sink) throws IOException {
        if (Files.isDirectory(input)) {
            List<Path> files;
            try (Stream<Path> walk = Files.walk(input)) {
                files = walk.filter(file -> file.toString().endsWith(".class")).toList();
            }
            for (Path file : files) {
                String name = input.relativize(file).toString().replace('\\', '/');
                sink.accept(name.substring(0, name.length() - 6), Files.readAllBytes(file));
            }
            return;
        }
        try (ZipFile zip = new ZipFile(input.toFile())) {
            for (Enumeration<? extends ZipEntry> entries = zip.entries(); entries.hasMoreElements(); ) {
                ZipEntry entry = entries.nextElement();
                String name = entry.getName();
                if (!name.endsWith(".class") || name.startsWith("META-INF/") || name.endsWith("module-info.class")) continue;
                try (InputStream stream = zip.getInputStream(entry)) {
                    sink.accept(name.substring(0, name.length() - 6), stream.readAllBytes());
                }
            }
        }
    }

    private static Info info(byte[] bytes) {
        Info info = new Info();
        new ClassReader(bytes).accept(new ClassVisitor(Opcodes.ASM9) {
            @Override
            public void visit(int version, int access, String name, String signature, String parent, String[] interfaces) {
                info.parent = parent;
                info.interfaces = interfaces == null ? new String[0] : interfaces;
            }

            @Override
            public MethodVisitor visitMethod(int access, String name, String descriptor, String signature, String[] exceptions) {
                info.members.add(name + descriptor);
                return null;
            }

            @Override
            public FieldVisitor visitField(int access, String name, String descriptor, String signature, Object value) {
                info.members.add(name + ":" + descriptor);
                return null;
            }
        }, ClassReader.SKIP_CODE | ClassReader.SKIP_DEBUG);
        return info;
    }

    private Info find(String name) {
        Info info = program.get(name);
        return info != null ? info : platform.get(name);
    }

    /** D8 编译时会自动补上的 Java 8 静态小方法，不算缺。 */
    private static final Pattern BACKPORTED = Pattern.compile(
        "java/lang/(Boolean|Byte|Character|Double|Float|Integer|Long|Math|Short|StrictMath|CharSequence|String)\\..*"
            + "|java/util/(Collections|Comparator|List|Map|Objects|Optional\\w*|Set)\\..*");

    /** 只管 Android 和 Java 自带的类；别的库缺了什么由 R8 去报。 */
    private static boolean isPlatform(String name) {
        return name.startsWith("android/") || name.startsWith("java/") || name.startsWith("javax/") || name.startsWith("dalvik/");
    }

    /** null 表示中途遇到了不认识的类，说不准。 */
    private Boolean has(String owner, String member) {
        if (owner == null) return false;
        Info info = find(owner);
        if (info == null) return isPlatform(owner) ? Boolean.FALSE : null;
        if (info.members.contains(member)) return true;
        Boolean result = has(info.parent, member);
        if (Boolean.TRUE.equals(result)) return true;
        for (String each : info.interfaces) {
            Boolean inherited = has(each, member);
            if (Boolean.TRUE.equals(inherited)) return true;
            if (inherited == null) result = null;
        }
        return result;
    }

    Map<String, Set<String>> run() {
        Map<String, Set<String>> problems = new TreeMap<>();
        code.forEach((name, bytes) -> {
            Set<String> found = new TreeSet<>();
            new ClassReader(bytes).accept(new References(found), ClassReader.SKIP_DEBUG | ClassReader.SKIP_FRAMES);
            if (!found.isEmpty()) problems.put(name, found);
        });
        return problems;
    }

    private final class References extends ClassVisitor {
        private final Set<String> found;

        References(Set<String> found) {
            super(Opcodes.ASM9);
            this.found = found;
        }

        private void type(String name, String use) {
            if (name == null) return;
            if (name.startsWith("[")) {
                Type element = Type.getType(name).getElementType();
                if (element.getSort() == Type.OBJECT) type(element.getInternalName(), use);
                return;
            }
            if (isPlatform(name) && find(name) == null) found.add(use + " " + name);
        }

        private void member(String owner, String member, boolean isStatic) {
            if (owner.startsWith("[")) return;
            if (find(owner) == null) {
                type(owner, "类");
            } else if (!(isStatic && BACKPORTED.matcher(owner + "." + member).matches()) && Boolean.FALSE.equals(has(owner, member))) {
                found.add("成员 " + owner + "." + member);
            }
        }

        @Override
        public void visit(int version, int access, String name, String signature, String parent, String[] interfaces) {
            type(parent, "父类");
            if (interfaces != null) for (String each : interfaces) type(each, "接口");
        }

        @Override
        public MethodVisitor visitMethod(int access, String name, String descriptor, String signature, String[] exceptions) {
            return new MethodVisitor(Opcodes.ASM9) {
                @Override
                public void visitMethodInsn(int opcode, String owner, String method, String desc, boolean isInterface) {
                    member(owner, method + desc, opcode == Opcodes.INVOKESTATIC);
                }

                @Override
                public void visitFieldInsn(int opcode, String owner, String field, String desc) {
                    member(owner, field + ":" + desc, false);
                }

                @Override
                public void visitTypeInsn(int opcode, String type) {
                    type(type, "类");
                }

                @Override
                public void visitTryCatchBlock(Label start, Label end, Label handler, String type) {
                    type(type, "捕获");
                }

                @Override
                public void visitLdcInsn(Object value) {
                    if (value instanceof Type && ((Type) value).getSort() == Type.OBJECT) type(((Type) value).getInternalName(), "类");
                }

                @Override
                public void visitInvokeDynamicInsn(String method, String desc, Handle bootstrap, Object... arguments) {
                    for (Object each : arguments) {
                        if (each instanceof Handle handle && handle.getTag() >= Opcodes.H_INVOKEVIRTUAL) member(handle.getOwner(), handle.getName() + handle.getDesc(), handle.getTag() == Opcodes.H_INVOKESTATIC);
                    }
                }
            };
        }
    }

    /** 用法：KitKatCheck android-19/android.jar 类目录或jar… */
    public static void main(String[] arguments) throws IOException {
        List<Path> inputs = new ArrayList<>();
        for (int i = 1; i < arguments.length; i++) inputs.add(Path.of(arguments[i]));
        Map<String, Set<String>> problems = new KitKatCheck(Path.of(arguments[0]), inputs).run();
        problems.forEach((name, found) -> {
            System.out.println(name);
            found.forEach(each -> System.out.println("    " + each));
        });
        System.out.println("共 " + problems.size() + " 个类引用了 4.4 没有的东西");
    }
}
