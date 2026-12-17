package org.framefork.build

import org.gradle.testkit.runner.TaskOutcome
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.io.File

/**
 * The real marker-resolution proof: unlike every other functional test here, this one deliberately does NOT use
 * `withPluginClasspath()`.
 *
 * It resolves the `org.framefork.build` settings plugin from a Maven repo the build freshly published under `build/`
 * (never `~/.m2`, so the test is hermetic) — exactly as a consumer would, via
 * `plugins { id("org.framefork.build") version "…" }` inside `pluginManagement` — and then applies
 * `org.framefork.build.library-published` in a submodule **without a version**. That version-less application can only
 * resolve if the settings plugin's jar (pulled in from its published marker) is on the settings buildscript classpath,
 * so a green build here exercises the published-artifact path end to end: marker POM resolution plus the classpath
 * injection that makes the sub-plugins applyable version-less.
 *
 * The repositories come from the README, so its filter is tested too: consumers could not resolve an id that it leaves out.
 */
class PluginResolutionFunctionalTest {

    @field:TempDir
    lateinit var consumerDir: File

    private val pluginRepo: String = requireNotNull(System.getProperty("framefork.localPluginRepo")) {
        "framefork.localPluginRepo system property must be set by the functionalTest task"
    }

    private val pluginVersion: String = requireNotNull(System.getProperty("framefork.pluginVersion")) {
        "framefork.pluginVersion system property must be set by the functionalTest task"
    }

    @Test
    fun `resolves the published settings plugin from a temp repo and applies a version-less sub-plugin`() {
        write(
            "settings.gradle.kts",
            pluginManagementFromReadme() +
                """
                plugins {
                    id("org.framefork.build") version "$pluginVersion"
                }

                rootProject.name = "consumer"
                """.trimIndent(),
        )
        write("build.gradle.kts", "")

        // No version on the sub-plugin: it resolves only because the settings plugin (resolved from its published marker)
        // put the suite jar on the settings buildscript classpath. The probe asserts the plugin genuinely applied, rather
        // than only that its marker POM resolved.
        write(
            "modules/foo/build.gradle.kts",
            """
            plugins {
                id("org.framefork.build.library-published")
            }

            val applied = plugins.hasPlugin("org.framefork.build.library-published")
            tasks.register("frameforkApplied") {
                doLast {
                    println("FRAMEFORK library-published applied=" + applied)
                }
            }
            """.trimIndent(),
        )

        val result = frameforkRunner()
            .withProjectDir(consumerDir)
            // No --refresh-dependencies: Gradle does not cache the metadata it reads from a local file repository, so every run sees the just-published SNAPSHOT.
            .withArguments(":foo:frameforkApplied", "--stacktrace")
            .build()

        assertEquals(TaskOutcome.SUCCESS, result.task(":foo:frameforkApplied")?.outcome, result.output)
        assertTrue(result.output.contains("FRAMEFORK library-published applied=true"), result.output)
    }

    @Test
    fun `the auto-service feature plugin also resolves version-less from the published markers`() {
        write(
            "settings.gradle.kts",
            pluginManagementFromReadme() +
                """
                plugins {
                    id("org.framefork.build") version "$pluginVersion"
                }

                rootProject.name = "consumer"
                """.trimIndent(),
        )
        write("build.gradle.kts", "")

        // Both the library plugin and the feature plugin are applied without a version; the feature plugin can only
        // resolve because the settings plugin (from its published marker) put the whole suite jar on the settings
        // buildscript classpath — the same classpath-injection mechanism, exercised for the new marker artifact.
        write(
            "modules/foo/build.gradle.kts",
            """
            plugins {
                id("org.framefork.build.library-published")
                id("org.framefork.build.auto-service")
            }

            val applied = plugins.hasPlugin("org.framefork.build.auto-service")
            tasks.register("frameforkAutoServiceApplied") {
                doLast {
                    println("FRAMEFORK auto-service applied=" + applied)
                }
            }
            """.trimIndent(),
        )

        val result = frameforkRunner()
            .withProjectDir(consumerDir)
            .withArguments(":foo:frameforkAutoServiceApplied", "--stacktrace")
            .build()

        assertEquals(TaskOutcome.SUCCESS, result.task(":foo:frameforkAutoServiceApplied")?.outcome, result.output)
        assertTrue(result.output.contains("FRAMEFORK auto-service applied=true"), result.output)
    }

    // The other tests resolve only the marker of the settings plugin. This one resolves the marker of every id, so an id that the filter leaves out fails here.
    @Test
    fun `every published plugin id resolves through the repository filter of the README`() {
        val pluginIds = File(pluginRepo).walk()
            .filter { it.name == pluginVersion && it.parentFile.name.endsWith(".gradle.plugin") }
            .map { it.parentFile.name.removeSuffix(".gradle.plugin") }
            .sorted()
            .toList()
        assertTrue("org.framefork.build" in pluginIds, "no marker of org.framefork.build in $pluginRepo, found $pluginIds")

        write("settings.gradle.kts", pluginManagementFromReadme())
        write("build.gradle.kts", pluginIds.joinToString("\n", "plugins {\n", "\n}\n") { """id("$it") version "$pluginVersion" apply false""" })

        val result = frameforkRunner()
            .withProjectDir(consumerDir)
            .withArguments("help", "--stacktrace")
            .build()

        assertEquals(TaskOutcome.SUCCESS, result.task(":help")?.outcome, result.output)
    }

    /** The `pluginManagement` block that the README tells consumers to copy, with the local repository in place of the public address. */
    private fun pluginManagementFromReadme(): String {
        val start = "pluginManagement {\n"
        val end = "\n}\n"
        val publicAddress = "https://maven.framefork.org"
        val block = start + File("README.md").readText().substringAfter(start, "").substringBefore(end) + end
        require(publicAddress in block) { "README.md has no pluginManagement block with $publicAddress" }
        return block.replace(publicAddress, File(pluginRepo).toURI().toString())
    }

    private fun write(relativePath: String, content: String) {
        val file = consumerDir.resolve(relativePath)
        file.parentFile.mkdirs()
        file.writeText(content)
    }
}
