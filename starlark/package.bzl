"""Pure-Starlark Blood package/workspace manifest rendering and staging logic."""

def _quote_list(items):
    return "[" + ", ".join(['"{}"'.format(item) for item in items]) + "]"

# Every capability that `package.blood` accepts in Blood 0.0.22.
VALID_CAPS = ["Clock", "Db", "Env", "Fs", "Net", "Process", "Random", "Scheduler", "Stdio", "Tty"]

def _cap_list(caps):
    for cap in caps:
        if cap not in VALID_CAPS:
            fail("Unknown Blood capability {!r}; expected one of: {}".format(cap, ", ".join(VALID_CAPS)))
    return "[" + ", ".join(["." + cap for cap in caps]) + "]"

def render_package_blood(
        pkg_name,
        entry = "",
        deps = None,
        caps = None,
        allow_ffi = False,
        ffi_symbols = None,
        ld_flags = None):
    """Renders a `package.blood` manifest from build-system-neutral metadata.

    Args:
      pkg_name: Blood package namespace name.
      entry: Optional entry point symbol (empty for libraries).
      deps: List of values with fields `pkg_name`, `caps`, and `allow_ffi`.
      caps: Names from `VALID_CAPS` that the package may use, without a leading dot
        (e.g. `["Fs"]`). Omitting them or passing `[]` allows none.
      allow_ffi: Whether the package enables FFI.
      ffi_symbols: C symbols imported or exported via FFI.
      ld_flags: Linker flags passed under `ffi.common.Link`.
    """
    lines = [
        "Package {",
        '    name: "{}"'.format(pkg_name),
    ]
    if entry:
        lines.append('    entry: "{}"'.format(entry))
    # Blood does not restrict a package that leaves out `caps`, so always write it.
    lines.append("    caps: {}".format(_cap_list(caps or [])))
    if deps:
        lines.append("    deps: [")
        for dep in deps:
            parts = [
                'name: "{}"'.format(dep.pkg_name),
                'source: .Path {{ path: "../{}" }}'.format(dep.pkg_name),
                "caps: {}".format(_cap_list(dep.caps)),
            ]
            if dep.allow_ffi:
                parts.append("allow_ffi: true")
            lines.append("        Dep { " + ", ".join(parts) + " }")
        lines.append("    ]")
    if allow_ffi or ffi_symbols or ld_flags:
        lines.append("    ffi: Ffi {")
        if ffi_symbols:
            lines.append("        symbols: {}".format(_quote_list(ffi_symbols)))
        if ld_flags:
            lines.append("        common: Link {{ ld_flags: {} }}".format(_quote_list(ld_flags)))
        lines.append("    }")
    lines.append("}")
    return "\n".join(lines) + "\n"

def render_workspace_blood(member_names, grants = None):
    """Renders a `workspace.blood` manifest for staged packages and grants."""
    lines = [
        "Workspace {",
        "    members: {}".format(_quote_list(member_names)),
    ]
    if grants:
        lines.append("    grants: [")
        for grant in grants:
            lines.append("        " + grant)
        lines.append("    ]")
    lines.append("}")
    return "\n".join(lines) + "\n"

def dedupe_packages(packages):
    """Returns `packages` without repeats, failing if two targets share a `pkg_name`.

    Each package has fields `pkg_name` and `label` (string target identifier).
    """
    by_name = {}
    for pkg in packages:
        other = by_name.setdefault(pkg.pkg_name, pkg)
        if other.label != pkg.label:
            fail("Duplicate Blood package name {!r} from {} and {}".format(pkg.pkg_name, other.label, pkg.label))
    return by_name.values()

def relative_path(path, directory):
    """Returns `path` relative to `directory`, or None when `path` is outside it."""
    if not directory:
        return None if path.startswith("../") else path
    prefix = directory + "/"
    if path.startswith(prefix):
        return path[len(prefix):]
    return None

def stage_files(workspace, packages, data = None):
    """Lays out a Blood workspace, as a dict of workspace-relative path to file.

    Args:
      workspace: The generated `workspace.blood` file.
      packages: List of values with fields `pkg_name`, `manifest` (file), and
        `srcs` (list of `(file, package-relative path)` tuples).
      data: Optional list of `(file, workspace-relative path)` tuples staged at
        the workspace root (for example, test fixtures and data directories).
    """
    staged = {"workspace.blood": workspace}
    for pkg in packages:
        for file, path in [(pkg.manifest, "package.blood")] + list(pkg.srcs):
            path = "{}/{}".format(pkg.pkg_name, path)
            if path in staged:
                fail("Both {} and {} would be staged at {}".format(staged[path], file, path))
            staged[path] = file
    for file, path in list(data or []):
        if path in staged:
            fail("Both {} and {} would be staged at {}".format(staged[path], file, path))
        staged[path] = file
    return staged
