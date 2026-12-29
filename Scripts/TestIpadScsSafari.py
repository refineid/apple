# Copyright 2026 Petri Koistinen
# SPDX-License-Identifier: Apache-2.0
"""Drive a single browser test over loopback with ephemeral synthetic keys."""

from collections.abc import Callable
import http.server
import json
from pathlib import Path
import secrets
import ssl
import threading
from typing import Any

PAGE = b"""<!doctype html><meta charset="utf-8"><title>RefineID SCS</title>
<body><script>
(async () => {
  const scs = "https://127.0.0.1:53952/";
  let step = "version";
  const send = async (value) => {
    await fetch(location.pathname, {method: "POST", body: JSON.stringify(value)});
  };
  try {
    const version = await (await fetch(scs + "version")).json();
    const sign = async (text, role) => {
      step = role;
      const response = await fetch(scs + "sign", {
        method: "POST", headers: {"Content-Type": "application/json"},
        body: JSON.stringify({
          content: btoa(text), contentType: "data", selector: {keyusages: [role]}
        })
      });
      return response.json();
    };
    const auth = await sign(location.origin + ";NONCE", "digitalSignature");
    const document = await sign("RefineID synthetic SCS document", "nonRepudiation");
    await send({version: version.version, auth, document});
  } catch {
    await send({failed: step});
  }
})();
</script>"""


def exercise(
    run: Callable[..., bytes],
    device: str,
    folder: Path,
    port: int,
    keys: tuple[bytes, bytes],
    verify: Callable[[Path, dict[str, Any], bytes], bytes],
) -> None:
    """Pass only after independent verification against the fixture's keys."""
    path = "/" + secrets.token_hex(24)
    nonce = secrets.token_hex(32)
    result: dict[str, Any] = {}
    received = threading.Event()
    started = threading.Event()
    origin = f"https://127.0.0.1:{port}"

    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, format: str, *args: object) -> None:
            pass

        def do_GET(self) -> None:
            if self.path != path:
                self.send_error(404)
                return
            started.set()
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(PAGE.replace(b"NONCE", nonce.encode()))

        def do_POST(self) -> None:
            size = int(self.headers.get("Content-Length", "0"))
            if (
                self.path != path
                or self.headers.get("Origin") != origin
                or not 0 < size < 32768
                or received.is_set()
            ):
                self.send_error(403)
                return
            result.update(json.loads(self.rfile.read(size)))
            self.send_response(204)
            self.end_headers()
            received.set()

    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.load_cert_chain(folder / "server.pem", folder / "server.key")
    (folder / "server.key").unlink()
    with http.server.ThreadingHTTPServer(("127.0.0.1", port), Handler) as site:
        site.socket = tls.wrap_socket(site.socket, server_side=True)
        worker = threading.Thread(target=site.serve_forever, daemon=True)
        worker.start()
        try:
            run("xcrun", "simctl", "keychain", device, "add-root-cert", str(folder / "ca.pem"))
            run("xcrun", "simctl", "openurl", device, origin + path)
            if not received.wait(18):
                where = "SCS response" if started.is_set() else "test page"
                raise SystemExit(f"Timed out waiting for Safari {where}.")
        finally:
            site.shutdown()
            worker.join()
    if result.get("failed") in ("version", "digitalSignature", "nonRepudiation"):
        raise SystemExit(f"Safari request failed at {result['failed']}.")
    if result.get("version") != "1.3":
        raise SystemExit("Unexpected Safari version response.")
    auth = verify(folder, result["auth"], f"{origin};{nonce}".encode())
    qualified = verify(folder, result["document"], b"RefineID synthetic SCS document")
    if (auth, qualified) != keys:
        raise SystemExit("Safari received a different virtual identity.")
    print("PASS. iPad Safari HTTPS, CORS and both signatures over paired RAPP.")
