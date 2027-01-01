"""Pure-Starlark parser and linker-flag helpers for Blood sharded IR manifests."""

SUPPORTED_IR_SCHEMA_PREFIX = "b2.seed.ir."

def parse_ir_manifest(text):
    """Parses a `b2.seed.ir.*` `MANIFEST.txt` into a plain dictionary.

    Unknown `key: value` header lines are ignored so newer Blood releases can
    add metadata without breaking older rules. Rejects unsafe relative paths,
    unsupported schemas, and manifests without any `.ll` shards.
    """
    schema = ""
    target = ""
    cc_path = ""
    cflags = []
    current_native_cflags = []
    shards = []
    native_sources = []
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line:
            continue
        if ":" in line:
            key, raw_val = line.split(":", 1)
            key = key.strip()
            val = raw_val.strip()
            if key == "schema":
                schema = val
            elif key == "target":
                target = val
            elif key == "cc-path":
                cc_path = val
            elif key == "cflags":
                cflags = val.split()
            elif key == "native-cflags":
                current_native_cflags = val.split()
            elif key == "native-src":
                parts = val.split()
                if not parts:
                    fail("Empty native-src entry in IR manifest")
                _validate_relative_path(parts[0], "native source")
                native_sources.append({"path": parts[0], "cflags": list(current_native_cflags)})
            continue
        parts = line.split()
        if len(parts) < 3 or not parts[0].endswith(".ll"):
            fail("Invalid shard entry in IR manifest: {!r}".format(line))
        _validate_relative_path(parts[0], "IR shard")
        shards.append({
            "file": parts[0],
            "stem": _shard_stem(parts[0]),
            "sha256": parts[2],
        })
    if not schema.startswith(SUPPORTED_IR_SCHEMA_PREFIX):
        fail("Unsupported IR manifest schema {!r}; expected prefix {!r}".format(schema, SUPPORTED_IR_SCHEMA_PREFIX))
    if not shards:
        fail("IR manifest contains no .ll shards")
    return {
        "schema": schema,
        "target": target,
        "cc_path": cc_path,
        "cflags": cflags,
        "shards": shards,
        "native_sources": native_sources,
    }

def sharded_ir_link_flags(target, cflags):
    """Returns `{"pre": [...], "post": [...]}` linker flags for `target` and `cflags`."""
    macos_target = _extract_macos_target(cflags)
    target_lower = target.lower()
    if macos_target or "apple" in target_lower or "darwin" in target_lower:
        pre = ([macos_target] if macos_target else []) + ["-Wl,-dead_strip", "-Wl,-x"]
        return {"pre": pre, "post": ["-lm"]}
    if "linux" in target_lower:
        libs = ["-lm"] if "musl" in target_lower else ["-lm", "-ldl", "-lpthread"]
        return {
            "pre": ["-Wl,--gc-sections", "-Wl,--build-id=none", "-Wl,-z,relro,-z,now", "-Wl,-s"],
            "post": ["-Wl,--push-state", "-Wl,--as-needed"] + libs + ["-Wl,--pop-state"],
        }
    return {"pre": [], "post": ["-lm"]}

def rewrite_native_cflags(cflags, format_include):
    """Rewrites `-Inative[/...]` and `["-I", "native[/...]"]` flags using `format_include(path)`."""
    rewritten = []
    pending_include = False
    for flag in cflags:
        if pending_include:
            pending_include = False
            if _is_native_include(flag):
                rewritten.append(format_include(flag))
            else:
                rewritten.append("-I")
                rewritten.append(flag)
        elif flag == "-I":
            pending_include = True
        elif flag.startswith("-I") and _is_native_include(flag[2:]):
            rewritten.append(format_include(flag[2:]))
        else:
            rewritten.append(flag)
    if pending_include:
        rewritten.append("-I")
    return rewritten

def _is_native_include(path):
    return path == "native" or path.startswith("native/")

def _validate_relative_path(path, kind):
    if not path or path.startswith("/") or ".." in path.split("/"):
        fail("Unsafe {} path in IR manifest: {!r}".format(kind, path))

def _shard_stem(filename):
    stem = filename[:-3] if filename.endswith(".ll") else filename
    if len(stem) > 5 and stem[4] == "-" and stem[:4].isdigit():
        return stem[5:]
    return stem

def _extract_macos_target(cflags):
    for flag in cflags:
        if flag.startswith("--target=") and "-apple-macosx" in flag:
            return flag
    return ""
