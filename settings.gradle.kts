pluginManagement {
    repositories {
        // Maven Central redirected the large Kotlin compiler artifact to a
        // GitHub release asset that returned 504 during CI. The mirror keeps
        // resolution off the GitHub CDN; the official repositories remain as
        // fallbacks.
        maven("https://repo.huaweicloud.com/repository/maven/")
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        maven("https://repo.huaweicloud.com/repository/maven/")
        google()
        mavenCentral()
    }
}
rootProject.name = "NekoPlayer"
// 只有编安卓 4.4 专用包（-Pkitkat）时才用得到
if (providers.gradleProperty("kitkat").isPresent) includeBuild("kitkat")
include(":app")
