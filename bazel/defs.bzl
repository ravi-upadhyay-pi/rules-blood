"""Bazel rules for building, testing, and linting Blood packages.

Follows a transparent-library model: `blood_library` emits a `BloodInfo`
provider and runs zero compile actions (optionally running `blood check` as a
Bazel validation action). Leaf rules (`blood_binary`, `blood_wasm`,
`blood_test`) stage the transitive workspace and invoke `blood` once against a
single definition-addressed store.
"""

load(
    "//starlark:package.bzl",
    "dedupe_packages",
    "relative_path",
    "render_package_blood",
    "render_workspace_blood",
    "stage_files",
)
load(
    "//starlark:targets.bzl",
    "TARGET_WASM32",
    "VALID_EMITS",
    "build_compiler_args",
    "cpu_env",
    "default_output_name",
    "effective_allow_ffi",
    "is_native_executable",
    "is_wasm_target",
    "lint_args",
    "manifest_entry",
    "runner_args",
    "wasm_ld_flags",
)

TOOLCHAIN_TYPE = "@rules_blood//bazel:toolchain_type"

BloodInfo = provider(
    doc = "Transitive Blood package sources and manifest metadata.",
    fields = {
        "allow_ffi": "bool: whether this package permits FFI.",
        "caps": "list[string]: names from `VALID_CAPS` that this package may use (e.g. `Stdio`).",
        "pkg_name": "string: Blood package namespace (e.g. `greeter` or `web.app`).",
        "transitive_packages": "depset[struct]: transitive package descriptors (name, manifest, srcs).",
    },
)

BloodWasmInfo = provider(
    doc = "Compiled Blood WebAssembly module metadata.",
    fields = {
        "label": "string: Bazel label string of the `blood_wasm` target.",
        "srcs": "depset[File]: transitive `.blood` source files.",
        "wasm": "File: compiled `.wasm` artifact.",
    },
)

def _package_dir(label):
    """Returns the package directory in `File.short_path` form (`../repo/pkg` when external)."""
    parts = []
    if label.repo_name:
        parts.append("../" + label.repo_name)
    if label.package:
        parts.append(label.package)
    return "/".join(parts)

def _make_self_package(ctx, pkg_name, entry):
    manifest = ctx.actions.declare_file("_{}/package.blood".format(ctx.label.name))
    ctx.actions.write(
        output = manifest,
        content = render_package_blood(
            pkg_name = pkg_name,
            entry = entry,
            deps = [dep[BloodInfo] for dep in ctx.attr.deps],
            caps = ctx.attr.caps,
            allow_ffi = ctx.attr.allow_ffi,
            ffi_symbols = ctx.attr.ffi_symbols,
            ld_flags = ctx.attr.ld_flags,
        ),
    )
    root = _package_dir(ctx.label)
    return struct(
        label = str(ctx.label),
        pkg_name = pkg_name,
        manifest = manifest,
        srcs = tuple([
            (src, relative_path(src.short_path, root) or src.basename)
            for src in ctx.files.srcs
        ]),
    )

def _collect_packages(self_pkg, deps):
    transitive = depset(
        direct = [self_pkg],
        transitive = [d[BloodInfo].transitive_packages for d in deps],
    )
    return dedupe_packages(transitive.to_list()), transitive

def _write_stage_files(ctx, packages, grants, use_short_path = False, data = None):
    ws_file = ctx.actions.declare_file("_{}/workspace.blood".format(ctx.label.name))
    ctx.actions.write(
        output = ws_file,
        content = render_workspace_blood([p.pkg_name for p in packages], grants),
    )
    staged = stage_files(ws_file, packages, data = data)
    spec_file = ctx.actions.declare_file("_{}/stage.tsv".format(ctx.label.name))
    ctx.actions.write(
        output = spec_file,
        content = "".join([
            "{}\t{}\n".format(file.short_path if use_short_path else file.path, path)
            for path, file in staged.items()
        ]),
    )
    return spec_file, staged.values() + [spec_file]

