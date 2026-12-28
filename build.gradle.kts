buildscript {
    // 改写字节码的插件，只有编安卓 4.4 专用包（-Pkitkat）时才加载
    if (providers.gradleProperty("kitkat").isPresent) {
        repositories {
            google()
            mavenCentral()
        }
        dependencies {
            classpath("top.nekoh2o.build:kitkat:1")
        }
    }
}

plugins {
    alias(libs.plugins.android.application) apply false
    alias(libs.plugins.kotlin.android) apply false
    alias(libs.plugins.kotlin.serialization) apply false
    alias(libs.plugins.compose.compiler) apply false
}
