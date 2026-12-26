#!/usr/bin/env python3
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

"""Hot-reload HTTP + SSE dev server for Blood WebAssembly targets."""

from __future__ import annotations

import argparse
import http.server
import json
import mimetypes
import os
import posixpath
import queue
import re
import shlex
import shutil
import socket
import socketserver
import subprocess
import sys
import threading
import time
import uuid
from pathlib import Path
from typing import Any
from urllib.parse import unquote, urlsplit

# Explicit so responses do not depend on the host's MIME database.
CONTENT_TYPES = {
    ".avif": "image/avif",
    ".bin": "application/octet-stream",
    ".css": "text/css; charset=utf-8",
    ".frag": "text/plain; charset=utf-8",
    ".glb": "model/gltf-binary",
    ".glsl": "text/plain; charset=utf-8",
    ".gltf": "model/gltf+json",
    ".hdr": "image/vnd.radiance",
    ".htm": "text/html; charset=utf-8",
    ".html": "text/html; charset=utf-8",
    ".js": "text/javascript; charset=utf-8",
    ".json": "application/json; charset=utf-8",
    ".ktx2": "image/ktx2",
    ".m4a": "audio/mp4",
    ".map": "application/json; charset=utf-8",
    ".mjs": "text/javascript; charset=utf-8",
    ".mp3": "audio/mpeg",
    ".mp4": "video/mp4",
    ".ogg": "audio/ogg",
    ".opus": "audio/ogg",
    ".svg": "image/svg+xml",
    ".vert": "text/plain; charset=utf-8",
    ".wasm": "application/wasm",
    ".wav": "audio/wav",
    ".webm": "video/webm",
    ".webp": "image/webp",
    ".wgsl": "text/plain; charset=utf-8",
    ".woff2": "font/woff2",
}

BUILD_TRIGGER_FILENAMES = frozenset({"BUILD", "BUILD.bazel", "MODULE.bazel", "WORKSPACE", "WORKSPACE.bazel"})
BUILD_TRIGGER_EXTS = frozenset({".blood", ".bzl"})

RELOAD_CLIENT_TEMPLATE = """
<!-- rules_blood hot-reload client -->
<script>
(() => {
  const endpoint = __ENDPOINT__;
  let known = null;
  let pill = null;
  let errBox = null;

  function ensurePill() {
    if (pill) return pill;
    pill = document.createElement('div');
    pill.id = '__blood_reload_pill';
    Object.assign(pill.style, {
      position: 'fixed', left: '12px', bottom: '12px', zIndex: '2147483646',
      padding: '6px 12px', borderRadius: '999px', font: '600 12px/1.2 system-ui, sans-serif',
      background: 'rgba(20, 24, 34, 0.88)', color: '#fef3c7',
      border: '1px solid rgba(251, 191, 36, 0.45)', boxShadow: '0 4px 16px rgba(0,0,0,0.35)',
      pointerEvents: 'none', display: 'none', backdropFilter: 'blur(6px)'
    });
    document.body.appendChild(pill);
    return pill;
  }

  function showPill(text, isError) {
    const el = ensurePill();
    el.textContent = text;
    el.style.borderColor = isError ? 'rgba(248, 113, 113, 0.7)' : 'rgba(251, 191, 36, 0.45)';
    el.style.color = isError ? '#fecaca' : '#fef3c7';
    el.style.display = 'block';
  }

  function hideStatus() {
    if (pill) pill.style.display = 'none';
    if (errBox) { errBox.remove(); errBox = null; }
  }

  function showError(msg) {
    showPill('Blood build error', true);
    if (!errBox) {
      errBox = document.createElement('pre');
      errBox.id = '__blood_reload_error';
      Object.assign(errBox.style, {
        position: 'fixed', left: '16px', right: '16px', bottom: '52px', maxHeight: '42vh',
        overflow: 'auto', zIndex: '2147483647', padding: '14px 16px', borderRadius: '12px',
        margin: '0', font: '12px/1.45 ui-monospace, SFMono-Regular, monospace',
        background: 'rgba(15, 18, 28, 0.95)', color: '#fecaca',
        border: '1px solid rgba(248, 113, 113, 0.5)', boxShadow: '0 12px 36px rgba(0,0,0,0.55)',
        whiteSpace: 'pre-wrap'
      });
      document.body.appendChild(errBox);
    }
    errBox.textContent = msg || 'Build failed';
  }

  function triggerReload(detail) {
    hideStatus();
    const ev = new CustomEvent('blood:reload', { cancelable: true, detail });
    if (window.dispatchEvent(ev)) {
      window.location.reload();
    }
  }

  function connect() {
    const es = new EventSource(endpoint);
    es.onerror = () => {
      showPill('Dev server disconnected. Reconnecting…', true);
      // The browser retries by itself unless the stream was closed for good.
      if (es.readyState === EventSource.CLOSED) setTimeout(connect, 1000);
    };
    es.addEventListener('connected', (e) => {
      try {
        const data = JSON.parse(e.data);
        // A new session means the server restarted and may serve different files.
        const current = data.session + ':' + data.revision;
        if (known !== null && current !== known) {
          triggerReload(data);
          return;
        }
        known = current;
        hideStatus();
        if (data.status === 'error') showError(data.error);
        else if (data.status === 'building') showPill('Rebuilding Blood WASM…', false);
      } catch (_) {}
    });
    es.addEventListener('building', () => {
      showPill('Rebuilding Blood WASM…', false);
    });
    es.addEventListener('reload', (e) => {
      let data = {};
      try { data = JSON.parse(e.data); } catch (_) {}
      known = data.session + ':' + data.revision;
      triggerReload(data);
    });
    es.addEventListener('build_error', (e) => {
      try {
        const data = JSON.parse(e.data);
        showError(data.message);
      } catch (_) {}
    });
  }
  if (document.readyState === 'complete') connect();
  else window.addEventListener('load', connect, { once: true });
})();
</script>
"""


