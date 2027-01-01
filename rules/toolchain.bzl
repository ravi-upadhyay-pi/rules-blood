"""Weld adapter for Blood compiler toolchains reusing `//starlark:toolchain.bzl`."""

load("//starlark:package.bzl", "render_package_blood")
load(
    "//starlark:toolchain.bzl",
    "COMPILER_RELPATH",
    "DEFAULT_BLOOD_REPO",
    "DEFAULT_BLOOD_VERSION",
    "RUNNER_CAPS",
    "RUNNER_ENTRY",
    "RUNNER_PACKAGE_NAME",
    "SYSROOT_RELPATH",
    "resolve_toolchain_checksums",
    "toolchain_download_url",
)

DEFAULT_PATH = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"

BloodToolchainInfo = provider(
    doc = "Resolved Blood compiler toolchain artifacts, compiled runner, and optional C/WASM tool bindings.",
    fields = [
        "blood",
        "cc",
        "cc_outputs",
        "runner",
        "std_store",
        "sysroot",
        "version",
        "wasm_ld",
    ],
)

def blood_toolchain(name, visibility = [], **kwargs):
    """Declares a Blood compiler with its compiled runner and optional explicit `cc` and `wasm_ld` targets or paths."""
    _blood_compiler(
        name = name + "_compiler",
        **kwargs
    )
    _blood_toolchain(
        name = name,
        compiler = ":" + name + "_compiler",
        visibility = visibility,
    )

def blood_toolchain_download(
        name,
        platform = None,
        version = DEFAULT_BLOOD_VERSION,
        repo = DEFAULT_BLOOD_REPO,
        visibility = ["PUBLIC"]):
    """Declares a `blood_toolchain` from a Blood release archive using Weld platform constraints."""
    checksums = resolve_toolchain_checksums(version)
    if platform != None:
        if platform not in checksums:
            fail("Unsupported Blood platform {!r}; known platforms: {}".format(
                platform,
                sorted(checksums.keys()),
            ))
        urls = [toolchain_download_url(version, platform, repo = repo)]
        sha256 = checksums[platform]
    else:
        urls = _platform_select(checksums, lambda key: [toolchain_download_url(version, key, repo = repo)])
        sha256 = _platform_select(checksums, lambda key: checksums[key])
    archive_target = name + "_archive"
    native.http_archive(
        name = archive_target,
        urls = urls,
        sha256 = sha256,
        sub_targets = [
            COMPILER_RELPATH,
            SYSROOT_RELPATH,
            "std-store",
        ],
    )
    blood_toolchain(
        name = name,
        blood = ":{}[{}]".format(archive_target, COMPILER_RELPATH),
        sysroot = ":{}[{}]".format(archive_target, SYSROOT_RELPATH),
        std_store = [":{}[std-store]".format(archive_target)],
        version = version,
        visibility = visibility,
    )

def blood_toolchain_dep():
    """Returns the Blood toolchain dependency attribute for Weld rules.

    Defaults to `@rules_blood//rules:blood` so downstream repositories need no local toolchain target.
    Set `config = {"blood": {"toolchain": "@repo//pkg:target"}}` (or `"@//pkg:target"`) in `WELD` to override it.
    """
    configured = read_root_config("blood", "toolchain", "")
    if configured:
        _check_repo_label("toolchain", configured)
    return attrs.toolchain_dep(
        default = configured or "@rules_blood//rules:blood",
        providers = [BloodToolchainInfo],
    )

def toolchain_env(toolchain, include_wasm_ld = False):
    """Builds the tool environment dictionary for Weld actions and tests.

    Keeping `BLOOD_WASM_LD` opt-in ensures native builds, tests, and lint targets
    do not materialize or download a WebAssembly linker toolchain.
    """
    env = {"PATH": DEFAULT_PATH}
    if toolchain.cc != None:
        env["BLOOD_CC"] = cmd_args(toolchain.cc)
    if include_wasm_ld and toolchain.wasm_ld != None:
        env["BLOOD_WASM_LD"] = cmd_args(toolchain.wasm_ld)
    return env

def _check_repo_label(setting, label):
    if not (label.startswith("@") and "//" in label[1:]):
        fail("`config[\"blood\"][\"{}\"]` must be a repository-qualified label (`@repo//pkg:target` or `@//pkg:target`), got `{}`".format(setting, label))

def _parse_tool_config(setting):
    raw = read_root_config("blood", setting, "")
    if "//" in raw or raw.startswith(":"):
        _check_repo_label(setting, raw)
        return raw, ""
    return None, raw

def _platform_select(checksums, value_fn):
    branches = {}
    for platform in sorted(checksums.keys()):
        branches["@weld//platforms:" + platform.replace("-", "_")] = value_fn(platform)
    return select(branches)

