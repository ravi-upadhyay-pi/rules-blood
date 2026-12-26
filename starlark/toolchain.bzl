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

"""Pure-Starlark Blood toolchain metadata, release URLs, and platform definitions."""

DEFAULT_BLOOD_VERSION = "0.0.22"
DEFAULT_BLOOD_REPO = "anomalyco/blood"
COMPILER_RELPATH = "blood"
SYSROOT_RELPATH = "std-store/sysroot.k2"

BLOOD_VERSIONS = {
    "0.0.22": {
        "linux-x86_64": "f2189452575967f00d754e8a9c67dc6a915f9d8e8110b65514dcf52547e20b7b",
        "linux-arm64": "2a40114ff137097ea3910351f8859762712af567d5d4387ccf92ed15071da468",
        "macos-arm64": "c25990eff1787df0a1be04a66173f5f46c32d0c9c90766ec3b28a70d6f17d5c4",
    },
}

# Build-system-neutral OS and CPU identifiers mapped by each adapter.
BLOOD_PLATFORMS = {
    "linux-x86_64": {"os": "linux", "cpu": "x86_64"},
    "linux-arm64": {"os": "linux", "cpu": "arm64"},
    "macos-arm64": {"os": "macos", "cpu": "arm64"},
}

def resolve_toolchain_checksums(version):
    """Returns per-platform SHA-256 checksums for `version`, or fails if unknown."""
    checksums = BLOOD_VERSIONS.get(version)
    if not checksums:
        fail("Unsupported Blood version {!r}; known versions: {}".format(
            version,
            sorted(BLOOD_VERSIONS.keys()),
        ))
    return checksums

def toolchain_archive_name(version, platform):
    """Returns the release tarball filename for `version` and `platform`."""
    return "blood-{}-{}.tar.gz".format(version, platform)

def toolchain_download_url(version, platform, repo = DEFAULT_BLOOD_REPO):
    """Returns the GitHub release download URL for a Blood toolchain archive."""
    return "https://github.com/{}/releases/download/v{}/{}".format(
        repo,
        version,
        toolchain_archive_name(version, platform),
    )

def toolchain_repo_name(version, platform):
    """Returns the canonical repository name for a pinned Blood toolchain."""
    return "blood_{}_{}".format(version.replace(".", "_"), platform.replace("-", "_"))

def toolchain_target_name(platform):
    """Returns the canonical toolchain registration target name for `platform`."""
    return "blood_{}_toolchain".format(platform.replace("-", "_"))
