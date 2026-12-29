"""Buck2 targets for Blood's first-party packages, from the `//starlark:pkgs.bzl` catalog."""

load(
    "//starlark:pkgs.bzl",
    "FIRST_PARTY_PACKAGES",
    "pkgs_download_url",
    "pkgs_strip_prefix",
    "resolve_pkgs_sha256",
)
load("//starlark:toolchain.bzl", "DEFAULT_BLOOD_REPO", "DEFAULT_BLOOD_VERSION")
load(":defs.bzl", "blood_library")

def _package_sources_impl(ctx):
    archive = ctx.attrs.archive[DefaultInfo].default_outputs[0]
    out = ctx.actions.declare_output("sources", dir = True)
    nested = []
    for directory in ctx.attrs.nested:
        nested += ["!", "-path", "./{}/*".format(directory)]
    ctx.actions.run(
        cmd_args(
            ctx.attrs._copy_sources,
            cmd_args(archive, format = "{}/" + ctx.attrs.directory),
            out.as_output(),
            nested,
        ),
        category = "blood_package_sources",
    )
    return [DefaultInfo(default_output = out)]

_package_sources = rule(
    impl = _package_sources_impl,
    attrs = {
        # The sources are the same for programs and build tools, so both share one download.
        "archive": attrs.exec_dep(),
        "directory": attrs.string(),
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

    The source archive is downloaded once, when a target first needs a package.
    """
    native.http_archive(
        name = name,
        urls = [pkgs_download_url(version, repo = repo)],
        sha256 = resolve_pkgs_sha256(version),
        strip_prefix = pkgs_strip_prefix(version),
    )
    for package, meta in FIRST_PARTY_PACKAGES.items():
        _package_sources(
            name = package + "_sources",
            archive = ":" + name,
            directory = meta["dir"],
            nested = meta["nested"],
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
