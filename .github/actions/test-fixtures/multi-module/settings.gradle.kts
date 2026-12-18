// A library build in the layout of the framefork libraries, for the tests of the actions that sign, pack and check a staged Maven repository:
// ./gradlew -p .github/actions/test-fixtures/multi-module publish -Pversion=1.2.3
// Two modules publish through library-published, and one publishes a Gradle plugin with its marker by itself, as jooq-schema-snapshot does.
// All of them stage into the one build/staging-deploy of the root project.

pluginManagement {
    // The plugins of this repository, built from its sources.
    includeBuild("../../../..")
    repositories {
        gradlePluginPortal()
        mavenCentral()
    }
}

plugins {
    id("org.framefork.build")
}

framefork {
    jdkVersion = 25
}

rootProject.name = "acorn"
