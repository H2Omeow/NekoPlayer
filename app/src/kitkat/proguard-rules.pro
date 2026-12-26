# OkHttp 靠类名判断有没有 Conscrypt，Conscrypt 的原生代码也按名字回调 Java
-keep class org.conscrypt.** { *; }
-dontwarn org.conscrypt.**
