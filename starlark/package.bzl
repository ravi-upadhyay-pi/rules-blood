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

"""Pure-Starlark Blood package/workspace manifest rendering and staging logic."""

def _quote_list(items):
    return "[" + ", ".join(['"{}"'.format(item) for item in items]) + "]"

def _cap_list(caps):
    return "[" + ", ".join(["." + cap.lstrip(".") for cap in caps]) + "]"

def render_package_blood(
        pkg_name,
        entry = "",
        dep_specs = None,
        caps = None,
        allow_ffi = False,
        ffi_symbols = None,
        ld_flags = None):
    """Renders a `package.blood` manifest from build-system-neutral metadata.

    Args:
      pkg_name: Blood package namespace name.
      entry: Optional entry point symbol (empty for libraries).
      dep_specs: List of dicts with keys `pkg_name`, `caps`, and `allow_ffi`.
      caps: Optional capability names without leading dot (e.g. `["Fs"]`).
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
    if caps:
        lines.append("    caps: {}".format(_cap_list(caps)))
    if dep_specs:
        lines.append("    deps: [")
        for dep in dep_specs:
            parts = [
                'name: "{}"'.format(dep["pkg_name"]),
                'source: .Path {{ path: "../{}" }}'.format(dep["pkg_name"]),
            ]
            if dep.get("caps"):
                parts.append("caps: {}".format(_cap_list(dep["caps"])))
            if dep.get("allow_ffi"):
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
    """Deduplicates transitive package records by `pkg_name`, failing on conflicts.

    Each element of `packages` must be a dict containing at least `pkg_name`
    and `label` (string target identifier).
    """
    seen = {}
    ordered = []
    for pkg in packages:
        name = pkg["pkg_name"]
        prev = seen.get(name)
        if prev != None:
            if prev["label"] != pkg["label"]:
                fail("Duplicate Blood package name {!r} from {} and {}".format(
                    name,
                    prev["label"],
                    pkg["label"],
                ))
            continue
        seen[name] = pkg
        ordered.append(pkg)
    return ordered

def relative_path(path, directory):
    """Returns `path` relative to `directory`, or None when `path` is outside it."""
    if not directory:
        return None if path.startswith("../") else path
    prefix = directory + "/"
    if path.startswith(prefix):
        return path[len(prefix):]
    return None

def render_stage_spec(workspace_path, staged_packages):
    """Renders the tab-separated staging manifest consumed by `tools/runner.sh`.

    Args:
      workspace_path: Path to the generated `workspace.blood` file.
      staged_packages: List of dicts with keys `pkg_name`, `manifest_path`, and
        `srcs` (list of `(src_path, rel_path)` tuples).
    """
    lines = ["{}\tworkspace.blood".format(workspace_path)]
    for pkg in staged_packages:
        name = pkg["pkg_name"]
        lines.append("{}\t{}/package.blood".format(pkg["manifest_path"], name))
        for src_path, rel_path in pkg["srcs"]:
            lines.append("{}\t{}/{}".format(src_path, name, rel_path))
    return "\n".join(lines) + "\n"