def inject_reload_script(html_bytes: bytes, endpoint: str) -> bytes:
    """Injects the SSE live-reload client into an HTML document."""
    snippet = RELOAD_CLIENT_TEMPLATE.replace("__ENDPOINT__", json.dumps(endpoint))
    text = html_bytes.decode("utf-8", errors="replace")
    lower = text.lower()
    idx = lower.rfind("</body>")
    if idx != -1:
        updated = text[:idx] + snippet + text[idx:]
    else:
        updated = text + snippet
    return updated.encode("utf-8")


def summarize_build_output(output: str) -> str:
    """Drops Bazel's command dump and hints so the overlay starts near the compiler's diagnostic."""
    lines = [
        re.sub(r"(failed: \(Exit \d+\)).*", r"\1", line)
        for line in output.splitlines()
        if line.strip() and not line.startswith(("Use --", "ERROR: Build did NOT complete"))
    ]
    return "\n".join(lines[-40:])


def find_bazel_binary(explicit: str | None) -> str | None:
    """Finds the Bazel command for incremental rebuilds.

    `--bazel` wins over `$BAZEL`; both accept a command name or a path. Otherwise the first of
    `bazel` and `bazelisk` on PATH is used.

    Raises:
        ValueError: `--bazel` or `$BAZEL` is set but does not name an executable.
    """
    for source, value in (("--bazel", explicit), ("$BAZEL", os.environ.get("BAZEL"))):
        if not value:
            continue
        command = os.path.expanduser(value)
        if os.path.dirname(command):
            # `bazel run` starts us in the runfiles tree, not where the user typed the path.
            command = os.path.join(os.environ.get("BUILD_WORKING_DIRECTORY", ""), command)
        found = shutil.which(command)
        if not found:
            raise ValueError(f"{source}={value} is not an executable file or a command on PATH")
        return os.path.abspath(found)
    return shutil.which("bazel") or shutil.which("bazelisk")


