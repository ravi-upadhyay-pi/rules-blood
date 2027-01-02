load("//rules:defs.weld", blood)
load(":core_test.weld", core_test)
load(":helpers.weld", helpers)
load(":shared_targets.weld", shared)

core_test.check_core()

shared.declare_shared_targets()

// Materialize the runner binary with filename `runner` as expected by `runner_tests.blood`.
helpers.copy_executable(
    name: "runner",
    src: "//tools:runner",
    out: "runner",
)

blood.blood_test(
    name: "runner_test",
    caps: ["Env", "Fs", "Process"],
    data: [":runner"],
    package_name: "runner_tests",
    srcs: ["runner_tests.blood"],
)

blood.blood_lint(
    name: "runner_test_lint",
    caps: ["Env", "Fs", "Process"],
    dead: true,
    package_name: "runner_tests",
    srcs: ["runner_tests.blood"],
)

// Otherwise a project that builds Blood programs and also runs Blood build tools downloads the compiler twice.
helpers.same_artifact_test(
    name: "toolchain_is_shared_test",
    exec_target: "//tools:runner",
    target: "//tools:runner",
)

helpers.run_tool_test(
    name: "binary_test",
    tool: ":hello_bin",
)

helpers.run_tool_test(
    name: "binary_release_test",
    tool: ":hello_bin_release",
)

// Verify `blood_test` exposes `RunInfo` so targets can also be executed via `weld run`.
helpers.run_test(
    name: "runnable_test_check",
    exe: ":data_pkg_root_test",
)

helpers.blood_lint_expect_fail(
    name: "lint_dead_dirty_test",
    entries: ["lint_dead_dirty.entry"],
    expected_symbol: "unused_helper",
    package_name: "lint_dead_dirty",
    srcs: ["lint_dead_dirty.blood"],
)

export_file(
    name: "lint_fix_fixture",
    src: "lint_fix_fixture.blood",
)

helpers.run_lint_fix_test(
    name: "lint_fix_test",
    dirty_dep: ":lint_dirty_dep",
    dirty_fix: ":lint_dirty_fix",
    fixture: ":lint_fix_fixture",
    lint_check: ":lint_check",
)

helpers.run_wasm_simd_test(
    name: "wasm_simd_test",
    checker: ":wasm_simd_check",
    wasm: ":media_wasm",
    wasm_no_simd: ":media_wasm_no_simd",
)
