"""Unit tests for the build-system-agnostic pure-Starlark core (`//starlark`)."""

load(
    "//starlark:package.bzl",
    "VALID_CAPS",
    "dedupe_packages",
    "relative_path",
    "render_package_blood",
    "render_workspace_blood",
    "stage_files",
)
load(
    "//starlark:pkgs.bzl",
    "FIRST_PARTY_PACKAGES",
    "bproto_strip_prefix",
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
    "lint_args",
    "manifest_entry",
    "runner_args",
    "wasm_ld_flags",
)
load(
    "//starlark:toolchain.bzl",
    "BLOOD_PLATFORMS",
    "DEFAULT_BLOOD_VERSION",
    "RUNNER_CAPS",
    "RUNNER_ENTRY",
    "RUNNER_PACKAGE_NAME",
    "resolve_toolchain_checksums",
    "runner_bootstrap_args",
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
    _assert_eq(RUNNER_PACKAGE_NAME, "blood_runner", "runner_package_name")
    _assert_eq(RUNNER_ENTRY, "blood_runner.main", "runner_entry")
    _assert_eq(RUNNER_CAPS, ["Env", "Fs", "Process", "Stdio"], "runner_caps")
    _assert_eq(
        runner_bootstrap_args("blood", "sysroot.k2", "package.blood", "runner.blood", "blood-runner"),
        ["blood", "sysroot.k2", "package.blood", "runner.blood", "blood-runner", "blood_runner.main"],
        "runner_bootstrap_args",
    )

def _test_targets():
    _assert_eq(is_wasm_target(TARGET_WASM32), True, "is_wasm_target_true")
    _assert_eq(is_wasm_target("x86_64-unknown-linux-gnu"), False, "is_wasm_target_false")
    _assert_eq(is_library_emit("cdylib"), True, "is_library_emit_cdylib")
    _assert_eq(is_library_emit("exe"), False, "is_library_emit_exe")
    _assert_eq(is_native_executable("", ""), True, "is_native_executable_default")
    _assert_eq(is_native_executable(TARGET_WASM32, "cdylib"), False, "is_native_executable_wasm")
    _assert_eq(is_native_executable("", "ir"), False, "is_native_executable_ir")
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
    _assert_eq(
        runner_args("blood", "sysroot.k2", "stage.tsv", "test", "", package_dir = ""),
        ["blood", "sysroot.k2", "stage.tsv", "test", "", "--package-dir", ""],
        "runner_args_root_package_dir",
    )
    _assert_eq(
        runner_args("blood", "sysroot.k2", "stage.tsv", "test", "", extra_args = ["-k", "foo"], package_dir = "sub/pkg", cc = "/usr/bin/clang"),
        ["blood", "sysroot.k2", "stage.tsv", "test", "", "--package-dir", "sub/pkg", "--cc", "/usr/bin/clang", "--", "-k", "foo"],
        "runner_args_nested_package_dir_and_cc",
    )
    _assert_eq(lint_args("app"), ["app"], "lint_args_default")
    _assert_eq(lint_args("app", fix = True), ["--fix", "app"], "lint_args_fix")
    _assert_eq(lint_args("app", dead = True), ["--dead", "app"], "lint_args_dead")
    _assert_eq(
        lint_args("app", dead = True, entries = ["app.main", "app.alt"]),
        ["--dead", "--entry", "app.main", "--entry", "app.alt", "app"],
        "lint_args_dead_with_entries",
    )
    _assert_eq(
        lint_args("app", fix = True, dead = True, entries = ["app.main"]),
        ["--fix", "--dead", "--entry", "app.main", "app"],
        "lint_args_fix_dead_with_entries",
    )

def _test_package():
    manifest = render_package_blood(
        pkg_name = "app",
        entry = "app.main",
        deps = [struct(pkg_name = "greeter", caps = ["Stdio"], allow_ffi = True)],
        caps = ["Fs"],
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
    no_caps_manifest = """\
Package {
    name: "app"
    caps: []
    deps: [
        Dep { name: "greeter", source: .Path { path: "../greeter" }, caps: [] }
    ]
}
"""
    for caps in [None, []]:
        _assert_eq(
            render_package_blood("app", deps = [struct(pkg_name = "greeter", caps = [], allow_ffi = False)], caps = caps),
            no_caps_manifest,
            "render_package_blood_without_caps",
        )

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
        struct(label = "//a:one", pkg_name = "one"),
        struct(label = "//a:two", pkg_name = "two"),
        struct(label = "//a:one", pkg_name = "one"),
    ])
    _assert_eq([p.pkg_name for p in deduped], ["one", "two"], "dedupe_packages")
    _assert_eq(relative_path("tests/sub/a.blood", "tests"), "sub/a.blood", "relative_path_inside")
    _assert_eq(relative_path("other/a.blood", "tests"), None, "relative_path_outside")
    _assert_eq(relative_path("../ext/a.blood", ""), None, "relative_path_external_root")

    _assert_eq(
        stage_files(
            "ws",
            [
                struct(pkg_name = "app", manifest = "manifest", srcs = [("main", "src/main.blood")]),
            ],
            data = [("fixture", "data/help.txt")],
        ),
        {
            "workspace.blood": "ws",
            "app/package.blood": "manifest",
            "app/src/main.blood": "main",
            "data/help.txt": "fixture",
        },
        "stage_files",
    )

def _test_pkgs():
    _assert_eq(bool(resolve_pkgs_sha256(DEFAULT_BLOOD_VERSION)), True, "resolve_pkgs_sha256")
    _assert_eq(
        pkgs_download_url("0.0.22"),
        "https://github.com/anomalyco/blood/archive/refs/tags/v0.0.22.tar.gz",
        "pkgs_download_url",
    )
    _assert_eq(pkgs_strip_prefix("0.0.22"), "blood-0.0.22/pkg", "pkgs_strip_prefix")
    _assert_eq(bproto_strip_prefix("0.0.22"), "blood-0.0.22/apps/bproto", "bproto_strip_prefix")
    _assert_eq(
        package_exclude_globs(FIRST_PARTY_PACKAGES["math"]),
        ["math/**/package.blood", "math/**/*_tests.blood", "math/tex/**"],
        "package_exclude_globs",
    )
    for name, pkg in FIRST_PARTY_PACKAGES.items():
        for cap in pkg["caps"]:
            _assert_eq(cap in VALID_CAPS, True, "{} capability {}".format(name, cap))
    _assert_eq(
        package_exclude_globs(FIRST_PARTY_PACKAGES["verify"]),
        ["verify/**/package.blood", "verify/**/*_tests.blood", "verify/verify_walks.blood"],
        "package_exclude_globs_with_excluded_file",
    )
    _assert_eq(FIRST_PARTY_PACKAGES["grpc"]["deps"], ["http", "proto"], "grpc_deps")
    _assert_eq(FIRST_PARTY_PACKAGES["proto_gen"]["package_name"], "proto.gen", "proto_gen_package_name")

def check_starlark_core():
    """Fails if any assertion does not hold. Called while loading `tests/`, in both build systems."""
    _test_toolchain()
    _test_targets()
    _test_package()
    _test_pkgs()
