plugins {
    id("org.framefork.build.library-published")
}

project.description = "A module of the multi-module test fixture that depends on another"

dependencies {
    api(project(":acorn-core"))
}