def _tool_dep_attr(default_target):
    if default_target:
        return attrs.exec_dep(providers = [RunInfo], default = default_target)
    return attrs.option(attrs.exec_dep(providers = [RunInfo]), default = None)

def _resolve_tool(dep_attr, path_attr):
    if path_attr:
        return path_attr
    if dep_attr != None:
        return dep_attr[RunInfo]
    return None

_DEFAULT_CC_DEP, _DEFAULT_CC_PATH = _parse_tool_config("cc")
_DEFAULT_WASM_LD_DEP, _DEFAULT_WASM_LD_PATH = _parse_tool_config("wasm_ld")

def _blood_compiler_impl(ctx):
    if not ctx.attrs.std_store:
        fail("blood_toolchain requires at least one std_store entry")
    cc = _resolve_tool(ctx.attrs.cc_dep, ctx.attrs.cc)
    manifest = ctx.actions.write(
        "_{}/package.blood".format(ctx.label.name),
        render_package_blood(RUNNER_PACKAGE_NAME, entry = RUNNER_ENTRY, caps = RUNNER_CAPS),
    )
    ws = ctx.actions.copied_dir(
        "_{}/ws".format(ctx.label.name),
        {
            "package.blood": manifest,
            "runner.blood": ctx.attrs.runner_src,
        },
    )
    runner = ctx.actions.declare_output("_{}/blood-runner".format(ctx.label.name))
    env = {
        "BLOOD_CACHE_DIR": ".weld-blood/cache",
        "BLOOD_CALLS": "off",
        "BLOOD_DB": ".weld-blood/db",
        "BLOOD_OBJ_CACHE": ".weld-blood/cache/objs",
        "BLOOD_OFFLINE": "1",
        "BLOOD_PKG_CACHE": ".weld-blood/cache/pkgs",
        "BLOOD_STD_STORE": cmd_args(ctx.attrs.std_store[0], absolute = True),
        "BLOOD_TOOLCHAIN": "local",
        "BLOOD_TOOLCHAIN_AUTO": "0",
        "PATH": DEFAULT_PATH,
    }
    if cc != None:
        env["BLOOD_CC"] = cmd_args(cc, absolute = True)
    ctx.actions.run(
        cmd_args(
            ctx.attrs.blood,
            "build",
            RUNNER_ENTRY,
            "--release",
            "-o",
            cmd_args(runner.as_output(), absolute = True),
            hidden = [ctx.attrs.sysroot] + ctx.attrs.std_store,
        ),
        category = "blood_bootstrap_runner",
        cwd = ws,
        env = env,
    )
    return [
        DefaultInfo(),
        BloodToolchainInfo(
            blood = ctx.attrs.blood,
            cc = cc,
            cc_outputs = list(ctx.attrs.cc_dep[DefaultInfo].default_outputs) if (not ctx.attrs.cc and ctx.attrs.cc_dep != None) else [],
            runner = runner,
            std_store = ctx.attrs.std_store,
            sysroot = ctx.attrs.sysroot,
            version = ctx.attrs.version,
            wasm_ld = _resolve_tool(ctx.attrs.wasm_ld_dep, ctx.attrs.wasm_ld),
        ),
    ]

_blood_compiler = rule(
    impl = _blood_compiler_impl,
    attrs = {
        "blood": attrs.source(),
        "cc": attrs.string(default = _DEFAULT_CC_PATH),
        "cc_dep": _tool_dep_attr(_DEFAULT_CC_DEP),
        "runner_src": attrs.source(default = "@rules_blood//tools:runner.blood"),
        "std_store": attrs.list(attrs.source(), default = []),
        "sysroot": attrs.source(),
        "version": attrs.string(default = DEFAULT_BLOOD_VERSION),
        "wasm_ld": attrs.string(default = _DEFAULT_WASM_LD_PATH),
        "wasm_ld_dep": _tool_dep_attr(_DEFAULT_WASM_LD_DEP),
    },
)

def _blood_toolchain_impl(ctx):
    return [DefaultInfo(), ctx.attrs.compiler[BloodToolchainInfo]]

_blood_toolchain = rule(
    impl = _blood_toolchain_impl,
    attrs = {
        "compiler": attrs.exec_dep(providers = [BloodToolchainInfo]),
    },
    is_toolchain = True,
)

def _blood_runner_impl(ctx):
    runner = ctx.attrs._blood_toolchain[BloodToolchainInfo].runner
    return [
        DefaultInfo(default_outputs = [runner]),
        RunInfo(args = cmd_args(runner)),
    ]

blood_runner = rule(
    doc = "Exposes the compiled Blood runner binary bootstrapped by the active Blood toolchain.",
    impl = _blood_runner_impl,
    attrs = {
        "_blood_toolchain": blood_toolchain_dep(),
    },
)
