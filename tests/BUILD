load("//rules:defs.bzl", "blood_binary", "blood_check_test", "blood_library", "blood_lint", "blood_lint_fix", "blood_test", "blood_wasm")
load(":lint_test_rules.bzl", "blood_lint_expect_fail")
load(":run_test.bzl", "run_test")
load(":shared_targets.bzl", "declare_shared_targets")
load(":starlark_core_test.bzl", "check_starlark_core")
load(":toolchain_test_rules.bzl", "same_artifact_test")

check_starlark_core()

declare_shared_targets(
    blood_binary = blood_binary,
    blood_check_test = blood_check_test,
    blood_library = blood_library,
    blood_lint = blood_lint,
    blood_lint_fix = blood_lint_fix,
    blood_test = blood_test,
    blood_wasm = blood_wasm,
)

# Materialize the runner binary with filename `runner` as expected by `runner_tests.blood`.
export_file(
    name = "runner",
    src = "//tools:runner",
    out = "runner",
)

blood_test(
    name = "runner_test",
    caps = ["Env", "Fs", "Process"],
    data = [":runner"],
    package_name = "runner_tests",
    srcs = ["runner_tests.blood"],
)

blood_lint(
    name = "runner_test_lint",
    caps = ["Env", "Fs", "Process"],
    dead = True,
    package_name = "runner_tests",
    srcs = ["runner_tests.blood"],
)

# Otherwise a project that builds Blood programs and also runs Blood build tools downloads the compiler twice.
same_artifact_test(
    name = "toolchain_is_shared_test",
    target = "//tools:runner",
)

run_test(
    name = "starlark_purity_test",
    command = [
        "$(location :starlark_purity)",
        "--core",
        "starlark",
        "--adapter",
        "rules",
    ],
    data = [
        "//starlark:rules",
        "//rules:rules",
    ],
    tools = [":starlark_purity"],
)

run_test(
    name = "binary_test",
    command = ["$(location :hello_bin)"],
    tools = [":hello_bin"],
)

run_test(
    name = "binary_release_test",
    command = ["$(location :hello_bin_release)"],
    tools = [":hello_bin_release"],
)

# Verify `blood_test` exposes `RunInfo` so targets can also be executed via `weld run`.
run_test(
    name = "runnable_test_check",
    exe = ":data_pkg_root_test",
)

blood_lint_expect_fail(
    name = "lint_dead_dirty_test",
    entries = ["lint_dead_dirty.entry"],
    expected_symbol = "unused_helper",
    package_name = "lint_dead_dirty",
    srcs = ["lint_dead_dirty.blood"],
)

export_file(
    name = "lint_fix_fixture",
    src = "lint_fix_fixture.blood",
    mode = "reference",
)

run_test(
    name = "lint_fix_test",
    command = [
        "$(location :lint_check)",
        "--fix",
        "$(location :lint_fix_fixture)",
        "$(location :lint_dirty_dep)",
    ],
    data = [
        ":lint_dirty_dep",
        ":lint_fix_fixture",
    ],
    exe = ":lint_dirty_fix",
    tools = [":lint_check"],
)

run_test(
    name = "wasm_simd_test",
    command = [
        "$(location :wasm_simd_check)",
        "$(location :media_wasm)",
        "$(location :media_wasm_no_simd)",
    ],
    data = [
        ":media_wasm",
        ":media_wasm_no_simd",
    ],
    tools = [":wasm_simd_check"],
)
