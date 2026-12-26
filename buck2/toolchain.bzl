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

"""Buck2 adapter for Blood compiler toolchains reusing `//starlark:toolchain.bzl`."""

load(
    "//starlark:toolchain.bzl",
    "BLOOD_VERSIONS",
    "COMPILER_RELPATH",
    "DEFAULT_BLOOD_REPO",
    "DEFAULT_BLOOD_VERSION",
    "SYSROOT_RELPATH",
    "resolve_toolchain_checksums",
    "toolchain_download_url",
    _BLOOD_PLATFORMS = "BLOOD_PLATFORMS",
)

BloodToolchainInfo = provider(
    doc = "Resolved Blood compiler toolchain artifacts for Buck2 actions.",
    fields = [
        "blood",
        "std_store",
        "sysroot",
        "version",
    ],
)

_OS_CONSTRAINTS = {
    "linux": "prelude//os/constraints:linux",
    "macos": "prelude//os/constraints:macos",
}

_CPU_CONSTRAINTS = {
    "x86_64": "prelude//cpu/constraints:x86_64",
    "arm64": "prelude//cpu/constraints:arm64",
}

BLOOD_PLATFORMS = {
    platform: [
        _OS_CONSTRAINTS[meta["os"]],
        _CPU_CONSTRAINTS[meta["cpu"]],
    ]
    for platform, meta in _BLOOD_PLATFORMS.items()
}

def _blood_toolchain_impl(ctx):
    return [
        DefaultInfo(),
        BloodToolchainInfo(
            blood = ctx.attrs.blood,
            std_store = ctx.attrs.std_store,
            sysroot = ctx.attrs.sysroot,
            version = ctx.attrs.version,
        ),
    ]

blood_toolchain = rule(
    impl = _blood_toolchain_impl,
    attrs = {
        "blood": attrs.source(),
        "std_store": attrs.list(attrs.source(), default = []),
        "sysroot": attrs.source(),
        "version": attrs.string(default = DEFAULT_BLOOD_VERSION),
    },
    is_toolchain_rule = True,
)

def blood_toolchain_download(
        name,
        platform,
        version = DEFAULT_BLOOD_VERSION,
        repo = DEFAULT_BLOOD_REPO,
        visibility = ["PUBLIC"]):
    """Declares a downloaded Blood release archive and `blood_toolchain` target in Buck2."""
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
