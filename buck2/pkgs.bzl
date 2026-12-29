"""Buck2 targets for Blood's first-party packages and the `bproto` generator, from the `//starlark:pkgs.bzl` catalog."""

load(
    "//starlark:pkgs.bzl",
    "FIRST_PARTY_PACKAGES",
    "bproto_strip_prefix",
    "pkgs_download_url",
    "pkgs_strip_prefix",
    "resolve_pkgs_sha256",
)
load("//starlark:toolchain.bzl", "DEFAULT_BLOOD_REPO", "DEFAULT_BLOOD_VERSION")
load(":defs.bzl", "blood_binary", "blood_library")

def _extract_subdir_impl(ctx):
    archive = ctx.attrs.archive[DefaultInfo].default_outputs[0]
    out = ctx.actions.declare_output("extracted", dir = True)
    ctx.actions.run(
        cmd_args(
            ctx.attrs._extract_sources,
            archive,
            ctx.attrs.subdir,
            str(len(ctx.attrs.subdir.split("/"))),
            out.as_output(),
        ),
        category = "blood_extract_sources",
    )
    return [DefaultInfo(default_output = out)]

_extract_subdir = rule(
    impl = _extract_subdir_impl,
    attrs = {
        "archive": attrs.exec_dep(),
        "subdir": attrs.string(),
        "_extract_sources": attrs.source(default = "//tools:extract_sources.sh"),
    },
)

def _package_sources_impl(ctx):
    archive = ctx.attrs.archive[DefaultInfo].default_outputs[0]
    out = ctx.actions.declare_output("sources", dir = True)
    excluded = []
    for path in ["{}/*".format(directory) for directory in ctx.attrs.nested] + ctx.attrs.exclude:
        excluded += ["!", "-path", "./" + path]
    ctx.actions.run(
        cmd_args(
            ctx.attrs._copy_sources,
            cmd_args(archive, format = "{}/" + ctx.attrs.directory),
            out.as_output(),
            excluded,
        ),
        category = "blood_package_sources",
    )
    return [DefaultInfo(default_output = out)]

_package_sources = rule(
    impl = _package_sources_impl,
    attrs = {
        # The sources are the same for programs and build tools, so both share one download and extraction.
        "archive": attrs.exec_dep(),
        "directory": attrs.string(),
        "exclude": attrs.list(attrs.string(), default = []),
        "nested": attrs.list(attrs.string()),
        "_copy_sources": attrs.source(default = "//tools:copy_sources.sh"),
    },
)

def blood_packages_download(
        name,
        version = DEFAULT_BLOOD_VERSION,
        repo = DEFAULT_BLOOD_REPO,
        visibility = ["PUBLIC"]):
    """Declares one `blood_library` per first-party package (`:math`, `:noise`, ...).

    Downloads the source archive once and extracts `pkg/` lazily when a package is needed.
    """
    archive_name = name + "_archive"
    native.http_file(
        name = archive_name,
        urls = [pkgs_download_url(version, repo = repo)],
        sha256 = resolve_pkgs_sha256(version),
        out = "blood-{}.tar.gz".format(version),
    )
    _extract_subdir(
        name = name,
        archive = ":" + archive_name,
        subdir = pkgs_strip_prefix(version),
    )
    for package, meta in FIRST_PARTY_PACKAGES.items():
        _package_sources(
            name = package + "_sources",
            archive = ":" + name,
            directory = meta["dir"],
            nested = meta["nested"],
            exclude = meta["exclude"],
        )
        blood_library(
            name = package,
            package_name = meta["package_name"] or package,
            srcs = [":" + package + "_sources"],
            caps = meta["caps"],
            ffi_symbols = meta["ffi_symbols"],
            deps = [":" + dep for dep in meta["deps"]],
            check = False,
            visibility = visibility,
        )

def bproto_download(
        name,
        archive = ":blood_packages_archive",
        version = DEFAULT_BLOOD_VERSION,
        visibility = ["PUBLIC"]):
    """Declares `bproto`, Blood's code generator for `.proto` files.

    Call it in the same package as `blood_packages_download`, whose download and library targets it shares.
    """
    _extract_subdir(
        name = name + "_dir",
        archive = archive,
        subdir = bproto_strip_prefix(version),
    )
    _package_sources(
        name = name + "_sources",
        archive = ":" + name + "_dir",
        directory = ".",
        nested = ["generated", "testdata"],
    )
    blood_binary(
        name = name,
        package_name = "bproto",
        srcs = [":" + name + "_sources"],
        entry = "bproto.main",
        caps = ["Env", "Fs", "Stdio"],
        release = True,
        deps = [
            ":proto",
            ":proto_gen",
        ],
        visibility = visibility,
    )
