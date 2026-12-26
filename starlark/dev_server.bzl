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

"""Pure-Starlark defaults and config builders for the WASM hot-reload dev server."""

DEFAULT_DEV_HOST = "0.0.0.0"
DEFAULT_DEV_PORT = 8080
DEFAULT_LIVE_RELOAD_PATH = "/__blood_reload"
DEFAULT_WATCH_EXTENSIONS = [
    ".blood",
    ".css",
    ".frag",
    ".glsl",
    ".html",
    ".js",
    ".json",
    ".mjs",
    ".svg",
    ".vert",
    ".wgsl",
]

def parent_dir(path):
    """Returns the parent directory of a slash-separated path, or `.` at root."""
    idx = path.rfind("/")
    return path[:idx] if idx != -1 else "."

def make_dev_server_config(
        wasm_target,
        wasm_bin_relpath,
        wasm_served_path,
        wasm_runfile_path,
        static_files,
        watch_files,
        watch_dirs,
        watch_extensions = None,
        default_host = DEFAULT_DEV_HOST,
        default_port = DEFAULT_DEV_PORT,
        bazel_flags = None,
        inject_reload = True,
        live_reload_path = DEFAULT_LIVE_RELOAD_PATH):
    """Constructs the JSON-serializable configuration dict for `wasm_dev_server.py`."""
    return {
        "wasm_target": wasm_target,
        "wasm_bin_relpath": wasm_bin_relpath,
        "wasm_served_path": wasm_served_path.lstrip("/"),
        "wasm_runfile_path": wasm_runfile_path,
        "static_files": static_files,
        "watch_files": sorted(watch_files),
        "watch_dirs": sorted(watch_dirs),
        "watch_extensions": list(DEFAULT_WATCH_EXTENSIONS if watch_extensions == None else watch_extensions),
        "default_host": default_host,
        "default_port": default_port,
        "bazel_flags": list(bazel_flags or []),
        "inject_reload": inject_reload,
        "live_reload_path": live_reload_path,
    }
