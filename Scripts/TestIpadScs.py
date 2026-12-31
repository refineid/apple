#!/usr/bin/env python3
# Copyright 2026 Petri Koistinen
# SPDX-License-Identifier: Apache-2.0
"""Exercise the actual simulator listener with a throwaway virtual pair."""

import argparse
import base64
import contextlib
import http.client
import json
import os
from pathlib import Path
import shutil
import socket
import ssl
import subprocess
import tempfile
import time
from typing import Any

from TestIpadScsSafari import exercise

BUNDLE = "fi.refineid.ReFineID"
HOST = "127.0.0.1"
PORT = 53952


def run(*args: str, data: bytes = b"") -> bytes:
    result = subprocess.run(args, input=data, capture_output=True, timeout=30, check=False)
    if result.returncode:
        raise SystemExit(f"{args[0]} failed. Check the test setup.")
    return result.stdout


def ipad() -> str:
    devices = json.loads(run("xcrun", "simctl", "list", "devices", "available", "-j"))
    matches = [
        device["udid"]
        for group in devices["devices"].values()
        for device in group
        if device["state"] == "Booted" and ".iPad-" in device.get("deviceTypeIdentifier", "")
    ]
    if len(matches) != 1 or matches[0] != os.environ.get("IPAD_UDID"):
        raise SystemExit("Set IPAD_UDID to the single booted test iPad.")
    return str(matches[0])


def issue(folder: Path) -> ssl.SSLContext:
    """Issue a one-day leaf for the simulator and discard the CA key."""
    ca = str(folder / "ca.pem")
    key = str(folder / "ca.key")
    run(
        "openssl",
        "req",
        "-new",
        "-x509",
        "-newkey",
        "ec",
        "-pkeyopt",
        "ec_paramgen_curve:prime256v1",
        "-nodes",
        "-days",
        "1",
        "-subj",
        "/CN=RefineID Simulator Test",
        "-keyout",
        key,
        "-out",
        ca,
        "-addext",
        "basicConstraints=critical,CA:TRUE,pathlen:0",
        "-addext",
        "subjectKeyIdentifier=hash",
        "-addext",
        "keyUsage=critical,keyCertSign,cRLSign",
        "-addext",
        "nameConstraints=critical,permitted;IP:127.0.0.1/255.255.255.255",
    )
    private = str(folder / "server.key")
    leaf = str(folder / "server.pem")
    request = run(
        "openssl",
        "req",
        "-new",
        "-newkey",
        "ec",
        "-nodes",
        "-pkeyopt",
        "ec_paramgen_curve:prime256v1",
        "-keyout",
        private,
        "-subj",
        "/CN=127.0.0.1",
    )
    extensions = folder / "leaf.cnf"
    extensions.write_text(
        "subjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid:always\n"
        "basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\n"
        "extendedKeyUsage=serverAuth\nsubjectAltName=IP:127.0.0.1\n"
    )
    run(
        "openssl",
        "x509",
        "-req",
        "-days",
        "1",
        "-CA",
        ca,
        "-CAkey",
        key,
        "-out",
        leaf,
        "-extfile",
        str(extensions),
        data=request,
    )
    Path(key).unlink()
    run(
        "openssl",
        "pkcs12",
        "-export",
        "-inkey",
        private,
        "-in",
        leaf,
        "-out",
        str(folder / "server.p12"),
        "-passout",
        "pass:",
        "-keypbe",
        "PBE-SHA1-3DES",
        "-certpbe",
        "PBE-SHA1-3DES",
        "-macalg",
        "sha1",
    )
    return ssl.create_default_context(cafile=ca)


def request(
    context: ssl.SSLContext, port: int, origin: str, method: str, body: bytes = b""
) -> bytes:
    path = "/version" if method == "GET" else "/sign"
    headers = {"Host": f"{HOST}:{PORT}", "Origin": origin}
    if method == "POST":
        headers["Content-Type"] = "application/json"
    if method == "OPTIONS":
        headers["Access-Control-Request-Method"] = "POST"
        headers["Access-Control-Request-Headers"] = "content-type"
    # context comes from ssl.create_default_context(cafile=ca) with verification enabled.
    # nosemgrep: httpsconnection-detected
    connection = http.client.HTTPSConnection(HOST, port, context=context, timeout=5)
    with contextlib.closing(connection) as client:
        client.request(method, path, body=body, headers=headers)
        response = client.getresponse()
        if response.status != 200 or response.getheader("Access-Control-Allow-Origin") not in (
            "*",
            origin,
        ):
            raise SystemExit("Unexpected HTTP status or CORS response.")
        return response.read()


def der_signature(raw: bytes) -> bytes:
    """Convert the two fixed-width P-384 components for openssl dgst."""
    if len(raw) != 96:
        raise SystemExit("Wrong signature format.")
    pair = b""
    for component in (raw[:48], raw[48:]):
        value = component.lstrip(b"\0") or b"\0"
        if value[0] >= 128:
            value = b"\0" + value
        pair += bytes((2, len(value))) + value
    return bytes((48, len(pair))) + pair


