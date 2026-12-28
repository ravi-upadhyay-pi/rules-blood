"""Bazel rules for building, testing, and serving Blood packages.

Follows a transparent-library model: `blood_library` emits a `BloodInfo`
provider and runs zero compile actions (optionally running `blood check` as a
Bazel validation action). Leaf rules (`blood_binary`, `blood_wasm`,
`blood_test`) stage the transitive workspace and invoke `blood` once against a
single definition-addressed store.
"""

load(
    "//starlark:dev_server.bzl",
    "DEFAULT_DEV_HOST",
    "DEFAULT_DEV_PORT",
    "DEFAULT_LIVE_RELOAD_PATH",
    "DEFAULT_WATCH_EXTENSIONS",
    "make_dev_server_config",
    "parent_dir",
)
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

TOOLCHAIN_TYPE = "@rules_blood//blood:toolchain_type"

BloodInfo = provider(
    doc = "Transitive Blood package sources and manifest metadata.",
    fields = {
        "allow_ffi": "bool: whether this package permits FFI.",
        "caps": "list[string]: declared capability names (without leading dot, e.g. `Stdio`).",
        "pkg_name": "string: Blood package namespace (e.g. `greeter` or `web.app`).",
        "transitive_packages": "depset[struct]: transitive package descriptors (name, manifest, srcs).",
    },
)

