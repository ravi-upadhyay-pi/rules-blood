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

"""Bazel repository rule exposing Blood's first-party packages as `blood_library` targets."""

load(
    "//starlark:pkgs.bzl",
    "BLOOD_PKGS_SHA256",
    "FIRST_PARTY_PACKAGES",
    "UI_LINUX_SHADER",
    "UI_WEB_JS_GLOB",
    "package_exclude_globs",
    "pkgs_download_url",
    "pkgs_strip_prefix",
)
load("//starlark:toolchain.bzl", "DEFAULT_BLOOD_REPO")

_HEADER = """\
load("@rules_blood//blood:defs.bzl", "blood_library")

package(default_visibility = ["//visibility:public"])

# Browser host for `:ui_web`: ES modules plus the WGSL shader they fetch.
exports_files(glob(["{ui_web_js}"]) + ["{ui_shader}"])
""".format(
    ui_web_js = UI_WEB_JS_GLOB,
    ui_shader = UI_LINUX_SHADER,
)

_LIB = """
blood_library(
    name = "{name}",
    package_name = "{package_name}",
    srcs = glob(
        ["{dir}/**/*.blood"],
        exclude = {exclude},
    ),
    caps = {caps},
    check = False,
    ffi_symbols = {ffi_symbols},
    deps = {deps},
)
"""

def _blood_pkgs_repo_impl(rctx):
    version = rctx.attr.version
    rctx.download_and_extract(
        url = pkgs_download_url(version, repo = rctx.attr.repo),
        sha256 = rctx.attr.sha256,
        stripPrefix = pkgs_strip_prefix(version),
    )

    blocks = [_HEADER]
    for name, pkg in FIRST_PARTY_PACKAGES.items():
        blocks.append(_LIB.format(
            name = name,
            package_name = pkg["package_name"] or name,
            dir = pkg["dir"],
            exclude = repr(package_exclude_globs(pkg)),
            caps = repr(pkg["caps"]),
            ffi_symbols = repr(pkg["ffi_symbols"]),
            deps = repr([":" + dep for dep in pkg["deps"]]),
        ))
    rctx.file("BUILD.bazel", content = "".join(blocks))

blood_pkgs_repo = repository_rule(
    doc = "Downloads the Blood source archive and declares `blood_library` targets for first-party packages.",
    implementation = _blood_pkgs_repo_impl,
    attrs = {
        "repo": attr.string(default = DEFAULT_BLOOD_REPO),
        "sha256": attr.string(mandatory = True),
        "version": attr.string(mandatory = True),
    },
)
