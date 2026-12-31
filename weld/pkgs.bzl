"""Weld targets for Blood's first-party packages and the `bproto` generator, from `//starlark:pkgs.bzl`."""

load(
    "//starlark:pkgs.bzl",
    "FIRST_PARTY_PACKAGES",
    "pkgs_download_url",
    "resolve_pkgs_sha256",
)
load("//starlark:toolchain.bzl", "DEFAULT_BLOOD_REPO", "DEFAULT_BLOOD_VERSION")
load(":defs.bzl", "blood_binary", "blood_library")

def blood_packages_download(
        name,
        version = DEFAULT_BLOOD_VERSION,
        repo = DEFAULT_BLOOD_REPO,
        visibility = ["PUBLIC"]):
    """Declares one `blood_library` per first-party package (`:math`, `:noise`, ...).

    Downloads the source archive once and filters each package directory lazily via `filtered_dir`.
    """
    archive_name = name + "_archive"
    native.http_archive(
        name = archive_name,
        urls = [pkgs_download_url(version, repo = repo)],
        sha256 = resolve_pkgs_sha256(version),
        strip_prefix = "blood-{}".format(version),
        sub_targets = [
            "pkg",
            "apps/bproto",
        ],
    )
    for package, meta in FIRST_PARTY_PACKAGES.items():
        _package_sources(
            name = package + "_sources",
            src_dir = ":{}[pkg]".format(archive_name),
            subdir = meta["dir"],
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
        visibility = ["PUBLIC"]):
    """Declares `bproto`, Blood's code generator for `.proto` files.

    Call it in the same package as `blood_packages_download`, whose archive and library targets it shares.
    """
    _package_sources(
        name = name + "_sources",
        src_dir = archive + "[apps/bproto]",
        subdir = "",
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

def _package_sources_impl(ctx):
    src_dir = ctx.attrs.src_dir[DefaultInfo].default_outputs[0]
    out = ctx.actions.declare_output("sources", dir = True)
    excluded = [
        "**/package.blood",
        "**/*_tests.blood",
    ] + ["{}/**".format(directory) for directory in ctx.attrs.nested] + ctx.attrs.exclude
    ctx.actions.filtered_dir(
        out,
        src_dir,
        subdir = ctx.attrs.subdir,
        include = ["**/*.blood"],
        exclude = excluded,
    )
    return [DefaultInfo(default_output = out)]

_package_sources = rule(
    impl = _package_sources_impl,
    attrs = {
        "exclude": attrs.list(attrs.string(), default = []),
        "nested": attrs.list(attrs.string(), default = []),
        "src_dir": attrs.exec_dep(providers = [DefaultInfo]),
        "subdir": attrs.string(default = ""),
    },
)