def verify(folder: Path, response: dict[str, Any], message: bytes) -> bytes:
    if response["status"] != "ok" or response["signatureAlgorithm"] != "SHA256withECDSA":
        raise SystemExit("Unexpected signature status.")
    leaf = base64.b64decode(response["chain"][0], validate=True)
    public = run("openssl", "x509", "-inform", "DER", "-pubkey", "-noout", data=leaf)
    (folder / "test.pub").write_bytes(public)
    raw = base64.b64decode(response["signature"], validate=True)
    (folder / "test.sig").write_bytes(der_signature(raw))
    run(
        "openssl",
        "dgst",
        "-sha256",
        "-verify",
        str(folder / "test.pub"),
        "-signature",
        str(folder / "test.sig"),
        data=message,
    )
    return public


def check(context: ssl.SSLContext, port: int, origin: str, folder: Path) -> tuple[bytes, bytes]:
    for _ in range(50):
        try:
            version = json.loads(request(context, port, origin, "GET"))
            break
        except ConnectionRefusedError:
            time.sleep(0.2)
    else:
        raise SystemExit("The simulator listener did not start.")
    if version["version"] != "1.3":
        raise SystemExit("Unexpected SCS version.")
    request(context, port, origin, "OPTIONS")
    print("PASS. HTTPS, version and preflight.")

    def sign(data: bytes, *usages: str) -> dict[str, Any]:
        document = {
            "content": base64.b64encode(data).decode(),
            "contentType": "data",
            "selector": {"keyusages": usages},
        }
        reply: dict[str, Any] = json.loads(
            request(context, port, origin, "POST", json.dumps(document).encode())
        )
        return reply

    nonce = os.urandom(32).hex()
    rejected = sign(f"https://other.test;{nonce}".encode(), "digitalSignature")
    if rejected.get("status") != "failed" or "signature" in rejected:
        raise SystemExit("Accepted a mismatched challenge.")
    challenge = f"{origin};{nonce}".encode()
    mixed = sign(challenge, "digitalSignature", "nonRepudiation")
    if mixed.get("reasonCode") != 400 or "signature" in mixed:
        raise SystemExit("Accepted a mixed selector.")
    print("PASS. Rejected origin mismatch and mixed roles.")
    auth = verify(folder, sign(challenge, "digitalSignature"), challenge)
    document = b"RefineID synthetic SCS document"
    qualified = verify(folder, sign(document, "nonRepudiation"), document)
    if auth == qualified:
        raise SystemExit("Virtual keys share a role.")
    print("PASS. Verified separate authentication and document signatures.")
    transaction = Path(__file__).with_name("TestIpadScsTransaction.mjs").resolve()
    outcome = subprocess.run(
        ["node", str(transaction), str(port), origin],
        cwd=folder,
        capture_output=True,
        timeout=30,
        check=False,
    )
    if outcome.returncode:
        raise SystemExit("Failed to verify the two-step SCS transaction.")
    print("PASS. Verified begin, authentication, detached CMS and replay rejection.")
    return auth, qualified


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--safari",
        action="store_true",
        help="trust the disposable one-day loopback CA on the test iPad and use Safari",
    )
    safari = parser.parse_args().safari
    os.umask(0o077)
    device = ipad()
    app = Path(run("xcrun", "simctl", "get_app_container", device, BUNDLE, "data").decode().strip())
    fixture = app / "tmp" / "fi.refineid.scs-test"
    with tempfile.TemporaryDirectory() as work, socket.socket() as site, socket.socket() as service:
        folder = Path(work)
        site.bind((HOST, 0))
        service.bind((HOST, PORT if safari else 0))
        port = service.getsockname()[1]
        site_port = site.getsockname()[1]
        context = issue(folder)
        if not safari:
            (folder / "server.key").unlink()
        fixture.mkdir(mode=0o700)
        try:
            shutil.move(folder / "server.p12", fixture / "server.p12")
            (fixture / "ports.json").write_text(
                json.dumps({"sitePort": site_port, "servicePort": port, "safari": safari})
            )
            service.close()
            run(
                "xcrun",
                "simctl",
                "launch",
                "--terminate-running-process",
                device,
                BUNDLE,
                "--test-ipad-scs",
            )
            keys = check(context, port, f"https://{HOST}:{site_port}", folder)
            if safari:
                site.close()
                exercise(run, device, folder, site_port, keys, verify)
        finally:
            shutil.rmtree(fixture, ignore_errors=True)
            run("xcrun", "simctl", "launch", "--terminate-running-process", device, BUNDLE)


if __name__ == "__main__":
    try:
        main()
    except (
        OSError,
        subprocess.TimeoutExpired,
        ValueError,
        KeyError,
        TypeError,
        http.client.HTTPException,
    ) as error:
        raise SystemExit(f"Simulator test failed ({type(error).__name__}).") from None
