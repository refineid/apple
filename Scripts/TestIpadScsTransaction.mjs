// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

// An independent relying service for the virtual iPad SCS reader.
// All keys and payloads in this test are throwaway synthetic fixtures.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import {
  createCipheriv, createDecipheriv, createPublicKey, diffieHellman,
  generateKeyPairSync, randomBytes, sign, verify, X509Certificate,
} from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";
import { request } from "node:https";

const [port, origin] = process.argv.slice(2);
const ca = readFileSync("ca.pem");
const jwtCert = execFileSync("openssl", [
  "req", "-new", "-x509", "-nodes", "-days", "1", "-newkey", "ec",
  "-pkeyopt", "ec_paramgen_curve:prime256v1", "-keyout", "site.key",
  "-subj", "/CN=RefineID SCS Fixture", "-outform", "DER",
], { stdio: ["ignore", "pipe", "ignore"] });

function exchange(body, site = origin) {
  return new Promise((resolve, reject) => {
    const req = request({
      host: "127.0.0.1", port, ca, method: "POST", path: "/sign", agent: false,
      headers: {
        Host: "127.0.0.1:53952", Origin: site,
        "Content-Type": "application/jwt", "Content-Length": Buffer.byteLength(body),
      },
    }, (response) => {
      const chunks = [];
      response.on("data", (chunk) => chunks.push(chunk));
      response.on("end", () => {
        if (site !== origin) {
          resolve(response.statusCode);
        } else {
          resolve(Buffer.concat(chunks).toString());
        }
      });
      response.on("error", reject);
    });
    req.on("error", reject);
    req.setTimeout(5000, () => req.destroy(new Error("test timeout")));
    req.end(body);
  });
}

const encode = (value) => Buffer.from(JSON.stringify(value)).toString("base64url");
const decode = (segment) => JSON.parse(Buffer.from(segment, "base64url"));
const seal = (key, payload) => {
  const header = encode({ alg: "dir", enc: "A256GCM" });
  const iv = randomBytes(12);
  const cipher = createCipheriv("aes-256-gcm", key, iv);
  cipher.setAAD(Buffer.from(header));
  const body = Buffer.concat([cipher.update(JSON.stringify(payload)), cipher.final()]);
  return [header, "", iv.toString("base64url"), body.toString("base64url"),
    cipher.getAuthTag().toString("base64url")].join(".");
};

function open(key, compact) {
  const [header, empty, iv, text, tag] = compact.split(".");
  assert.equal(empty, "");
  assert.deepEqual(decode(header), { alg: "dir", enc: "A256GCM" });
  const cipher = createDecipheriv(
    "aes-256-gcm", key, Buffer.from(iv, "base64url"), { authTagLength: 16 },
  );
  cipher.setAAD(Buffer.from(header));
  cipher.setAuthTag(Buffer.from(tag, "base64url"));
  return JSON.parse(Buffer.concat([cipher.update(Buffer.from(text, "base64url")), cipher.final()]));
}

async function transaction(qualified, invalid = null) {
  const keys = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
  const serverKey = keys.publicKey.export({ type: "spki", format: "der" }).toString("base64");
  const input = encode({ alg: "ES256" }) + "." + encode({
    version: "1.3", serverKey, serverCert: jwtCert.toString("base64"),
    selector: { keyusages: [qualified ? "nonRepudiation" : "digitalSignature"] },
  });
  const signed = sign("sha256", Buffer.from(input), {
    key: readFileSync("site.key"), dsaEncoding: "ieee-p1363",
  });
  const begun = await exchange(input + "." + signed.toString("base64url"));
  const [header, body, signature] = begun.split(".");
  assert.equal(decode(header).alg, "ES384");
  const agreement = decode(body);
  const certificate = new X509Certificate(Buffer.from(agreement.chain[0], "base64"));
  const signer = { key: certificate.publicKey, dsaEncoding: "ieee-p1363" };
  assert(verify("sha384", Buffer.from(header + "." + body), signer, Buffer.from(signature, "base64url")));
  const key = diffieHellman({
    privateKey: keys.privateKey,
    publicKey: createPublicKey({ type: "spki", format: "der", key: Buffer.from(agreement.transaction, "base64") }),
  });
  const message = qualified ? randomBytes(80) :
    Buffer.from([origin, randomBytes(32).toString("hex"), serverKey].join(";"));
  const execute = seal(key, {
    version: "1.3", content: message.toString("base64"),
    signatureAlgorithm: invalid === "key" ? "RSA" : "ECDSA", hashAlgorithm: "SHA256",
    signatureType: qualified || invalid === "role" ? "cms-pades" : "signature",
  });
  assert.equal(await exchange(execute, "https://other.test"), 403);
  if (invalid) {
    const refusal = JSON.parse(await exchange(execute));
    assert.equal(refusal.status, "failed");
    assert.equal(refusal.reasonCode, 400);
    assert(!("signature" in refusal));
    return;
  }
  const result = open(key, await exchange(execute));
  assert.equal(result.status, "ok");
  assert.equal(result.chain[0], agreement.chain[0]);
  assert.equal(JSON.parse(await exchange(execute)).status, "failed");
  if (qualified) {
    writeFileSync("content.bin", message);
    writeFileSync("virtual.pem", certificate.toString());
    execFileSync("openssl", [
      "cms", "-verify", "-binary", "-inform", "DER", "-content", "content.bin",
      "-CAfile", "virtual.pem", "-purpose", "any", "-out", "verified.bin",
    ], { input: Buffer.from(result.signature, "base64"), stdio: ["pipe", "ignore", "pipe"] });
    assert(message.equals(readFileSync("verified.bin")));
  } else {
    assert(verify("sha256", message, signer, Buffer.from(result.signature, "base64")));
  }
}

try {
  await transaction(false, "role");
  await transaction(true, "key");
  await transaction(false);
  await transaction(true);
} catch {
  process.exitCode = 1;
}
