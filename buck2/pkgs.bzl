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

_COPY_SOURCES = """
set -eu
out=$(mkdir -p "$2" && cd "$2" && pwd)
cd "$1"
shift 2
find . -type f -name "*.blood" ! -name package.blood ! -name "*_tests.blood" "$@" |
  while IFS= read -r file; do
    mkdir -p "$out/$(dirname "$file")"
    cp "$file" "$out/$file"
  done
"""

def _package_sources_impl(ctx):
    archive = ctx.attrs.archive[DefaultInfo].default_outputs[0]
    out = ctx.actions.declare_output("sources", dir = True)
    nested = []
    for directory in ctx.attrs.nested:
        nested += ["!", "-path", "./{}/*".format(directory)]
    ctx.actions.run(
        cmd_args(
            "/bin/sh",
            "-c",
            _COPY_SOURCES,
            "sh",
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
        "archive": attrs.dep(),
        "directory": attrs.string(),
        "nested": attrs.list(attrs.string()),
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
