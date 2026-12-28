"""Buck2 adapter for Blood compiler toolchains reusing `//starlark:toolchain.bzl`."""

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
    "runner_bootstrap_args",
    "toolchain_download_url",
)

BloodToolchainInfo = provider(
    doc = "Resolved Blood compiler toolchain artifacts, compiled runner, and optional C/WASM tool bindings.",
    fields = [
        "blood",
        "cc",
        "runner",
        "std_store",
        "sysroot",
        "version",
        "wasm_ld",
    ],
)

def _check_cell_name(setting, label):
    """Fails if `label` has no cell name. Buck2 would look it up in this repository, not in the project that set it."""
    if label.find("//") < 1:
        fail("`[blood] {}` must start with a cell name, as in `root//path/to:target`, but it is `{}`".format(setting, label))

def _parse_tool_config(setting):
    """Reads a `[blood]` config value as `(target_dep, path_str)`.
    Values containing `//` or starting with `:` are Buck2 executable targets and must start with a cell name
    (for example `third_party//zig:wasm_ld`). Any other value is a filesystem path or command name.
    """
    raw = read_root_config("blood", setting, "")
    if "//" in raw or raw.startswith(":"):
        _check_cell_name(setting, raw)
        return raw, ""
    return None, raw

_DEFAULT_CC_DEP, _DEFAULT_CC_PATH = _parse_tool_config("cc")
_DEFAULT_WASM_LD_DEP, _DEFAULT_WASM_LD_PATH = _parse_tool_config("wasm_ld")

def toolchain_env(toolchain, include_wasm_ld = False):
    """Builds the tool environment dictionary for Buck2 actions and tests.

    Keeping `BLOOD_WASM_LD` opt-in ensures native builds, tests, and lint targets
    do not materialize or download a WebAssembly linker toolchain.
    """
    env = {}
    if toolchain.cc != None:
        env["BLOOD_CC"] = cmd_args(toolchain.cc)
    if include_wasm_ld and toolchain.wasm_ld != None:
        env["BLOOD_WASM_LD"] = cmd_args(toolchain.wasm_ld)
    return env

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

def _blood_compiler_impl(ctx):
    cc = _resolve_tool(ctx.attrs.cc_dep, ctx.attrs.cc)
    manifest = ctx.actions.write(
        "_{}/package.blood".format(ctx.label.name),
        render_package_blood(RUNNER_PACKAGE_NAME, entry = RUNNER_ENTRY, caps = RUNNER_CAPS),
    )
    runner = ctx.actions.declare_output("_{}/blood-runner".format(ctx.label.name))
    ctx.actions.run(
        cmd_args(
            ctx.attrs.bootstrap_script,
            runner_bootstrap_args(
                ctx.attrs.blood,
                ctx.attrs.sysroot,
                manifest,
                ctx.attrs.runner_src,
                runner.as_output(),
            ),
            hidden = ctx.attrs.std_store,
        ),
        category = "blood_bootstrap_runner",
        env = {"BLOOD_CC": cmd_args(cc)} if cc != None else {},
    )
    return [
        DefaultInfo(),
        BloodToolchainInfo(
            blood = ctx.attrs.blood,
            cc = cc,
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
        "bootstrap_script": attrs.source(default = "//tools:bootstrap_runner.sh"),
        "cc": attrs.string(default = _DEFAULT_CC_PATH),
        "cc_dep": _tool_dep_attr(_DEFAULT_CC_DEP),
        "runner_src": attrs.source(default = "//tools:runner.blood"),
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
        # Buck2 configures an `exec_dep` for the machine that runs the build. Programs and build tools then share one
        # compiler download and one compiled runner.
        "compiler": attrs.exec_dep(providers = [BloodToolchainInfo]),
    },
    is_toolchain_rule = True,
)

def blood_toolchain(name, visibility = [], **kwargs):
    """Declares a Blood compiler with its compiled runner and optional explicit `cc` and `wasm_ld` paths or Buck2 executable targets."""
    _blood_compiler(
        name = name + "_compiler",
        **kwargs
    )
    _blood_toolchain(
        name = name,
        compiler = ":" + name + "_compiler",
        visibility = visibility,
    )

def blood_toolchain_dep():
    """Returns the Blood toolchain dependency attribute for Buck2 rules.

    Defaults to this cell's internal `//buck2:blood` release toolchain so downstream
    workspaces need no `toolchains/BUCK`. Set `[blood] toolchain = <cell>//<pkg>:<target>`
    in the root `.buckconfig` to point at a custom or local `blood_toolchain`.
    """
    configured = read_root_config("blood", "toolchain", "")
    if configured:
        _check_cell_name("toolchain", configured)
    return attrs.toolchain_dep(
        default = configured or "//buck2:blood",
        providers = [BloodToolchainInfo],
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

def _host_platform():
    host = host_info()
    os = "linux" if host.os.is_linux else "macos" if host.os.is_macos else "unknown"
    cpu = "x86_64" if host.arch.is_x86_64 else "arm64" if host.arch.is_aarch64 else "unknown"
    return "{}-{}".format(os, cpu)

def blood_toolchain_download(
        name,
        platform = None,
        version = DEFAULT_BLOOD_VERSION,
        repo = DEFAULT_BLOOD_REPO,
        visibility = ["PUBLIC"]):
    """Declares a `blood_toolchain` from a Blood release, by default the one for this machine."""
    platform = platform or _host_platform()
    checksums = resolve_toolchain_checksums(version)
    if platform not in checksums:
        fail("Unsupported Blood platform {!r}; known platforms: {}".format(
            platform,
            sorted(checksums.keys()),
        ))
    archive_target = name + "_archive"
    native.http_archive(
        name = archive_target,
        urls = [toolchain_download_url(version, platform, repo = repo)],
        sha256 = checksums[platform],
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
