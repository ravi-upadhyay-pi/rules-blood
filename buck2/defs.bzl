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

"""Buck2 rules for building and testing Blood packages, backed by `//starlark`."""

load(
    "//starlark:package.bzl",
    "dedupe_packages",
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
    "manifest_entry",
    "runner_args",
    "wasm_ld_flags",
)
load(":toolchain.bzl", "BloodToolchainInfo")

BloodPackageSet = transitive_set()

BloodInfo = provider(
    doc = "Transitive Blood package sources and manifest metadata.",
    fields = [
        "allow_ffi",
        "caps",
        "pkg_name",
        "transitive_packages",
    ],
)

BloodWasmInfo = provider(
    doc = "Compiled Blood WebAssembly module metadata.",
    fields = [
        "label",
        "srcs",
        "wasm",
    ],
)

def _make_self_package(ctx, pkg_name, entry):
    manifest = ctx.actions.write(
        "_{}/package.blood".format(ctx.label.name),
        render_package_blood(
            pkg_name = pkg_name,
            entry = entry,
            deps = [dep[BloodInfo] for dep in ctx.attrs.deps],
            caps = ctx.attrs.caps,
            allow_ffi = ctx.attrs.allow_ffi,
            ffi_symbols = ctx.attrs.ffi_symbols,
            ld_flags = ctx.attrs.ld_flags,
        ),
    )
    return struct(
        label = str(ctx.label),
        pkg_name = pkg_name,
        manifest = manifest,
        # Buck2 `Artifact.short_path` is already relative to the owning package.
        srcs = [(src, src.short_path) for src in ctx.attrs.srcs],
    )

def _collect_packages(ctx, self_pkg):
    tset = ctx.actions.tset(
        BloodPackageSet,
        value = self_pkg,
        children = [d[BloodInfo].transitive_packages for d in ctx.attrs.deps],
    )
    return dedupe_packages(list(tset.traverse())), tset

def _toolchain(ctx):
    return ctx.attrs._blood_toolchain[BloodToolchainInfo]

def _runner_command(ctx, packages, mode, out = "", grants = [], extra_args = None):
    """Stages `packages` and returns the command that runs `blood <mode>` on them."""
    ws_file = ctx.actions.write(
        "_{}/workspace.blood".format(ctx.label.name),
        render_workspace_blood([p.pkg_name for p in packages], grants),
    )
    spec_file = ctx.actions.write(
        "_{}/stage.tsv".format(ctx.label.name),
        [cmd_args(file, "\t", path, delimiter = "") for path, file in stage_files(ws_file, packages).items()],
        with_inputs = True,
    )
    toolchain = _toolchain(ctx)
    return cmd_args(
        "/bin/sh",
        ctx.attrs._runner,
        runner_args(toolchain.blood, toolchain.sysroot, spec_file, mode, out, extra_args = extra_args),
        hidden = toolchain.std_store,
    )

def _common_attrs():
    return {
        "allow_ffi": attrs.bool(default = False),
        "caps": attrs.list(attrs.string(), default = []),
        "deps": attrs.list(attrs.dep(providers = [BloodInfo]), default = []),
        "ffi_symbols": attrs.list(attrs.string(), default = []),
        "ld_flags": attrs.list(attrs.string(), default = []),
        "package_name": attrs.string(default = ""),
        "srcs": attrs.list(attrs.source()),
        "_blood_toolchain": attrs.toolchain_dep(
            default = "toolchains//:blood",
            providers = [BloodToolchainInfo],
        ),
        "_runner": attrs.source(default = "//tools:runner.sh"),
    }

def _blood_library_impl(ctx):
    pkg_name = ctx.attrs.package_name or ctx.label.name
    self_pkg = _make_self_package(ctx, pkg_name, entry = "")
    packages, tset = _collect_packages(ctx, self_pkg)

    checks = []
    if ctx.attrs.check:
        stamp = ctx.actions.declare_output("_{}/check.ok".format(ctx.label.name))
        ctx.actions.run(
            _runner_command(ctx, packages, "check", out = stamp.as_output()),
            category = "blood_check",
            env = _toolchain(ctx).env,
        )
        checks.append(stamp)

    return [
        # Building the library checks it; depending on it does not.
        DefaultInfo(default_outputs = ctx.attrs.srcs, other_outputs = checks),
        BloodInfo(
            pkg_name = pkg_name,
            caps = ctx.attrs.caps,
            allow_ffi = effective_allow_ffi(ctx.attrs.allow_ffi, ctx.attrs.ffi_symbols, ctx.attrs.ld_flags),
            transitive_packages = tset,
        ),
    ]