def _common_attrs():
    return {
        "allow_ffi": attr.bool(default = False),
        "caps": attr.string_list(default = []),
        "deps": attr.label_list(providers = [BloodInfo], default = []),
        "ffi_symbols": attr.string_list(default = []),
        "ld_flags": attr.string_list(default = []),
        "package_name": attr.string(default = ""),
        "srcs": attr.label_list(allow_files = [".blood"], mandatory = True),
    }

def _blood_library_impl(ctx):
    pkg_name = ctx.attr.package_name or ctx.label.name
    self_pkg = _make_self_package(ctx, pkg_name, entry = "")
    packages, transitive = _collect_packages(self_pkg, ctx.attr.deps)
    providers = [
        DefaultInfo(files = depset(ctx.files.srcs)),
        BloodInfo(
            pkg_name = pkg_name,
            caps = ctx.attr.caps,
            allow_ffi = effective_allow_ffi(ctx.attr.allow_ffi, ctx.attr.ffi_symbols, ctx.attr.ld_flags),
            transitive_packages = transitive,
        ),
    ]
    if ctx.attr.check:
        tc = ctx.toolchains[TOOLCHAIN_TYPE].bloodinfo
        spec_file, stage_inputs = _write_stage_files(ctx, packages, grants = [])
        stamp = ctx.actions.declare_file("_{}/check.ok".format(ctx.label.name))
        ctx.actions.run(
            mnemonic = "BloodCheck",
            progress_message = "Checking Blood package %{label}",
            executable = tc.runner,
            arguments = runner_args(tc.blood.path, tc.sysroot.path, spec_file.path, "check", stamp.path),
            inputs = depset(direct = stage_inputs, transitive = [tc.files]),
            outputs = [stamp],
            use_default_shell_env = True,
        )
        providers.append(OutputGroupInfo(_validation = depset([stamp])))
    return providers

blood_library = rule(
    doc = "Transparent Blood library (zero compile action; optional `blood check` validation).",
    implementation = _blood_library_impl,
    attrs = dict(_common_attrs(), **{
        "check": attr.bool(default = True),
    }),
    toolchains = [TOOLCHAIN_TYPE],
)

def _blood_binary_impl(ctx):
    pkg_name = ctx.attr.package_name or ctx.label.name
    self_pkg = _make_self_package(
        ctx,
        pkg_name,
        entry = manifest_entry(pkg_name, entry = ctx.attr.entry, emit = ctx.attr.emit),
    )
    packages, _ = _collect_packages(self_pkg, ctx.attr.deps)
    tc = ctx.toolchains[TOOLCHAIN_TYPE].bloodinfo
    spec_file, stage_inputs = _write_stage_files(ctx, packages, grants = ctx.attr.grants)
    out_name = default_output_name(ctx.label.name, target = ctx.attr.target, out = ctx.attr.out)
    out = ctx.actions.declare_file(out_name)
    compiler_args = build_compiler_args(
        pkg_name,
        entry = ctx.attr.entry,
        target = ctx.attr.target,
        emit = ctx.attr.emit,
        release = ctx.attr.release,
    )
    ctx.actions.run(
        mnemonic = "BloodBuild",
        progress_message = "Building Blood target %{label}",
        executable = tc.runner,
        arguments = runner_args(tc.blood.path, tc.sysroot.path, spec_file.path, "build", out.path, extra_args = compiler_args),
        env = cpu_env(ctx.attr.cpu),
        inputs = depset(direct = stage_inputs, transitive = [tc.files]),
        outputs = [out],
        use_default_shell_env = True,
    )
    if is_native_executable(ctx.attr.target, ctx.attr.emit):
        return [DefaultInfo(files = depset([out]), executable = out)]
    providers = [DefaultInfo(files = depset([out]), runfiles = ctx.runfiles(files = [out]))]
    if is_wasm_target(ctx.attr.target):
        providers.append(BloodWasmInfo(
            wasm = out,
            label = str(ctx.label),
            srcs = depset([src for pkg in packages for src, _ in pkg.srcs]),
        ))
    return providers

