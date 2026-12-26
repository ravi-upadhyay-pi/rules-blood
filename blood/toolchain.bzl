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

"""Bazel adapter for Blood compiler toolchains and release repository rules."""

load(
    "//starlark:toolchain.bzl",
    "BLOOD_VERSIONS",
    "COMPILER_RELPATH",
    "DEFAULT_BLOOD_REPO",
    "SYSROOT_RELPATH",
    "toolchain_archive_name",
    "toolchain_download_url",
    "toolchain_repo_name",
    "toolchain_target_name",
    _BLOOD_PLATFORMS = "BLOOD_PLATFORMS",
)

BloodToolchainInfo = provider(
    doc = "Resolved Blood compiler toolchain artifacts.",
    fields = {
        "blood": "File: the `blood` compiler executable.",
        "files": "depset[File]: `blood` executable and bundled `std-store` files.",
        "sysroot": "File: `std-store/sysroot.k2` anchor file for locating `std-store`.",
        "version": "string: Blood toolchain version (e.g. `0.0.22`).",
    },
)

_OS_CONSTRAINTS = {
    "linux": "@platforms//os:linux",
    "macos": "@platforms//os:macos",
}

_CPU_CONSTRAINTS = {
    "x86_64": "@platforms//cpu:x86_64",
    "arm64": "@platforms//cpu:arm64",
}

# Re-exported for convenience; maps canonical platforms to Bazel constraint values.
BLOOD_PLATFORMS = {
    platform: [
        _OS_CONSTRAINTS[meta["os"]],
        _CPU_CONSTRAINTS[meta["cpu"]],
    ]
    for platform, meta in _BLOOD_PLATFORMS.items()
}

def _blood_toolchain_impl(ctx):
    all_files = depset(direct = [ctx.file.blood, ctx.file.sysroot] + ctx.files.std_store)
    return [
        platform_common.ToolchainInfo(
            bloodinfo = BloodToolchainInfo(
                blood = ctx.file.blood,
                sysroot = ctx.file.sysroot,
                files = all_files,
                version = ctx.attr.version,
            ),
        ),
    ]

blood_toolchain = rule(
    doc = "Defines a Blood compiler toolchain from an extracted release directory.",
    implementation = _blood_toolchain_impl,
    attrs = {
        "blood": attr.label(
            allow_single_file = True,
            executable = True,
            cfg = "exec",
            mandatory = True,
        ),
        "std_store": attr.label_list(
            allow_files = True,
            mandatory = True,
        ),
        "sysroot": attr.label(
            allow_single_file = True,
            mandatory = True,
        ),
        "version": attr.string(mandatory = True),
    },
)

def _blood_toolchain_repo_impl(rctx):
    version = rctx.attr.version
    platform = rctx.attr.platform
    archive = toolchain_archive_name(version, platform)
    url = toolchain_download_url(version, platform, repo = rctx.attr.repo)

    rctx.download(
        url = url,
        output = archive,
        sha256 = rctx.attr.sha256,
    )
    # Use system tar rather than repository_ctx.extract so pax nanosecond mtimes
    # inside std-store/ are preserved (expected by the Blood toolchain).
    res = rctx.execute(["tar", "-xzf", archive])
    if res.return_code != 0:
        fail("Failed to extract {}: {}".format(archive, res.stderr))
    rctx.delete(archive)

    rctx.file(
        "BUILD.bazel",
        content = """\
load("@rules_blood//blood:toolchain.bzl", "blood_toolchain")

package(default_visibility = ["//visibility:public"])

filegroup(
    name = "std_store",
    srcs = glob(["std-store/**"]),
)

blood_toolchain(
    name = "toolchain_impl",
    blood = "{compiler}",
    std_store = [":std_store"],
    sysroot = "{sysroot}",
    version = "{version}",
)
""".format(
            compiler = COMPILER_RELPATH,
            sysroot = SYSROOT_RELPATH,
            version = version,
        ),
    )

blood_toolchain_repo = repository_rule(
    doc = "Downloads and extracts a pinned Blood release archive.",
    implementation = _blood_toolchain_repo_impl,
    attrs = {
        "platform": attr.string(mandatory = True),
        "repo": attr.string(default = DEFAULT_BLOOD_REPO),
        "sha256": attr.string(mandatory = True),
        "version": attr.string(mandatory = True),
    },
)

def _blood_toolchains_hub_impl(rctx):
    version = rctx.attr.version
    blocks = ['package(default_visibility = ["//visibility:public"])\n']
    for platform, constraints in BLOOD_PLATFORMS.items():
        target = "@{}//:toolchain_impl".format(toolchain_repo_name(version, platform))
        blocks.append("""\
toolchain(
    name = "{name}",
    exec_compatible_with = {constraints},
    toolchain = "{target}",
    toolchain_type = "@rules_blood//blood:toolchain_type",
)
""".format(
            name = toolchain_target_name(platform),
            constraints = repr(constraints),
            target = target,
        ))
    rctx.file("BUILD.bazel", content = "\n".join(blocks))

blood_toolchains_hub = repository_rule(
    doc = "Generates toolchain() registrations pointing at per-platform Blood repos.",
    implementation = _blood_toolchains_hub_impl,
    attrs = {
        "version": attr.string(mandatory = True),
    },
)