blood_library = rule(
    impl = _blood_library_impl,
    attrs = dict(_common_attrs(), **{
        "check": attrs.bool(default = True),
    }),
)

def _blood_binary_impl(ctx):
    pkg_name = ctx.attrs.package_name or ctx.label.name
    self_pkg = _make_self_package(
        ctx,
        pkg_name,
        entry = manifest_entry(pkg_name, entry = ctx.attrs.entry, emit = ctx.attrs.emit),
    )
    packages, _ = _collect_packages(ctx, self_pkg)

    out_name = default_output_name(ctx.label.name, target = ctx.attrs.target, out = ctx.attrs.out)
    out = ctx.actions.declare_output(out_name)

    compiler_args = build_compiler_args(
        pkg_name,
        entry = ctx.attrs.entry,
        target = ctx.attrs.target,
        emit = ctx.attrs.emit,
        release = ctx.attrs.release,
    )
    ctx.actions.run(
        _runner_command(
            ctx,
            packages,
            "build",
            out = out.as_output(),
            grants = ctx.attrs.grants,
            extra_args = compiler_args,
        ),
        category = "blood_build",
        env = _toolchain(ctx).env | cpu_env(ctx.attrs.cpu),
    )

    providers = [DefaultInfo(default_outputs = [out])]
    if is_wasm_target(ctx.attrs.target):
        providers.append(BloodWasmInfo(
            wasm = out,
            label = str(ctx.label),
            srcs = [src for pkg in packages for src, _ in pkg.srcs],
        ))
    if is_native_executable(ctx.attrs.target, ctx.attrs.emit):
        providers.append(RunInfo(args = cmd_args(out)))
    return providers

blood_binary = rule(
    impl = _blood_binary_impl,
    attrs = dict(_common_attrs(), **{
        "cpu": attrs.string(default = ""),
        "emit": attrs.enum(VALID_EMITS, default = ""),
        "entry": attrs.string(default = ""),
        "grants": attrs.list(attrs.string(), default = []),
        "out": attrs.string(default = ""),
        "release": attrs.bool(default = False),
        "target": attrs.string(default = ""),
    }),
)

def blood_wasm(name, ld_flags = None, **kwargs):
    """Builds a `wasm32-unknown-unknown` cdylib `.wasm` module exporting linear memory."""
    blood_binary(
        name = name,
        target = TARGET_WASM32,
        emit = "cdylib",
        ld_flags = wasm_ld_flags(ld_flags),
        **kwargs
    )

def _blood_test_impl(ctx):
    pkg_name = ctx.attrs.package_name or ctx.label.name
    self_pkg = _make_self_package(ctx, pkg_name, entry = "")
    packages, _ = _collect_packages(ctx, self_pkg)

    cmd = _runner_command(ctx, packages, "test", grants = ctx.attrs.grants)
    return [
        DefaultInfo(),
        # Staged paths are relative to the project root.
        ExternalRunnerTestInfo(
            type = "blood",
            command = [cmd],
            env = _toolchain(ctx).env,
            run_from_project_root = True,
        ),
    ]

blood_test = rule(
    impl = _blood_test_impl,
    attrs = dict(_common_attrs(), **{
        "grants": attrs.list(attrs.string(), default = []),
    }),
)

def _blood_lint_impl(ctx):
    pkg_name = ctx.attrs.package_name or ctx.label.name
    self_pkg = _make_self_package(ctx, pkg_name, entry = "")
    packages, _ = _collect_packages(ctx, self_pkg)

    cmd = _runner_command(ctx, packages, "lint")
    return [
        DefaultInfo(),
        ExternalRunnerTestInfo(
            type = "blood",
            command = [cmd],
            env = _toolchain(ctx).env,
            run_from_project_root = True,
        ),
    ]

blood_lint = rule(
    impl = _blood_lint_impl,
    attrs = _common_attrs(),
)