_BINARY_ATTRS = dict(_common_attrs(), **{
    "cpu": attr.string(default = ""),
    "emit": attr.string(default = "", values = VALID_EMITS),
    "entry": attr.string(default = ""),
    "grants": attr.string_list(default = []),
    "out": attr.string(default = ""),
    "release": attr.bool(default = False),
    "target": attr.string(default = ""),
})

_blood_binary_rule = rule(
    doc = "Compiles a Blood library or other artifact that does not run on this machine.",
    implementation = _blood_binary_impl,
    attrs = _BINARY_ATTRS,
    toolchains = [TOOLCHAIN_TYPE],
)

_blood_executable_rule = rule(
    doc = "Compiles a runnable native Blood executable.",
    implementation = _blood_binary_impl,
    executable = True,
    attrs = _BINARY_ATTRS,
    toolchains = [TOOLCHAIN_TYPE],
)

def blood_binary(name, target = "", emit = "", **kwargs):
    """Builds a Blood binary (or artifact when `target`/`emit` is non-native)."""
    if is_native_executable(target, emit):
        _blood_executable_rule(name = name, target = target, emit = emit, **kwargs)
    else:
        _blood_binary_rule(name = name, target = target, emit = emit, **kwargs)

def blood_wasm(name, ld_flags = None, **kwargs):
    """Builds a `wasm32-unknown-unknown` cdylib `.wasm` module exporting linear memory."""
    _blood_binary_rule(
        name = name,
        target = TARGET_WASM32,
        emit = "cdylib",
        ld_flags = wasm_ld_flags(ld_flags),
        **kwargs
    )

def _shell_quote(value):
    return "'" + value.replace("'", "'\\''") + "'"

def _write_runner_executable(
        ctx,
        packages,
        mode,
        extra_args = None,
        writeback_file = None,
        forward_args = False,
        data = None,
        package_dir = None):
    """Generates an executable launcher and runfiles tree for `test`, `lint`, and `lint-fix` targets.

    When `forward_args` is True, CLI flags passed by the caller (such as `--dry-run`)
    are appended to the compiled Blood runner via `"$@"`.
    """
    tc = ctx.toolchains[TOOLCHAIN_TYPE].bloodinfo
    spec_file, stage_inputs = _write_stage_files(
        ctx,
        packages,
        grants = ctx.attr.grants,
        use_short_path = True,
        data = data,
    )
    out_arg = "./" + writeback_file.short_path if writeback_file else ""
    args = runner_args(
        "./" + tc.blood.short_path,
        "./" + tc.sysroot.short_path,
        "./" + spec_file.short_path,
        mode,
        out_arg,
        extra_args = extra_args,
        package_dir = package_dir,
    )
    quoted_args = " ".join([_shell_quote(arg) for arg in args])
    if forward_args:
        if not extra_args:
            quoted_args += " '--'"
        quoted_args += ' "$@"'
    launcher = ctx.actions.declare_file(ctx.label.name + ".sh")
    ctx.actions.expand_template(
        template = ctx.file._launcher_template,
        output = launcher,
        is_executable = True,
        substitutions = {
            "%ARGS%": quoted_args,
            "%RUNNER%": _shell_quote("./" + tc.runner.short_path),
        },
    )
    extra_runfiles = [writeback_file] if writeback_file else []
    runfiles = ctx.runfiles(
        files = stage_inputs + extra_runfiles + [tc.runner],
        transitive_files = tc.files,
    )
    return [DefaultInfo(executable = launcher, runfiles = runfiles)]

def _blood_test_impl(ctx):
    """Runs `blood test`, staging package-relative `data` files and exporting `BLOOD_PACKAGE_ROOT`."""
    pkg_name = ctx.attr.package_name or ctx.label.name
    self_pkg = _make_self_package(ctx, pkg_name, entry = "")
    packages, _ = _collect_packages(self_pkg, ctx.attr.deps)
    root = _package_dir(ctx.label)
    data = [(f, relative_path(f.short_path, root) or f.basename) for f in ctx.files.data]
    return _write_runner_executable(
        ctx,
        packages,
        "test",
        forward_args = True,
        data = data,
        package_dir = ctx.label.package,
    )

