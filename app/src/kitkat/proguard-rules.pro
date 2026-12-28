# 只给 4.4 用，新系统的分支全部删掉。留着不只是占地方：4.4 遇到「新系统用甲类、老系统用乙类」的代码，
# 因为不认识甲类，会判定整个类不合法，一启动就闪退。
-assumevalues class android.os.Build$VERSION {
    public static int SDK_INT return 19..20;
}

# OkHttp 靠类名判断有没有 Conscrypt，Conscrypt 的原生代码也按名字回调 Java
-keep class org.conscrypt.** { *; }
-dontwarn org.conscrypt.**

# KitKatRewriter 给 Compose 的文字画布补的方法，由 4.4 的系统按名字调用
-keepclassmembers class androidx.compose.ui.text.android.TextAndroidCanvas {
    void drawTextRun(char[], int, int, int, int, float, float, int, android.graphics.Paint);
    void drawTextRun(java.lang.CharSequence, int, int, int, int, float, float, int, android.graphics.Paint);
}
