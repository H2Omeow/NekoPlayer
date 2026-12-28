# 安卓 4.4 专用包

```
./gradlew assembleRelease -Pkitkat
```

产物还是 `app/build/outputs/apk/release/app-release.apk`，发布时改名为 `NekoPlayer-v版本号-android4.4.apk`。
不加 `-Pkitkat` 时，这个目录完全不参与构建，普通安装包和以前一样。

## 做法

Jetpack Compose、OkHttp 4、Coil 都要求 5.0 以上，但真正用到的 5.0 新接口不多。
编译时把应用和所有库的字节码过一遍（`KitKatRewriter`）：

- 4.4 没有的类（`Outline`、`ViewOutlineProvider`、`RippleDrawable` 等）换成 `app/src/kitkat` 里的同名类；
- 4.4 没有的方法（`Canvas.drawRoundRect` 的四坐标写法、`View.setElevation` 等）换成调用 `Kk.java` 里的替代。

库的源码一行不改，升级版本时一般不用动这里。

其余的差别：

| 项目 | 普通包 | 4.4 包 |
|---|---|---|
| 最低版本 | 5.0（API 21） | 4.4（API 19） |
| 处理器 | 32 位和 64 位 | 只有 32 位（4.4 没有 64 位系统） |
| 加密库 | 系统自带 | 带一份 Conscrypt，系统的默认只用 TLS 1.0 |
| NDK | 默认 | r25，之后的版本不支持 4.4 |

## 4.4 上没有的效果

- 阴影不显示；
- 文字的字间距和字体特性不生效；
- 动态歌词不可用，入口会隐藏（系统自带的浏览器内核太旧）。

## 4.4 的坑

这些在编译时看不出来，都是上模拟器才发现的：

- **`super.` 调用接口的默认方法**：4.4 的 `Map` 没有 `getOrDefault`，类里只要有一处 `super.getOrDefault`，整个类就会被系统拒绝（`VerifyError`），Compose 一启动就闪退。改写器把 `super` 调用也换成 `Kk.getOrDefault`。
- **主线程的 Java 栈只有 24 KB**：Compose 排版嵌套深，会 `StackOverflowError`。`MainStack.kt` 在应用初始化之后另开一个 256 KB 栈的线程，接管主线程的消息循环。它用反射改 `Looper` 的内部字段，只适用于 4.4。
- **文字不显示**：4.4 画带样式的文字时，调的是 `Canvas` 里隐藏的旧版 `drawTextRun`，Compose 的 `TextAndroidCanvas` 没有转发。改写器给它补上两个方法，`proguard-rules.pro` 里要保留。
- **滑到头闪退**：4.4 没有 `EdgeEffect.setColor`，换成 `Kk.setColor`，边缘光用系统的颜色。

## 改了库的版本以后

先跑 `cd kitkat && ../gradlew test`，再用检查工具看有没有新的缺口：

```
java -cp <插件和 asm 的 jar> top.nekoh2o.build.KitKatCheck <SDK>/platforms/android-19/android.jar <改写后的类目录或 jar>
```

它会列出所有引用了 4.4 没有的东西的类。库里自带版本判断的也会列出来，那些不用管；
没有判断的，在 `KitKatRewriter` 的表里加一行，再到 `Kk.java` 里加上同名同参数的方法。
测试会核对两边是否一致。

检查工具看不出系统会不会拒绝某个类，也不知道 R8 之后的样子，所以还要装到 API 19 模拟器上：启动、滑动列表、放歌、打开设置和视频页，
再看 `adb logcat` 里有没有 `VFY: unable to resolve`、`VerifyError`、`NoSuchMethodError`。只在有版本判断的地方出现的 `VFY` 可以不管。

## 发布时注意

2.0.0 及更早的版本检查更新时，会直接拿发布文件里的第一个 `.apk`，所以 4.4 的包不能放进普通 Release。
`publish.yml` 会把它单独放进名为 `android4.4-v版本号` 的预发布，4.4 上的程序也去那里取更新（`UpdateChecker.kt`）。