blood_test = rule(
    doc = "Runs `blood test` on a Blood package and its transitive dependencies.",
    implementation = _blood_test_impl,
    test = True,
    attrs = dict(_common_attrs(), **{
        "data": attr.label_list(allow_files = True, default = []),
        "grants": attr.string_list(default = []),
        "_launcher_template": attr.label(
            default = Label("//tools:bazel_runner_launcher.sh.tpl"),
            allow_single_file = True,
        ),
    }),
    toolchains = [TOOLCHAIN_TYPE],
)

def _blood_lint_impl(ctx):
    pkg_name = ctx.attr.package_name or ctx.label.name
    self_pkg = _make_self_package(ctx, pkg_name, entry = "")
    packages, _ = _collect_packages(self_pkg, ctx.attr.deps)
    return _write_runner_executable(
        ctx,
        packages,
        "lint",
        extra_args = lint_args(pkg_name, dead = ctx.attr.dead, entries = ctx.attr.entries),
    )

# Bazel requires `rule(test = True)` symbols to end in `_test`, so the `blood_lint` macro wraps this rule to match Buck2's name.
_blood_lint_test = rule(
    doc = "Runs `blood lint` on a Blood package (scoped to its own `srcs`).",
    implementation = _blood_lint_impl,
    test = True,
    attrs = dict(_common_attrs(), **{
        "dead": attr.bool(default = False),
        "entries": attr.string_list(default = []),
        "grants": attr.string_list(default = []),
        "_launcher_template": attr.label(
            default = Label("//tools:bazel_runner_launcher.sh.tpl"),
            allow_single_file = True,
        ),
    }),
    toolchains = [TOOLCHAIN_TYPE],
)

def blood_lint(**kwargs):
    """Runs `blood lint` on a Blood package (scoped to its own `srcs`)."""
    _blood_lint_test(**kwargs)

def _blood_lint_fix_impl(ctx):
    pkg_name = ctx.attr.package_name or ctx.label.name
    self_pkg = _make_self_package(ctx, pkg_name, entry = "")
    packages, _ = _collect_packages(self_pkg, ctx.attr.deps)
    # Only include editable files inside the current workspace (excluding generated outputs and external repos).
    writeback_file = ctx.actions.declare_file("_{}/writeback.tsv".format(ctx.label.name))
    ctx.actions.write(
        output = writeback_file,
        content = "".join([
            "{}\t{}/{}\n".format(src.short_path, pkg_name, rel)
            for src, rel in self_pkg.srcs
            if src.is_source and not src.short_path.startswith("../")
        ]),
    )
    return _write_runner_executable(
        ctx,
        packages,
        "lint-fix",
        extra_args = lint_args(pkg_name, fix = True),
        writeback_file = writeback_file,
        forward_args = True,
    )

blood_lint_fix = rule(
    doc = "Runs `blood lint --fix` on a Blood package and writes fixes back to its `srcs`.",
    implementation = _blood_lint_fix_impl,
    executable = True,
    attrs = dict(_common_attrs(), **{
        "grants": attr.string_list(default = []),
        "_launcher_template": attr.label(
            default = Label("//tools:bazel_runner_launcher.sh.tpl"),
            allow_single_file = True,
        ),
    }),
    toolchains = [TOOLCHAIN_TYPE],
)

def _blood_check_test_impl(ctx):
    """Runs `blood check` on `pkg` and its transitive dependencies as a test target."""
    packages = dedupe_packages(ctx.attr.pkg[BloodInfo].transitive_packages.to_list())
    return _write_runner_executable(ctx, packages, "check")

blood_check_test = rule(
    doc = "Runs `blood check` on a `blood_library` target without adding check overhead to its consumers.",
    implementation = _blood_check_test_impl,
    test = True,
    attrs = {
        "grants": attr.string_list(default = []),
        "pkg": attr.label(providers = [BloodInfo], mandatory = True),
        "_launcher_template": attr.label(
            default = Label("//tools:bazel_runner_launcher.sh.tpl"),
            allow_single_file = True,
        ),
    },
    toolchains = [TOOLCHAIN_TYPE],
)