class ReloadHub:
    """Thread-safe pub/sub broker for Server-Sent Events reload clients."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._subscribers: set[queue.Queue[tuple[str, dict[str, Any]]]] = set()
        self._session = uuid.uuid4().hex
        self._revision = 0
        self._status = "ok"
        self._last_error = ""

    def subscribe(self) -> tuple[queue.Queue[tuple[str, dict[str, Any]]], dict[str, Any]]:
        q: queue.Queue[tuple[str, dict[str, Any]]] = queue.Queue(maxsize=32)
        with self._lock:
            self._subscribers.add(q)
            snapshot = {
                "session": self._session,
                "revision": self._revision,
                "status": self._status,
                "error": self._last_error,
            }
        return q, snapshot

    def unsubscribe(self, q: queue.Queue[tuple[str, dict[str, Any]]]) -> None:
        with self._lock:
            self._subscribers.discard(q)

    def status_snapshot(self, wasm_target: str) -> dict[str, Any]:
        with self._lock:
            return {
                "revision": self._revision,
                "status": self._status,
                "error": self._last_error,
                "clients": len(self._subscribers),
                "wasm_target": wasm_target,
            }

    def set_building(self, changed: list[str]) -> None:
        with self._lock:
            self._status = "building"
            self._broadcast_locked("building", {"revision": self._revision, "changed": changed})

    def publish_reload(self, kind: str, changed: list[str], elapsed_ms: int = 0) -> int:
        with self._lock:
            self._revision += 1
            if kind == "wasm":
                # An asset edit does not fix a broken build, so only a build clears its error.
                self._status = "ok"
                self._last_error = ""
            rev = self._revision
            self._broadcast_locked(
                "reload",
                {
                    "session": self._session,
                    "revision": rev,
                    "kind": kind,
                    "changed": changed,
                    "elapsed_ms": elapsed_ms,
                },
            )
            return rev

    def publish_error(self, message: str, changed: list[str]) -> None:
        with self._lock:
            self._status = "error"
            self._last_error = message
            self._broadcast_locked(
                "build_error",
                {"revision": self._revision, "message": message, "changed": changed},
            )

    def _broadcast_locked(self, event: str, payload: dict[str, Any]) -> None:
        for q in list(self._subscribers):
            try:
                q.put_nowait((event, payload))
            except queue.Full:
                try:
                    q.get_nowait()
                    q.put_nowait((event, payload))
                except queue.Empty:
                    pass


class AssetStore:
    """Resolves served web paths to live workspace files, bazel-bin outputs, or runfiles."""

    def __init__(self, config: dict[str, Any], workspace: Path | None, runfiles_root: Path) -> None:
        self._workspace = workspace
        self._runfiles_root = runfiles_root
        self._wasm_served = config["wasm_served_path"].lstrip("/")
        self._wasm_bin_rel = config["wasm_bin_relpath"]
        self._wasm_runfile = config["wasm_runfile_path"]
        self._static_files: dict[str, dict[str, Any]] = {
            k.lstrip("/"): v for k, v in config.get("static_files", {}).items()
        }
        self._inject_reload = bool(config.get("inject_reload", True))
        self._live_reload_path = config.get("live_reload_path", "/__blood_reload")
        # Bazel deletes the output of a failed action, so keep serving the last good module.
        self._last_wasm = b""
        self._read_wasm()

    def _read_wasm(self) -> bytes:
        file_path = self._locate(self._wasm_served)
        if file_path is not None:
            try:
                self._last_wasm = file_path.read_bytes()
            except OSError:
                pass
        return self._last_wasm

    def resolve(self, raw_path: str) -> tuple[bytes, str] | None:
        rel = posixpath.normpath(unquote(raw_path)).lstrip("/")
        if rel in ("", "."):
            rel = "index.html"
        if rel.startswith(".."):
            return None
        if rel == self._wasm_served:
            wasm = self._read_wasm()
            return (wasm, "application/wasm") if wasm else None
        file_path = self._locate(rel)
        if file_path is None:
            return None
        data = file_path.read_bytes()
        ctype = self._content_type(rel)
        if self._inject_reload and ctype.startswith("text/html"):
            data = inject_reload_script(data, self._live_reload_path)
        return data, ctype

    def _locate(self, rel: str) -> Path | None:
        if rel == self._wasm_served:
            if self._workspace is not None:
                built = self._workspace / "bazel-bin" / self._wasm_bin_rel
                if built.is_file():
                    return built
            rf = self._runfiles_root / self._wasm_runfile
            return rf if rf.is_file() else None
        entry = self._static_files.get(rel)
        if entry is None:
            return None
        if self._workspace is not None:
            ws_rel = entry.get("workspace_path")
            if ws_rel:
                candidate = self._workspace / ws_rel
                if candidate.is_file():
                    return candidate
            bin_rel = entry.get("bin_relpath")
            if bin_rel:
                candidate = self._workspace / "bazel-bin" / bin_rel
                if candidate.is_file():
                    return candidate
        rf = self._runfiles_root / entry["runfile_path"]
        return rf if rf.is_file() else None

    @staticmethod
    def _content_type(rel: str) -> str:
        known = CONTENT_TYPES.get(os.path.splitext(rel)[1].lower())
        if known:
            return known
        guessed, _ = mimetypes.guess_type(rel)
        return guessed or "application/octet-stream"


class WorkspaceWatcher(threading.Thread):
    """Polls workspace files/dirs, triggers incremental builds, and emits SSE events."""

    def __init__(
        self,
        workspace: Path,
        config: dict[str, Any],
        hub: ReloadHub,
        bazel_bin: str | None,
        build_cmd: str | None,
        poll_interval: float,
    ) -> None:
        super().__init__(daemon=True)
        self._workspace = workspace
        self._wasm_target: str = config["wasm_target"]
        self._watch_files: list[str] = list(config.get("watch_files", []))
        self._watch_dirs: list[str] = list(config.get("watch_dirs", []))
        self._watch_exts = frozenset(config.get("watch_extensions", []))
        self._bazel_flags: list[str] = list(config.get("bazel_flags", []))
        self._hub = hub
        self._bazel_bin = bazel_bin
        self._build_cmd = build_cmd
        self._poll_interval = max(0.02, poll_interval)
        self._stop_event = threading.Event()

    def stop(self) -> None:
        self._stop_event.set()

    def _snapshot(self) -> dict[str, tuple[int, int]]:
        snap: dict[str, tuple[int, int]] = {}
        for rel in self._watch_files:
            self._stat_into(rel, snap)
        for rel_dir in self._watch_dirs:
            abs_dir = self._workspace / rel_dir
            if not abs_dir.is_dir():
                continue
            for root, dirs, files in os.walk(abs_dir):
                dirs[:] = [d for d in dirs if not d.startswith(".") and not d.startswith("bazel-")]
                for name in files:
                    if name.startswith("."):
                        continue
                    ext = os.path.splitext(name)[1].lower()
                    if name in BUILD_TRIGGER_FILENAMES or not self._watch_exts or ext in self._watch_exts:
                        full = os.path.join(root, name)
                        rel = os.path.relpath(full, self._workspace)
                        self._stat_into(rel, snap)
        return snap

    def _stat_into(self, rel: str, snap: dict[str, tuple[int, int]]) -> None:
        try:
            st = os.stat(self._workspace / rel)
            snap[rel] = (st.st_mtime_ns, st.st_size)
        except OSError:
            pass

    @staticmethod
    def _needs_bazel_rebuild(changed: list[str]) -> bool:
        for rel in changed:
            name = os.path.basename(rel)
            ext = os.path.splitext(name)[1].lower()
            if name in BUILD_TRIGGER_FILENAMES or ext in BUILD_TRIGGER_EXTS:
                return True
        return False

    def _run_rebuild(self, changed: list[str]) -> None:
        self._hub.set_building(changed)
        t0 = time.monotonic()
        if self._build_cmd:
            cmd = shlex.split(self._build_cmd)
        else:
            if not self._bazel_bin:
                msg = "Neither bazel nor bazelisk is on PATH. Set $BAZEL or pass --bazel=<path>."
                print(f"[blood-dev] {msg}", file=sys.stderr, flush=True)
                self._hub.publish_error(msg, changed)
                return
            # Plain output keeps escape codes and progress lines out of the browser overlay.
            cmd = [self._bazel_bin, "build", "--color=no", "--curses=no", "--noshow_progress", "--ui_event_filters=-info"]
            cmd.extend(self._bazel_flags)
            extra = os.environ.get("BLOOD_BAZEL_FLAGS", "").strip()
            if extra:
                cmd.extend(shlex.split(extra))
            cmd.append(self._wasm_target)

        print(f"[blood-dev] Rebuilding {self._wasm_target} ({', '.join(changed)})...", flush=True)
        proc = subprocess.run(
            cmd,
            cwd=str(self._workspace),
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
        )
        elapsed_ms = int((time.monotonic() - t0) * 1000)
        if proc.returncode == 0:
            rev = self._hub.publish_reload("wasm", changed, elapsed_ms)
            print(f"[blood-dev] Build succeeded in {elapsed_ms} ms (rev {rev}).", flush=True)
        else:
            output = (proc.stdout or "").strip()
            print(f"[blood-dev] Build failed ({elapsed_ms} ms):\n{output}", file=sys.stderr, flush=True)
            summary = summarize_build_output(output)
            self._hub.publish_error(summary or f"Build exited with code {proc.returncode}", changed)

    def run(self) -> None:
        prev = self._snapshot()
        while not self._stop_event.wait(self._poll_interval):
            cur = self._snapshot()
            changed = sorted(k for k in (set(prev) | set(cur)) if prev.get(k) != cur.get(k))
            if not changed:
                continue
            # Short debounce to coalesce editor save + rename bursts.
            if self._stop_event.wait(min(0.12, self._poll_interval)):
                break
            cur = self._snapshot()
            changed = sorted(k for k in (set(prev) | set(cur)) if prev.get(k) != cur.get(k))
            prev = cur
            if not changed:
                continue
            if self._needs_bazel_rebuild(changed):
                self._run_rebuild(changed)
            else:
                rev = self._hub.publish_reload("asset", changed, 0)
                print(f"[blood-dev] Asset updated ({', '.join(changed)}) -> reload (rev {rev}).", flush=True)


class ThreadingDevServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    allow_reuse_address = True
    daemon_threads = True


def make_handler(
    store: AssetStore,
    hub: ReloadHub,
    wasm_target: str,
    live_reload_path: str,
) -> type[http.server.BaseHTTPRequestHandler]:
    class DevHandler(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt: str, *args: Any) -> None:
            if os.environ.get("BLOOD_DEV_VERBOSE"):
                super().log_message(fmt, *args)

        def do_HEAD(self) -> None:
            path = urlsplit(self.path).path
            resolved = store.resolve(path)
            if resolved is None:
                self._send_headers("text/plain; charset=utf-8", 0, status=404)
                return
            body, ctype = resolved
            self._send_headers(ctype, len(body))

        def do_GET(self) -> None:
            path = urlsplit(self.path).path
            if path == live_reload_path:
                self._serve_sse()
                return
            if path == "/__blood_status":
                body = json.dumps(hub.status_snapshot(wasm_target)).encode("utf-8")
                self._send_bytes(body, "application/json; charset=utf-8")
                return
            resolved = store.resolve(path)
            if resolved is None:
                self._send_bytes(b"Not found\n", "text/plain; charset=utf-8", status=404)
                return
            body, ctype = resolved
            self._send_bytes(body, ctype)

        def _send_headers(self, ctype: str, length: int, status: int = 200) -> None:
            self.send_response(status)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(length))
            self.send_header("Cache-Control", "no-store, no-cache, must-revalidate")
            self.send_header("Pragma", "no-cache")
            self.end_headers()

        def _send_bytes(self, body: bytes, ctype: str, status: int = 200) -> None:
            self._send_headers(ctype, len(body), status=status)
            try:
                self.wfile.write(body)
            except (BrokenPipeError, ConnectionResetError):
                pass

        def _serve_sse(self) -> None:
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream; charset=utf-8")
            self.send_header("Cache-Control", "no-cache")
            self.send_header("Connection", "keep-alive")
            self.send_header("X-Accel-Buffering", "no")
            self.end_headers()

            q, snap = hub.subscribe()
            try:
                self._write_sse("connected", snap)
                while True:
                    try:
                        event, payload = q.get(timeout=15.0)
                        self._write_sse(event, payload)
                    except queue.Empty:
                        self.wfile.write(b": keepalive\n\n")
                        self.wfile.flush()
            except (BrokenPipeError, ConnectionResetError, OSError):
                pass
            finally:
                hub.unsubscribe(q)

        def _write_sse(self, event: str, payload: dict[str, Any]) -> None:
            msg = f"event: {event}\ndata: {json.dumps(payload)}\n\n".encode("utf-8")
            self.wfile.write(msg)
            self.wfile.flush()

    return DevHandler


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Blood WASM hot-reload dev server")
    parser.add_argument("--config", required=True, help="Path to generated dev_server_config.json")
    parser.add_argument("--host", default=None, help="Bind host (overrides config default)")
    parser.add_argument("--port", type=int, default=None, help="Bind port (overrides config default)")
    parser.add_argument("--workspace", default=None, help="Workspace directory (defaults to $BUILD_WORKSPACE_DIRECTORY)")
    parser.add_argument("--bazel", default=None, help="Bazel command or path for rebuilds (overrides $BAZEL)")
    parser.add_argument("--build-cmd", default=None, help="Override incremental build command (for testing)")
    parser.add_argument("--poll-interval", type=float, default=0.25, help="File watch poll interval in seconds")
    parser.add_argument("--no-watch", action="store_true", help="Disable file watching and auto-rebuild")
    parser.add_argument("--print-url-file", default=None, help="Write bound URL to file once listening")
    parser.add_argument("positional_port", nargs="?", type=int, default=None, help="Optional positional port")
    return parser.parse_args(argv)


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    config = json.loads(Path(args.config).read_text(encoding="utf-8"))
    host = args.host or os.environ.get("HOST") or config.get("default_host", "0.0.0.0")
    port = (
        args.port
        if args.port is not None
        else (
            args.positional_port
            if args.positional_port is not None
            else int(os.environ.get("PORT", config.get("default_port", 8080)))
        )
    )
    ws_env = args.workspace or os.environ.get("BUILD_WORKSPACE_DIRECTORY")
    workspace = Path(ws_env).resolve() if ws_env else None
    runfiles_root = Path.cwd().resolve()

    watching = not args.no_watch and workspace is not None
    try:
        bazel_bin = find_bazel_binary(args.bazel) if watching and not args.build_cmd else None
    except ValueError as err:
        print(f"[blood-dev] {err}", file=sys.stderr)
        return 2

    hub = ReloadHub()
    store = AssetStore(config, workspace, runfiles_root)
    live_reload_path = config.get("live_reload_path", "/__blood_reload")
    handler_cls = make_handler(store, hub, config["wasm_target"], live_reload_path)
    try:
        server = ThreadingDevServer((host, port), handler_cls)
    except OSError as err:
        print(f"[blood-dev] Cannot listen on {host}:{port}: {err.strerror}. Pick another --port.", file=sys.stderr)
        return 1
    actual_port = server.server_address[1]

    watcher: WorkspaceWatcher | None = None
    if watching:
        watcher = WorkspaceWatcher(
            workspace=workspace,
            config=config,
            hub=hub,
            bazel_bin=bazel_bin,
            build_cmd=args.build_cmd,
            poll_interval=args.poll_interval,
        )
        watcher.start()

    fqdn = socket.getfqdn()
    local_url = f"http://127.0.0.1:{actual_port}"
    if args.print_url_file:
        Path(args.print_url_file).write_text(local_url + "\n", encoding="utf-8")

    print(f"[blood-dev] Target: {config['wasm_target']}", flush=True)
    if host in ("0.0.0.0", "::"):
        print(f"[blood-dev] Serving on http://{fqdn}:{actual_port}/ (local: {local_url}/)", flush=True)
    else:
        print(f"[blood-dev] Serving on http://{host}:{actual_port}/", flush=True)
    print(f"[blood-dev] Live reload SSE: {live_reload_path} (watching: {'on' if watcher else 'off'})", flush=True)

    try:
        server.serve_forever(poll_interval=0.2)
    except KeyboardInterrupt:
        pass
    finally:
        if watcher is not None:
            watcher.stop()
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
