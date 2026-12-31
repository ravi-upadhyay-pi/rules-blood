load("//starlark:toolchain.bzl", "RUNNER_CAPS")
load("//rules:defs.bzl", "blood_lint", "blood_test")
load("//rules:toolchain.bzl", "blood_runner")

export_file(
    name = "runner.blood",
    src = "runner.blood",
    visibility = ["PUBLIC"],
)

blood_runner(
    name = "runner",
    visibility = ["PUBLIC"],
)

blood_test(
    name = "runner_unit_test",
    caps = RUNNER_CAPS,
    package_name = "blood_runner",
    srcs = [
        "runner.blood",
        "runner_tests.blood",
    ],
)

blood_lint(
    name = "runner_lint",
    caps = RUNNER_CAPS,
    dead = True,
    entries = ["blood_runner.main"],
    package_name = "blood_runner",
    srcs = ["runner.blood"],
)
