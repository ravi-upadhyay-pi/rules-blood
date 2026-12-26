# Copyright 2026 The rules-blood Authors
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

"""Unit tests for the build-system-agnostic pure-Starlark core (`//starlark`)."""

load(
    "//starlark:dev_server.bzl",
    "DEFAULT_DEV_HOST",
    "DEFAULT_DEV_PORT",
    "DEFAULT_LIVE_RELOAD_PATH",
    "make_dev_server_config",
    "parent_dir",
)
load(
    "//starlark:package.bzl",
    "dedupe_packages",
    "relative_path",
    "render_package_blood",
    "render_stage_spec",
    "render_workspace_blood",
)
load(
    "//starlark:pkgs.bzl",
    "FIRST_PARTY_PACKAGES",
    "package_exclude_globs",
    "pkgs_download_url",
    "pkgs_strip_prefix",
    "resolve_pkgs_sha256",
)
load(
    "//starlark:targets.bzl",
    "TARGET_WASM32",
    "build_compiler_args",
    "build_entry",
    "default_output_name",
    "effective_allow_ffi",
    "is_library_emit",
    "is_native_executable",
    "is_wasm_target",
    "manifest_entry",
    "runner_args",
    "validate_emit",
    "wasm_ld_flags",
)
load(
    "//starlark:toolchain.bzl",
    "BLOOD_PLATFORMS",
    "DEFAULT_BLOOD_VERSION",
    "resolve_toolchain_checksums",
    "toolchain_archive_name",
    "toolchain_download_url",
    "toolchain_repo_name",
    "toolchain_target_name",
)

def _assert_eq(actual, expected, label):
    if actual != expected:
        fail("{}: expected {!r}, got {!r}".format(label, expected, actual))

def _test_toolchain():
    checksums = resolve_toolchain_checksums(DEFAULT_BLOOD_VERSION)
    for platform in BLOOD_PLATFORMS:
        if platform not in checksums:
            fail("Missing checksum for platform {}".format(platform))
    _assert_eq(
        toolchain_archive_name("0.0.22", "linux-x86_64"),
        "blood-0.0.22-linux-x86_64.tar.gz",
        "toolchain_archive_name",
    )
    _assert_eq(
        toolchain_download_url("0.0.22", "macos-arm64"),
        "https://github.com/anomalyco/blood/releases/download/v0.0.22/blood-0.0.22-macos-arm64.tar.gz",
        "toolchain_download_url",
    )
    _assert_eq(toolchain_repo_name("0.0.22", "linux-x86_64"), "blood_0_0_22_linux_x86_64", "toolchain_repo_name")
    _assert_eq(toolchain_target_name("linux-arm64"), "blood_linux_arm64_toolchain", "toolchain_target_name")

def _test_targets():
    _assert_eq(is_wasm_target(TARGET_WASM32), True, "is_wasm_target_true")
    _assert_eq(is_wasm_target("x86_64-unknown-linux-gnu"), False, "is_wasm_target_false")
    _assert_eq(is_library_emit("cdylib"), True, "is_library_emit_cdylib")
    _assert_eq(is_library_emit("exe"), False, "is_library_emit_exe")
    _assert_eq(validate_emit(""), "", "validate_emit_empty")
    _assert_eq(validate_emit("cdylib"), "cdylib", "validate_emit_cdylib")
    _assert_eq(is_native_executable("", ""), True, "is_native_executable_default")
    _assert_eq(is_native_executable(TARGET_WASM32, "cdylib"), False, "is_native_executable_wasm")
    _assert_eq(default_output_name("app", target = TARGET_WASM32), "app.wasm", "default_output_name_wasm")
    _assert_eq(default_output_name("app", target = TARGET_WASM32, out = "custom.wasm"), "custom.wasm", "default_output_name_override")
    _assert_eq(manifest_entry("app"), "app.main", "manifest_entry_exe")
    _assert_eq(manifest_entry("app", emit = "cdylib"), "", "manifest_entry_cdylib")
    _assert_eq(build_entry("app", emit = "cdylib"), "app", "build_entry_cdylib")
    _assert_eq(wasm_ld_flags(["--initial-memory=65536"]), ["--initial-memory=65536", "--export-memory"], "wasm_ld_flags_adds_export")
    _assert_eq(wasm_ld_flags(["--export-memory"]), ["--export-memory"], "wasm_ld_flags_no_dup")
    _assert_eq(effective_allow_ffi(False, ["sym"], []), True, "effective_allow_ffi_symbols")
    _assert_eq(effective_allow_ffi(False, [], []), False, "effective_allow_ffi_false")
    _assert_eq(
        build_compiler_args("app", target = TARGET_WASM32, emit = "cdylib", release = True),
        ["app", "--target", "wasm32-unknown-unknown", "--emit", "cdylib", "--release"],
        "build_compiler_args_wasm_release",
    )
    _assert_eq(
        runner_args("blood", "sysroot.k2", "stage.tsv", "build", "app.wasm", extra_args = ["app"]),
        ["blood", "sysroot.k2", "stage.tsv", "build", "app.wasm", "--", "app"],
        "runner_args_with_extra",
    )

