"""Shared Blood target fixture evaluated by `tests/BUILD`."""

load("//starlark:pkgs.bzl", "FIRST_PARTY_PACKAGES")

MEDIA_DEPS = [
    "//pkgs:audio",
    "//pkgs:audio_sfx",
    "//pkgs:image",
    "//pkgs:shader",
    "//pkgs:svg",
]

def declare_shared_targets(
        blood_library,
        blood_binary,
        blood_wasm,
        blood_test,
        blood_lint,
        blood_lint_fix,
        blood_check_test):
    """Declares Blood test targets and per-package checks."""
    blood_binary(
        name = "starlark_purity",
        caps = ["Env", "Fs", "Stdio"],
        srcs = ["starlark_purity.blood"],
    )
    blood_test(
        name = "starlark_purity_unit_test",
        caps = ["Env", "Fs", "Stdio"],
        package_name = "starlark_purity",
        srcs = [
            "starlark_purity.blood",
            "starlark_purity_tests.blood",
        ],
    )
    blood_lint(
        name = "starlark_purity_lint",
        caps = ["Env", "Fs", "Stdio"],
        dead = True,
        entries = ["starlark_purity.main"],
        package_name = "starlark_purity",
        srcs = [
            "starlark_purity.blood",
            "starlark_purity_tests.blood",
        ],
    )
    blood_library(
        name = "smoke",
        srcs = ["smoke.blood"],
    )
    blood_binary(
        name = "hello_bin",
        srcs = ["hello_bin.blood"],
        deps = [":smoke"],
    )
    blood_binary(
        name = "hello_bin_release",
        package_name = "hello_bin",
        release = True,
        srcs = ["hello_bin.blood"],
        deps = [":smoke"],
    )
    blood_binary(
        name = "hello_ir",
        emit = "ir",
        package_name = "hello_bin",
        release = True,
        srcs = ["hello_bin.blood"],
        deps = [":smoke"],
    )
    blood_test(
        name = "smoke_test",
        srcs = ["smoke.blood"],
    )
    blood_test(
        name = "data_pkg_root_test",
        caps = ["Env", "Fs"],
        data = ["data/fixture.txt"],
        package_name = "data_pkg_root_tests",
        srcs = ["data_and_pkg_root_tests.blood"],
    )
    blood_lint(
        name = "smoke_lint",
        srcs = ["smoke.blood"],
    )
    blood_library(
        name = "lint_dirty_dep",
        srcs = ["lint_dirty_dep.blood"],
    )
    blood_lint(
        name = "lint_scoped_clean",
        srcs = ["lint_scoped_clean.blood"],
        deps = [":lint_dirty_dep"],
    )
    blood_binary(
        name = "lint_check",
        caps = ["Env", "Fs", "Process", "Stdio"],
        srcs = ["lint_check.blood"],
    )
    blood_lint(
        name = "lint_check_lint",
        caps = ["Env", "Fs", "Process", "Stdio"],
        dead = True,
        entries = ["lint_check.main"],
        package_name = "lint_check",
        srcs = ["lint_check.blood"],
    )
    blood_lint(
        name = "lint_dead_clean",
        dead = True,
        entries = ["lint_dead_clean.entry"],
        srcs = ["lint_dead_clean.blood"],
    )
    blood_lint_fix(
        name = "lint_dirty_fix",
        package_name = "lint_fix_fixture",
        srcs = ["lint_fix_fixture.blood"],
        deps = [":lint_dirty_dep"],
    )
    blood_wasm(
        name = "hello_wasm",
        srcs = ["hello_wasm.blood"],
        ffi_symbols = ["hello_answer"],
        deps = [":smoke"],
    )
    blood_wasm(
        name = "counter_ui",
        srcs = ["counter_ui.blood"],
        ffi_symbols = ["counter_quads"],
        deps = [
            "//pkgs:ui",
            "//pkgs:ui_web",
        ],
    )
    blood_test(
        name = "graphics_test",
        srcs = ["graphics_tests.blood"],
        deps = [
            "//pkgs:color",
            "//pkgs:materials",
            "//pkgs:math",
            "//pkgs:motion",
            "//pkgs:noise",
            "//pkgs:timeline",
        ],
    )
    blood_wasm(
        name = "media_wasm",
        caps = ["Fs"],
        srcs = ["media_wasm.blood"],
        ffi_symbols = ["media_probe"],
        deps = MEDIA_DEPS,
    )
    blood_wasm(
        name = "media_wasm_no_simd",
        caps = ["Fs"],
        cpu = "-mno-simd128",
        package_name = "media_wasm",
        srcs = ["media_wasm.blood"],
        ffi_symbols = ["media_probe"],
        deps = MEDIA_DEPS,
    )
    blood_binary(
        name = "wasm_simd_check",
        caps = ["Env", "Fs", "Stdio"],
        srcs = ["wasm_simd_check.blood"],
    )
    blood_test(
        name = "wasm_simd_unit_test",
        caps = ["Env", "Fs", "Stdio"],
        package_name = "wasm_simd_check",
        srcs = [
            "wasm_simd_check.blood",
            "wasm_simd_check_tests.blood",
        ],
    )
    blood_lint(
        name = "wasm_simd_lint",
        caps = ["Env", "Fs", "Stdio"],
        dead = True,
        entries = ["wasm_simd_check.main"],
        package_name = "wasm_simd_check",
        srcs = [
            "wasm_simd_check.blood",
            "wasm_simd_check_tests.blood",
        ],
    )
    for name in FIRST_PARTY_PACKAGES:
        blood_check_test(
            name = name + "_pkg_check",
            pkg = "//pkgs:" + name,
        )
