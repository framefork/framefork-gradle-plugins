// Publishes like modules/jooq-schema-snapshot-gradle-plugin of jooq-schema-snapshot: library-published cannot publish a Gradle plugin, so the module
// sets the POM of the pluginMaven publication and of the marker itself, and stages both into the repository of the root project.
plugins {
    id("org.framefork.build.library-internal")
    `java-gradle-plugin`
    `maven-publish`
}

project.description = "The Gradle plugin of the multi-module test fixture"

gradlePlugin {
    plugins {
        register("acorn") {
            id = "org.framefork.acorn"
            implementationClass = "org.framefork.acorn.gradle.AcornPlugin"
            displayName = "Acorn"
            description = project.description
        }
    }
}

java {
    withJavadocJar()
    withSourcesJar()
}

publishing {
    publications.withType<MavenPublication>().configureEach {
        pom {
            name = "${project.group}:${project.name}"
            description = project.description
            url = "https://github.com/framefork/acorn"
            inceptionYear = "2024"
            licenses {
                license {
                    name = "Apache-2.0"
                    url = "https://spdx.org/licenses/Apache-2.0.html"
                }
            }
            developers {
                developer {
                    id = "fprochazka"
                    name = "Filip Procházka"
                }
            }
            scm {
                connection = "scm:git:https://github.com/framefork/acorn.git"
                developerConnection = "scm:git:ssh://github.com/framefork/acorn.git"
                url = "https://github.com/framefork/acorn"
            }
        }
    }

    repositories {
        maven {
            name = "staging"
            url = uri(rootProject.layout.buildDirectory.dir("staging-deploy"))
        }
    }
}
