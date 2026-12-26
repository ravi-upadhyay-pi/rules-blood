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

"""Bzlmod module extension for the Blood toolchain and first-party `@blood_pkgs` libraries."""

load("//starlark:pkgs.bzl", "resolve_pkgs_sha256")
load(
    "//starlark:toolchain.bzl",
    "BLOOD_PLATFORMS",
    "DEFAULT_BLOOD_VERSION",
    "resolve_toolchain_checksums",
    "toolchain_repo_name",
)
load(":pkgs.bzl", "blood_pkgs_repo")
load(":toolchain.bzl", "blood_toolchain_repo", "blood_toolchains_hub")

_toolchain_tag = tag_class(
    attrs = {
        "version": attr.string(default = DEFAULT_BLOOD_VERSION),
    },
)

def _blood_extension_impl(mctx):
    root_version = None
    dep_version = None
    for mod in mctx.modules:
        for tag in mod.tags.toolchain:
            if mod.is_root:
                root_version = tag.version
            elif dep_version == None:
                dep_version = tag.version
    version = root_version or dep_version or DEFAULT_BLOOD_VERSION

    checksums = resolve_toolchain_checksums(version)
    for platform in BLOOD_PLATFORMS:
        blood_toolchain_repo(
            name = toolchain_repo_name(version, platform),
            platform = platform,
            sha256 = checksums[platform],
            version = version,
        )

    blood_toolchains_hub(
        name = "blood_toolchains",
        version = version,
    )

    # Fetched only when a build references `@blood_pkgs`.
    blood_pkgs_repo(
        name = "blood_pkgs",
        sha256 = resolve_pkgs_sha256(version),
        version = version,
    )

blood = module_extension(
    implementation = _blood_extension_impl,
    tag_classes = {
        "toolchain": _toolchain_tag,
    },
)