BloodWasmInfo = provider(
    doc = "Compiled Blood WebAssembly module metadata for hot-reload dev servers.",
    fields = {
        "label": "Label: Bazel label of the `blood_wasm` target.",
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

def _write_stage_files(ctx, packages, grants, use_short_path = False):
    ws_file = ctx.actions.declare_file("_{}/workspace.blood".format(ctx.label.name))
    ctx.actions.write(
        output = ws_file,
        content = render_workspace_blood([p.pkg_name for p in packages], grants),
    )
    staged = stage_files(ws_file, packages)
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
        "_runner": attr.label(
            default = Label("//tools:runner.sh"),
            allow_single_file = True,
            executable = True,
            cfg = "exec",
        ),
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
            executable = ctx.executable._runner,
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
        executable = ctx.executable._runner,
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
            label = ctx.label,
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
        self_pkg,
        packages,
        mode,
        extra_args = None,
        writeback_file = None,
        forward_args = False):
    """Generates an executable launcher and runfiles tree for `test`, `lint`, and `lint-fix` targets.

    When `forward_args` is True, CLI flags passed by the caller (such as `--dry-run`)
    are appended to `tools/runner.sh` via `"$@"`.
    """
    tc = ctx.toolchains[TOOLCHAIN_TYPE].bloodinfo
    spec_file, stage_inputs = _write_stage_files(ctx, packages, grants = ctx.attr.grants, use_short_path = True)

    out_arg = "./" + writeback_file.short_path if writeback_file else ""
    args = runner_args(
        "./" + tc.blood.short_path,
        "./" + tc.sysroot.short_path,
        "./" + spec_file.short_path,
        mode,
        out_arg,
        extra_args = extra_args,
    )
    quoted_args = " ".join([_shell_quote(arg) for arg in args])
    if forward_args:
        quoted_args += ' "$@"'

    launcher = ctx.actions.declare_file(ctx.label.name + ".sh")
    ctx.actions.write(
        output = launcher,
        is_executable = True,
        content = """\
#!/bin/sh
set -eu
export TMPDIR="${{TEST_TMPDIR:-${{TMPDIR:-/tmp}}}}"
exec {runner} {args}
""".format(
            runner = _shell_quote("./" + ctx.executable._runner.short_path),
            args = quoted_args,
        ),
    )

    extra_runfiles = [writeback_file] if writeback_file else []
    runfiles = ctx.runfiles(
        files = stage_inputs + extra_runfiles + [ctx.executable._runner],
        transitive_files = tc.files,
    )
    return [DefaultInfo(executable = launcher, runfiles = runfiles)]

def _blood_test_impl(ctx):
    pkg_name = ctx.attr.package_name or ctx.label.name
    self_pkg = _make_self_package(ctx, pkg_name, entry = "")
    packages, _ = _collect_packages(self_pkg, ctx.attr.deps)
    return _write_runner_executable(ctx, self_pkg, packages, "test")

blood_test = rule(
    doc = "Runs `blood test` on a Blood package and its transitive dependencies.",
    implementation = _blood_test_impl,
    test = True,
    attrs = dict(_common_attrs(), **{
        "grants": attr.string_list(default = []),
    }),
    toolchains = [TOOLCHAIN_TYPE],
)

def _blood_lint_impl(ctx):
    pkg_name = ctx.attr.package_name or ctx.label.name
    self_pkg = _make_self_package(ctx, pkg_name, entry = "")
    packages, _ = _collect_packages(self_pkg, ctx.attr.deps)
    return _write_runner_executable(
        ctx,
        self_pkg,
        packages,
        "lint",
        extra_args = lint_args(pkg_name, dead = ctx.attr.dead, entries = ctx.attr.entries),
    )

_blood_lint_test = rule(
    doc = "Runs `blood lint` on a Blood package (scoped to its own `srcs`).",
    implementation = _blood_lint_impl,
    test = True,
    attrs = dict(_common_attrs(), **{
        "dead": attr.bool(default = False),
        "entries": attr.string_list(default = []),
        "grants": attr.string_list(default = []),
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
        self_pkg,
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
    }),
    toolchains = [TOOLCHAIN_TYPE],
)

def _format_bazel_label(lbl):
    # `repo_name` is canonical, so external labels need the `@@` form.
    repo = "@@" + lbl.repo_name if lbl.repo_name else ""
    return "{}//{}:{}".format(repo, lbl.package, lbl.name)

def _bin_relpath(f):
    if f.short_path.startswith("../"):
        return "external/" + f.short_path[3:]
    return f.short_path

def _blood_wasm_dev_server_impl(ctx):
    wasm_target = ctx.attr.wasm
    if BloodWasmInfo in wasm_target:
        wasm_info = wasm_target[BloodWasmInfo]
        wasm_file = wasm_info.wasm
        wasm_label = _format_bazel_label(wasm_info.label)
        blood_srcs = wasm_info.srcs.to_list()
    else:
        files = wasm_target.files.to_list()
        if len(files) != 1:
            fail("Expected exactly 1 wasm output from {}, got {}".format(wasm_target.label, len(files)))
        wasm_file = files[0]
        wasm_label = _format_bazel_label(wasm_target.label)
        blood_srcs = []

    wasm_served = ctx.attr.wasm_name or wasm_file.basename
    static_files = {}
    runfile_list = [wasm_file, ctx.file._server]
    watch_files = []
    watch_dirs = {}

    def _register_watch_dir(d):
        if d and not d.startswith(".."):
            watch_dirs[d] = True

    for src in blood_srcs:
        if src.is_source and not src.short_path.startswith("../"):
            watch_files.append(src.short_path)
            _register_watch_dir(parent_dir(src.short_path))

    def _serve(f, url_path):
        rel = url_path.lstrip("/")
        prev = static_files.get(rel)
        if prev and prev["runfile_path"] != f.short_path:
            fail("Both {} and {} would be served at /{}; give one an explicit path in `files`".format(
                prev["runfile_path"],
                f.short_path,
                rel,
            ))
        runfile_list.append(f)
        is_external = f.short_path.startswith("../")
        is_ws_src = f.is_source and not is_external
        static_files[rel] = {
            "workspace_path": f.short_path if is_ws_src else None,
            "bin_relpath": None if f.is_source else _bin_relpath(f),
            "runfile_path": f.short_path,
        }
        if is_ws_src:
            watch_files.append(f.short_path)
            _register_watch_dir(parent_dir(f.short_path))

    for target, rel in ctx.attr.files.items():
        files = target.files.to_list()
        if len(files) != 1:
            fail("Expected exactly 1 file for {}, got {}".format(rel, len(files)))
        _serve(files[0], rel)

    for f in ctx.files.assets:
        if f.short_path.startswith("../"):
            # Keep the repository's own layout so relative ES module imports resolve.
            rel = f.short_path.split("/", 2)[2]
        else:
            rel = relative_path(f.short_path, _package_dir(ctx.label)) or f.short_path
        _serve(f, rel)

    for extra_dir in ctx.attr.watch_dirs:
        _register_watch_dir(extra_dir.strip("/"))

    config = make_dev_server_config(
        wasm_target = wasm_label,
        wasm_bin_relpath = _bin_relpath(wasm_file),
        wasm_served_path = wasm_served,
        wasm_runfile_path = wasm_file.short_path,
        static_files = static_files,
        watch_files = depset(watch_files).to_list(),
        watch_dirs = watch_dirs.keys(),
        watch_extensions = ctx.attr.watch_extensions,
        default_host = ctx.attr.host,
        default_port = ctx.attr.port,
        bazel_flags = ctx.attr.bazel_flags,
        inject_reload = ctx.attr.inject_reload,
        live_reload_path = ctx.attr.live_reload_path,
    )

    config_file = ctx.actions.declare_file("_{}/dev_server_config.json".format(ctx.label.name))
    ctx.actions.write(output = config_file, content = json.encode_indent(config, indent = "  ") + "\n")
    runfile_list.append(config_file)

    launcher = ctx.actions.declare_file(ctx.label.name + ".sh")
    ctx.actions.write(
        output = launcher,
        is_executable = True,
        content = """\
#!/bin/sh
set -eu
exec python3 "./{server}" --config "./{config}" "$@"
""".format(
            server = ctx.file._server.short_path,
            config = config_file.short_path,
        ),
    )

    return [DefaultInfo(executable = launcher, runfiles = ctx.runfiles(files = runfile_list))]

blood_wasm_dev_server = rule(
    doc = "Runs a hot-reloading HTTP + SSE dev server for a `blood_wasm` target and web assets.",
    implementation = _blood_wasm_dev_server_impl,
    executable = True,
    attrs = {
        "assets": attr.label_list(
            allow_files = True,
            default = [],
            doc = "Static web assets. Files in this package are served relative to it, files in other " +
                  "packages at their workspace path, and external files at their path inside their repository.",
        ),
        "bazel_flags": attr.string_list(
            default = [],
            doc = "Extra Bazel flags passed to incremental `bazel build` invocations.",
        ),
        "files": attr.label_keyed_string_dict(
            allow_files = True,
            default = {},
            doc = "Explicit mapping of file target -> served URL path.",
        ),
        "host": attr.string(
            default = DEFAULT_DEV_HOST,
            doc = "Default bind host address.",
        ),
        "inject_reload": attr.bool(
            default = True,
            doc = "Auto-inject the SSE live-reload script into served HTML files.",
        ),
        "live_reload_path": attr.string(
            default = DEFAULT_LIVE_RELOAD_PATH,
            doc = "HTTP path for the Server-Sent Events reload stream.",
        ),
        "port": attr.int(
            default = DEFAULT_DEV_PORT,
            doc = "Default HTTP listen port (overridable via `--port` or positional arg).",
        ),
        "wasm": attr.label(
            mandatory = True,
            doc = "The `blood_wasm` target to serve and rebuild on Blood source edits.",
        ),
        "wasm_name": attr.string(
            default = "",
            doc = "Served URL path for the `.wasm` artifact (defaults to its basename).",
        ),
        "watch_dirs": attr.string_list(
            default = [],
            doc = "Extra workspace-relative directories to watch for changes.",
        ),
        "watch_extensions": attr.string_list(
            default = DEFAULT_WATCH_EXTENSIONS,
            doc = "File extensions monitored inside watched directories.",
        ),
        "_server": attr.label(
            default = Label("//tools:wasm_dev_server.py"),
            allow_single_file = True,
        ),
    },
)
