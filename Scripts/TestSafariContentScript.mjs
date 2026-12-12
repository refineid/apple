#!/usr/bin/env node
// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.
//
// Exercises Sources/SafariExtension/content.js message origin, source, and
// action-allowlist filtering so the nosemgrep suppression on the message
// listener stays backed by an executable regression test.

import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const contentScriptPath = path.resolve(here, "../Sources/SafariExtension/content.js");
const source = fs.readFileSync(contentScriptPath, "utf8");

function loadHarness({ origin = "https://example.fi", isSecureContext = true } = {}) {
  const listeners = new Map();
  const posted = [];
  const runtimeMessages = [];

  const windowObj = {
    location: { origin },
    isSecureContext,
    setTimeout,
    clearTimeout,
    setInterval,
    clearInterval,
    addEventListener(type, fn) {
      if (!listeners.has(type)) listeners.set(type, []);
      listeners.get(type).push(fn);
    },
    removeEventListener(type, fn) {
      const list = listeners.get(type) || [];
      listeners.set(
        type,
        list.filter((item) => item !== fn)
      );
    },
    postMessage(message, targetOrigin) {
      posted.push({ message, targetOrigin });
    },
  };
  windowObj.window = windowObj;

  const browserObj = {
    runtime: {
      async sendMessage(payload) {
        runtimeMessages.push(payload);
        return { action: `${payload.action}-success`, version: "2.0.0" };
      },
    },
    i18n: {
      getMessage: () => "",
    },
  };

  const documentObj = {
    visibilityState: "visible",
    addEventListener() {},
    removeEventListener() {},
    createElement() {
      return {};
    },
  };

  const context = vm.createContext({
    window: windowObj,
    browser: browserObj,
    document: documentObj,
    Date,
    Promise,
    Set,
    Error,
  });
  vm.runInContext(source, context, { filename: contentScriptPath });

  const messageListeners = listeners.get("message") || [];
  assert.equal(messageListeners.length, 1, "expected exactly one message listener");

  return {
    windowObj,
    posted,
    runtimeMessages,
    async dispatch(event) {
      for (const listener of messageListeners) {
        await listener(event);
      }
    },
  };
}

async function runTests() {
  const origin = "https://example.fi";

  // 1. Foreign event.source is rejected.
  {
    const h = loadHarness({ origin });
    await h.dispatch({
      source: {},
      origin,
      data: { action: "web-eid:status" },
    });
    assert.equal(h.posted.length, 0, "foreign event.source must not postMessage");
    assert.equal(h.runtimeMessages.length, 0, "foreign event.source must not sendMessage");
  }

  // 2. Foreign event.origin is rejected.
  {
    const h = loadHarness({ origin });
    await h.dispatch({
      source: h.windowObj,
      origin: "https://attacker.example",
      data: { action: "web-eid:status" },
    });
    assert.equal(h.posted.length, 0, "foreign event.origin must not postMessage");
    assert.equal(h.runtimeMessages.length, 0, "foreign event.origin must not sendMessage");
  }

  // 3. Actions outside the allowlist, warnings, and response suffixes are rejected.
  const rejectedActions = [
    undefined,
    null,
    "",
    "other:status",
    "web-eid:warning",
    "web-eid:unknown",
    "web-eid:status-ack",
    "web-eid:authenticate-success",
    "web-eid:sign-failure",
  ];
  for (const action of rejectedActions) {
    const h = loadHarness({ origin });
    await h.dispatch({
      source: h.windowObj,
      origin,
      data: action === undefined ? {} : { action },
    });
    assert.equal(h.posted.length, 0, `rejected action ${String(action)} must not postMessage`);
    assert.equal(
      h.runtimeMessages.length,
      0,
      `rejected action ${String(action)} must not sendMessage`
    );
  }

  // 4. An accepted initial action sends -ack and forwards to browser.runtime.sendMessage.
  for (const action of [
    "web-eid:status",
    "web-eid:authenticate",
    "web-eid:get-signing-certificate",
    "web-eid:sign",
  ]) {
    const h = loadHarness({ origin });
    await h.dispatch({
      source: h.windowObj,
      origin,
      data: { action },
    });
    assert.equal(h.runtimeMessages.length, 1, `accepted action ${action} must forward to runtime`);
    assert.equal(h.runtimeMessages[0].action, action);
    assert.equal(h.posted.length, 2, `accepted action ${action} must post ack and response`);
    assert.equal(h.posted[0].message.action, `${action}-ack`);
    assert.equal(h.posted[0].targetOrigin, origin);
    assert.equal(h.posted[1].targetOrigin, origin);
    assert.equal(h.posted[1].message.action, `${action}-success`);
  }

  console.log("Safari content script message-filter tests passed.");
}

runTests().catch((error) => {
  console.error(error);
  process.exit(1);
});
