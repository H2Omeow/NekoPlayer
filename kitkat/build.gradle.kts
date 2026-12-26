plugins {
    `java-gradle-plugin`
}

group = "top.nekoh2o.build"
version = "1"

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

tasks.withType<JavaCompile>().configureEach {
    options.encoding = "UTF-8"
}

dependencies {
    // 运行时用主工程自己的 Android 插件，版本跟着 libs.versions.toml 走
    compileOnly("com.android.tools.build:gradle-api:${libs.versions.agp.get()}")
    compileOnly("org.jetbrains.kotlin:kotlin-stdlib:${libs.versions.kotlin.get()}")
    implementation("org.ow2.asm:asm-commons:9.7")
    testImplementation("junit:junit:4.13.2")
}

gradlePlugin {
    plugins {
        create("kitkat") {
            id = "top.nekoh2o.kitkat"
            implementationClass = "top.nekoh2o.build.KitKatPlugin"
        }
    }
}
