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

"""End-to-end tests for `blood_wasm_dev_server` serving, watching, rebuilding, and SSE reload."""

from __future__ import annotations

import http.client
import json
import queue
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import urllib.request
from pathlib import Path
from urllib.parse import quote, urlparse


class SseReader(threading.Thread):
    """Consumes an SSE stream in the background and queues parsed `(event, data)` tuples."""

    def __init__(self, host: str, port: int, path: str) -> None:
        super().__init__(daemon=True)
        self._host = host
        self._port = port
        self._path = path
        self.events: queue.Queue[tuple[str, dict]] = queue.Queue()
        self._conn: http.client.HTTPConnection | None = None
        self._stop = threading.Event()

    def run(self) -> None:
        conn = http.client.HTTPConnection(self._host, self._port, timeout=10)
        self._conn = conn
        conn.request("GET", self._path, headers={"Accept": "text/event-stream"})
        resp = conn.getresponse()
        if resp.status != 200:
            self.events.put(("http_error", {"status": resp.status}))
            return
        event_name = "message"
        data_lines: list[str] = []
        while not self._stop.is_set():
            raw = resp.fp.readline()
            if not raw:
                break
            line = raw.decode("utf-8", errors="replace").rstrip("\r\n")
            if line == "":
                if data_lines:
                    payload = json.loads("\n".join(data_lines))
                    self.events.put((event_name, payload))
                    event_name = "message"
                    data_lines = []
                continue
            if line.startswith(":"):
                continue
            if line.startswith("event:"):
                event_name = line.split(":", 1)[1].strip()
            elif line.startswith("data:"):
                data_lines.append(line.split(":", 1)[1].strip())

    def wait_for(self, expected_event: str, timeout: float = 5.0) -> dict:
        deadline = time.monotonic() + timeout
        seen: list[str] = []
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise AssertionError(f"Timed out waiting for SSE event {expected_event!r}; saw {seen}")
            ev, payload = self.events.get(timeout=remaining)
            seen.append(ev)
            if ev == expected_event:
                return payload

    def close(self) -> None:
        self._stop.set()
        if self._conn is not None:
            try:
                self._conn.close()
            except OSError:
                pass


def http_get(url: str) -> tuple[int, dict[str, str], bytes]:
    with urllib.request.urlopen(url, timeout=5) as resp:
        headers = {k.lower(): v for k, v in resp.headers.items()}
        return resp.status, headers, resp.read()


class WasmDevServerTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = Path(tempfile.mkdtemp(prefix="blood_dev_server_test_"))
        self.addCleanup(lambda: shutil.rmtree(self.tmp, ignore_errors=True))

        # Verify the real generated config from `blood_wasm_dev_server` rule exists and is well-formed.
        self.rule_config_path = Path("tests/_dev_fixture/dev_server_config.json")
        self.real_wasm_path = Path("tests/hello_wasm.wasm")
        self.server_script = Path("tools/wasm_dev_server.py")

    def test_generated_rule_config_discovers_transitive_blood_sources(self) -> None:
        config = json.loads(self.rule_config_path.read_text(encoding="utf-8"))

        self.assertEqual(config["wasm_target"], "//tests:hello_wasm")
        self.assertEqual(config["wasm_served_path"], "hello.wasm")
        self.assertIn("tests/hello_wasm.blood", config["watch_files"])
        self.assertIn("tests/smoke.blood", config["watch_files"])
        self.assertIn("tests/index.html", config["watch_files"])
        self.assertIn("tests", config["watch_dirs"])
        self.assertTrue(config["inject_reload"])

        # External files keep their repository layout, are served from runfiles, and are not watched.
        served = config["static_files"]
        self.assertIn("ui/web/js/host.js", served)
        self.assertIn("vendor/ui.wgsl", served)
        self.assertIsNone(served["ui/web/js/host.js"]["workspace_path"])
        self.assertIsNone(served["ui/web/js/host.js"]["bin_relpath"])
        self.assertTrue(Path(served["ui/web/js/host.js"]["runfile_path"]).is_file())
        self.assertFalse([f for f in config["watch_files"] if f.startswith("../")])
        self.assertTrue(self.real_wasm_path.is_file())
        self.assertEqual(self.real_wasm_path.read_bytes()[:4], b"\x00asm")

    def test_serve_live_reload_asset_wasm_rebuild_and_error_recovery(self) -> None:
        # Arrange: synthetic workspace with a real compiled .wasm and controllable build script.
        ws = self.tmp / "ws"
        (ws / "app").mkdir(parents=True)
        (ws / "bazel-bin" / "app").mkdir(parents=True)
        html_file = ws / "app" / "index.html"
        blood_file = ws / "app" / "main.blood"
        wasm_out = ws / "bazel-bin" / "app" / "app.wasm"
        html_file.write_text("<html><body><h1>v1</h1></body></html>", encoding="utf-8")
        blood_file.write_text("// ok v1\n", encoding="utf-8")
        initial_wasm = self.real_wasm_path.read_bytes()
        wasm_out.write_bytes(initial_wasm)

        builder = self.tmp / "fake_build.py"
        # Like Bazel, the fake build deletes its output when it fails.
        builder.write_text(
            """\
import pathlib, sys
src = pathlib.Path("app/main.blood").read_text(encoding="utf-8")
if "SYNTAX_ERROR" in src:
    pathlib.Path("bazel-bin/app/app.wasm").unlink(missing_ok=True)
    sys.stderr.write("ERROR: BUILD:1:1: Building failed: (Exit 1): runner.sh failed: long command\\n")
    sys.stderr.write("Use --sandbox_debug to see more\\n")
    sys.stderr.write("error[syntax_error]: simulated failure\\n")
    sys.exit(1)
out = pathlib.Path("bazel-bin/app/app.wasm")
out.write_bytes(b"\\x00asm\\x01\\x00\\x00\\x00" + src.encode("utf-8"))
""",
            encoding="utf-8",
        )

        assets = {
            "clip one.ogg": "audio/ogg",
            "data.json": "application/json; charset=utf-8",
            "icon.svg": "image/svg+xml",
            "lib.mjs": "text/javascript; charset=utf-8",
        }
        for name in assets:
            (ws / "app" / name).write_bytes(name.encode("utf-8"))

        cfg_path = self.tmp / "config.json"
        cfg_path.write_text(
            json.dumps(
                {
                    "wasm_target": "//app:app",
                    "wasm_bin_relpath": "app/app.wasm",
                    "wasm_served_path": "app.wasm",
                    "wasm_runfile_path": "app/missing.wasm",
                    "static_files": {
                        "index.html": {
                            "workspace_path": "app/index.html",
                            "bin_relpath": None,
                            "runfile_path": "tests/index.html",
                        }
                    }
                    | {
                        name: {
                            "workspace_path": f"app/{name}",
                            "bin_relpath": None,
                            "runfile_path": f"app/{name}",
                        }
                        for name in assets
                    },
                    "watch_files": ["app/main.blood", "app/index.html"],
                    "watch_dirs": ["app"],
                    "watch_extensions": [".blood", ".html", ".js"],
                    "default_host": "127.0.0.1",
                    "default_port": 0,
                    "bazel_flags": [],
                    "inject_reload": True,
                    "live_reload_path": "/__blood_reload",
                }
            ),
            encoding="utf-8",
        )

        url_file = self.tmp / "url.txt"
        proc = subprocess.Popen(
            [
                sys.executable,
                str(self.server_script),
                "--config",
                str(cfg_path),
                "--host",
                "127.0.0.1",
                "--port",
                "0",
                "--workspace",
                str(ws),
                "--poll-interval",
                "0.05",
                "--build-cmd",
                f"{sys.executable} {builder}",
                "--print-url-file",
                str(url_file),
            ],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
        )

        def _stop_proc() -> None:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            finally:
                if proc.stdout:
                    proc.stdout.close()

        self.addCleanup(_stop_proc)

        deadline = time.monotonic() + 5.0
        while not url_file.is_file() and time.monotonic() < deadline:
            self.assertIsNone(proc.poll(), "Server exited prematurely")
            time.sleep(0.05)
        self.assertTrue(url_file.is_file(), "Server did not bind and write URL file")
        base_url = url_file.read_text(encoding="utf-8").strip()
        parsed = urlparse(base_url)

        # Act & Assert 1: Initial HTTP serving + reload script injection + WASM MIME type.
        status, headers, body = http_get(f"{base_url}/")
        self.assertEqual(status, 200)
        self.assertIn("text/html", headers["content-type"])
        self.assertIn("no-store", headers["cache-control"])
        self.assertIn(b"<h1>v1</h1>", body)
        self.assertIn(b'const endpoint = "/__blood_reload";', body)
        self.assertIn(b"new EventSource(endpoint)", body)

        status, headers, wasm_bytes = http_get(f"{base_url}/app.wasm")
        self.assertEqual(status, 200)
        self.assertEqual(headers["content-type"], "application/wasm")
        self.assertEqual(wasm_bytes, initial_wasm)

        for name, content_type in assets.items():
            _, headers, body = http_get(f"{base_url}/{quote(name)}")
            self.assertEqual(headers["content-type"], content_type)
            self.assertEqual(body, name.encode("utf-8"))

        # Act & Assert 2: Connect SSE client and verify connected handshake.
        sse = SseReader(parsed.hostname, parsed.port, "/__blood_reload")
        sse.start()
        self.addCleanup(sse.close)
        connected = sse.wait_for("connected")
        self.assertEqual(connected["revision"], 0)
        self.assertEqual(connected["status"], "ok")
        self.assertTrue(connected["session"])

        # Act & Assert 3: Edit static HTML asset -> fast asset reload event + updated response.
        time.sleep(0.12)
        html_file.write_text("<html><body><h1>v2-live</h1></body></html>", encoding="utf-8")
        reload_ev = sse.wait_for("reload")
        self.assertEqual(reload_ev["kind"], "asset")
        self.assertGreaterEqual(reload_ev["revision"], 1)
        _, _, updated_html = http_get(f"{base_url}/")
        self.assertIn(b"<h1>v2-live</h1>", updated_html)

        # Act & Assert 4: Edit .blood source -> triggers build, building+reload SSE, new WASM bytes.
        time.sleep(0.12)
        blood_file.write_text("// ok v2\n", encoding="utf-8")
        building_ev = sse.wait_for("building")
        self.assertIn("app/main.blood", building_ev["changed"])
        wasm_reload = sse.wait_for("reload")
        self.assertEqual(wasm_reload["kind"], "wasm")
        _, _, rebuilt_wasm = http_get(f"{base_url}/app.wasm")
        self.assertTrue(rebuilt_wasm.endswith(b"// ok v2\n"))

        # Act & Assert 5: Broken .blood edit -> SSE build_error event with the last good WASM still
        # served; an asset edit keeps the error; a fix -> SSE reload recovery.
        time.sleep(0.12)
        blood_file.write_text("SYNTAX_ERROR\n", encoding="utf-8")
        err_ev = sse.wait_for("build_error")
        self.assertEqual(
            err_ev["message"],
            "ERROR: BUILD:1:1: Building failed: (Exit 1)\nerror[syntax_error]: simulated failure",
        )

        _, _, status_json = http_get(f"{base_url}/__blood_status")
        status_obj = json.loads(status_json.decode("utf-8"))
        self.assertEqual(status_obj["status"], "error")
        _, _, last_good_wasm = http_get(f"{base_url}/app.wasm")
        self.assertEqual(last_good_wasm, rebuilt_wasm)

        html_file.write_text("<html><body><h1>v3-live</h1></body></html>", encoding="utf-8")
        self.assertEqual(sse.wait_for("reload")["kind"], "asset")
        _, _, status_json = http_get(f"{base_url}/__blood_status")
        self.assertEqual(json.loads(status_json)["status"], "error")

        time.sleep(0.12)
        blood_file.write_text("// ok v3\n", encoding="utf-8")
        recovered = sse.wait_for("reload")
        self.assertEqual(recovered["kind"], "wasm")
        _, _, v3_wasm = http_get(f"{base_url}/app.wasm")
        self.assertTrue(v3_wasm.endswith(b"// ok v3\n"))
        _, _, status_json = http_get(f"{base_url}/__blood_status")
        self.assertEqual(json.loads(status_json)["status"], "ok")

    def test_invalid_bazel_command_is_reported_at_startup(self) -> None:
        proc = subprocess.run(
            [
                sys.executable,
                str(self.server_script),
                "--config",
                str(self.rule_config_path),
                "--port",
                "0",
                "--workspace",
                str(self.tmp),
                "--bazel",
                "no-such-bazel",
            ],
            capture_output=True,
            text=True,
            timeout=10,
        )
        self.assertEqual(proc.returncode, 2)
        self.assertIn("--bazel=no-such-bazel is not an executable", proc.stderr)


if __name__ == "__main__":
    unittest.main()
