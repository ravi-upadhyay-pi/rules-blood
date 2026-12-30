"""Pure-Starlark catalog of Blood's first-party systems, networking, testing, UI, graphics, math, and media packages."""

load(":toolchain.bzl", "DEFAULT_BLOOD_REPO")

BLOOD_PKGS_SHA256 = {
    "0.0.22": "ea5e116076cce0174282de8d9c7b2ba24ef6f4e2511085ef8c5291ae9c4f0fcb",
}

UI_WEB_JS_GLOB = "ui/web/js/*.js"
UI_LINUX_SHADER = "ui/linux/shaders.wgsl.inc"

def _pkg(dir, deps = None, caps = None, nested = None, exclude = None, package_name = "", ffi_symbols = None):
    return {
        "dir": dir,
        "deps": deps or [],
        "caps": caps or [],
        "nested": nested or [],
        "exclude": exclude or [],
        "package_name": package_name,
        "ffi_symbols": ffi_symbols or [],
    }

# Mirrors `deps`, `caps`, and `ffi.symbols` from each upstream `package.blood`. `nested` lists subdirectories, and
# `exclude` lists single files, that are not part of the package.
FIRST_PARTY_PACKAGES = {
    "abi": _pkg("abi", nested = ["export_tests"]),
    "audio": _pkg("audio", caps = ["Fs"], nested = ["sfx", "tests"]),
    "audio_sfx": _pkg("audio/sfx", deps = ["audio"], caps = ["Fs"], package_name = "audio.sfx"),
    "bsqlite": _pkg("bsqlite", caps = ["Clock", "Fs", "Stdio"], nested = ["cabi", "compat", "oracle"]),
    "color": _pkg("color"),
    "grpc": _pkg(
        "grpc",
        deps = ["http", "proto"],
        caps = ["Clock", "Fs", "Net", "Process", "Random", "Scheduler"],
    ),
    "http": _pkg(
        "http",
        deps = ["schedule", "tls", "tls_io"],
        caps = ["Clock", "Fs", "Net", "Process", "Random", "Scheduler"],
        nested = ["h3", "refusals", "tls"],
    ),
    "image": _pkg("image", nested = ["cabi", "fixtures"]),
    "lz4": _pkg("lz4"),
    "materials": _pkg("materials", deps = ["noise"]),
    "math": _pkg("math", nested = ["tex"]),
    "motion": _pkg("motion"),
    "noise": _pkg("noise"),
    "proto": _pkg("proto", nested = ["gen"]),
    "proto_gen": _pkg("proto/gen", deps = ["proto"], package_name = "proto.gen"),
    "schedule": _pkg("schedule", caps = ["Clock"]),
    "shader": _pkg("shader", deps = ["color"]),
    "svg": _pkg("svg", deps = ["color", "xml"]),
    "timeline": _pkg("timeline"),
    "tls": _pkg("tls", caps = ["Fs"], nested = ["io"]),
    "tls_io": _pkg("tls/io", deps = ["tls"], caps = ["Fs", "Net"], package_name = "tls.io"),
    "ui": _pkg(
        "ui",
        deps = ["abi", "ui_authority", "ui_doc", "ui_handoff", "ui_render_plan", "ui_tokens"],
        ffi_symbols = ["blood_ui_*", "blood_mac_*", "blood_linux_*"],
        nested = [
            "android",
            "app",
            "authority",
            "desktop",
            "doc",
            "examples",
            "handoff",
            "inbox",
            "render_plan",
            "terminal",
            "tokens",
            "web",
        ],
    ),
    "ui_authority": _pkg("ui/authority", package_name = "ui.authority"),
    "ui_doc": _pkg("ui/doc", package_name = "ui.doc"),
    "ui_handoff": _pkg("ui/handoff", package_name = "ui.handoff"),
    "ui_render_plan": _pkg("ui/render_plan", package_name = "ui.render_plan"),
    "ui_tokens": _pkg("ui/tokens", package_name = "ui.tokens"),
    "ui_web": _pkg("ui/web", deps = ["abi", "ui"], package_name = "ui.web"),
    "verify": _pkg("verify", exclude = ["verify_walks.blood"]),
    "xml": _pkg("xml"),
}

def resolve_pkgs_sha256(version):
    """Returns the source archive SHA-256 for `version`, or fails if unknown."""
    sha256 = BLOOD_PKGS_SHA256.get(version)
    if not sha256:
        fail("Unsupported Blood packages version {!r}; known versions: {}".format(
            version,
            sorted(BLOOD_PKGS_SHA256.keys()),
        ))
    return sha256

def pkgs_download_url(version, repo = DEFAULT_BLOOD_REPO):
    """Returns the GitHub source archive URL containing Blood's first-party packages."""
    return "https://github.com/{}/archive/refs/tags/v{}.tar.gz".format(repo, version)

def pkgs_strip_prefix(version):
    """Returns the archive prefix pointing directly at `pkg/`."""
    return "blood-{}/pkg".format(version)

def bproto_strip_prefix(version):
    """Returns the archive prefix pointing directly at the `bproto` generator sources."""
    return "blood-{}/apps/bproto".format(version)

def package_exclude_globs(pkg):
    """Returns glob exclusion patterns for manifests, tests, nested subpackages, and excluded files."""
    pkg_dir = pkg["dir"]
    return [
        pkg_dir + "/**/package.blood",
        pkg_dir + "/**/*_tests.blood",
    ] + ["{}/{}/**".format(pkg_dir, sub) for sub in pkg["nested"]] + ["{}/{}".format(pkg_dir, file) for file in pkg["exclude"]]
