load("//rules:defs.weld", blood)
load("//rules:toolchain.weld", tc)

export_file(
    name: "runner.blood",
    src: "runner.blood",
    visibility: ["PUBLIC"],
)

tc.blood_runner(
    name: "runner",
    visibility: ["PUBLIC"],
)

blood.blood_test(
    name: "runner_unit_test",
    caps: tc.RUNNER_CAPS,
    package_name: "blood_runner",
    srcs: [
        "runner.blood",
        "runner_tests.blood",
    ],
)

blood.blood_lint(
    name: "runner_lint",
    caps: tc.RUNNER_CAPS,
    dead: true,
    entries: ["blood_runner.main"],
    package_name: "blood_runner",
    srcs: ["runner.blood"],
)