def _test_package():
    manifest = render_package_blood(
        pkg_name = "app",
        entry = "app.main",
        dep_specs = [{"pkg_name": "greeter", "caps": ["Stdio"], "allow_ffi": True}],
        caps = [".Fs"],
        allow_ffi = True,
        ffi_symbols = ["hello_answer"],
        ld_flags = ["--export-memory"],
    )
    expected_manifest = """\
Package {
    name: "app"
    entry: "app.main"
    caps: [.Fs]
    deps: [
        Dep { name: "greeter", source: .Path { path: "../greeter" }, caps: [.Stdio], allow_ffi: true }
    ]
    ffi: Ffi {
        symbols: ["hello_answer"]
        common: Link { ld_flags: ["--export-memory"] }
    }
}
"""
    _assert_eq(manifest, expected_manifest, "render_package_blood")

    ws = render_workspace_blood(["app", "greeter"], grants = ['Grant { to: "app", cap: .Fs }'])
    expected_ws = """\
Workspace {
    members: ["app", "greeter"]
    grants: [
        Grant { to: "app", cap: .Fs }
    ]
}
"""
    _assert_eq(ws, expected_ws, "render_workspace_blood")

    deduped = dedupe_packages([
        {"label": "//a:one", "pkg_name": "one"},
        {"label": "//a:two", "pkg_name": "two"},
        {"label": "//a:one", "pkg_name": "one"},
    ])
    _assert_eq([p["pkg_name"] for p in deduped], ["one", "two"], "dedupe_packages")
    _assert_eq(relative_path("tests/sub/a.blood", "tests"), "sub/a.blood", "relative_path_inside")
    _assert_eq(relative_path("other/a.blood", "tests"), None, "relative_path_outside")
    _assert_eq(relative_path("../ext/a.blood", ""), None, "relative_path_external_root")

    spec = render_stage_spec("ws.blood", [
        {"pkg_name": "app", "manifest_path": "app.pkg", "srcs": [("src/main.blood", "main.blood")]},
    ])
    _assert_eq(
        spec,
        "ws.blood\tworkspace.blood\napp.pkg\tapp/package.blood\nsrc/main.blood\tapp/main.blood\n",
        "render_stage_spec",
    )

def _test_pkgs():
    _assert_eq(bool(resolve_pkgs_sha256(DEFAULT_BLOOD_VERSION)), True, "resolve_pkgs_sha256")
    _assert_eq(
        pkgs_download_url("0.0.22"),
        "https://github.com/anomalyco/blood/archive/refs/tags/v0.0.22.tar.gz",
        "pkgs_download_url",
    )
    _assert_eq(pkgs_strip_prefix("0.0.22"), "blood-0.0.22/pkg", "pkgs_strip_prefix")
    _assert_eq(
        package_exclude_globs(FIRST_PARTY_PACKAGES["math"]),
        ["math/**/package.blood", "math/**/*_tests.blood", "math/tex/**"],
        "package_exclude_globs",
    )

def _test_dev_server():
    _assert_eq(parent_dir("tests/hello.blood"), "tests", "parent_dir_nested")
    _assert_eq(parent_dir("hello.blood"), ".", "parent_dir_root")
    cfg = make_dev_server_config(
        wasm_target = "//tests:hello_wasm",
        wasm_bin_relpath = "tests/hello_wasm.wasm",
        wasm_served_path = "/hello.wasm",
        wasm_runfile_path = "tests/hello_wasm.wasm",
        static_files = {},
        watch_files = ["b.blood", "a.blood"],
        watch_dirs = ["tests", "app"],
    )
    _assert_eq(cfg["wasm_served_path"], "hello.wasm", "dev_server_strips_leading_slash")
    _assert_eq(cfg["watch_files"], ["a.blood", "b.blood"], "dev_server_sorts_watch_files")
    _assert_eq(cfg["watch_dirs"], ["app", "tests"], "dev_server_sorts_watch_dirs")
    _assert_eq(cfg["default_host"], DEFAULT_DEV_HOST, "dev_server_default_host")
    _assert_eq(cfg["default_port"], DEFAULT_DEV_PORT, "dev_server_default_port")
    _assert_eq(cfg["live_reload_path"], DEFAULT_LIVE_RELOAD_PATH, "dev_server_default_live_reload_path")

def _starlark_core_test_impl(ctx):
    _test_toolchain()
    _test_targets()
    _test_package()
    _test_pkgs()
    _test_dev_server()

    out = ctx.actions.declare_file(ctx.label.name + ".sh")
    ctx.actions.write(
        output = out,
        is_executable = True,
        content = "#!/bin/sh\necho 'All starlark core assertions passed.'\n",
    )
    return [DefaultInfo(executable = out)]

starlark_core_test = rule(
    implementation = _starlark_core_test_impl,
    test = True,
)
