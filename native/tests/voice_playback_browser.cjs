"use strict";
// Isolated headless browser fixture. Synthetic transport/audio only; no real
// microphone, audio device, Minecraft, voice session or model endpoint is used.
const { chromium } = require("playwright");
const fs = require("fs");
const path = require("path");
const assert = require("assert/strict");
const root = path.resolve(__dirname, "../..");
const appFile = process.argv[2] || path.join(root, "native/voice/web/app.js");

async function fixture(browser) {
  const page = await browser.newPage();
  await page.route("http://wayfolk-playback.invalid/**", route => {
    const name = new URL(route.request().url()).pathname;
    if (name === "/app.js") return route.fulfill({ contentType: "text/javascript", body: fs.readFileSync(appFile, "utf8") });
    if (["/api/session", "/api/sessions"].includes(name)) return route.fulfill({ contentType: "application/json", body: JSON.stringify({ token: "isolated-not-a-real-token", state: "waiting", command: "fixture", epoch: 0, expiresIn: 300 }) });
    return route.fulfill({ contentType: "text/html", body: fs.readFileSync(path.join(root, "native/voice/web/index.html"), "utf8") });
  });
  await page.addInitScript(() => {
    window.proof = { starts: [], stops: 0, decodes: [], sent: [], epoch: 0, delayClose: false, closing: [], binary: [], tracksStopped: 0 };
    const node = () => ({ connect() {}, disconnect() {} });
    Object.defineProperty(navigator, "mediaDevices", { value: {
      getUserMedia: async () => ({ getTracks: () => [{ stop() { proof.tracksStopped++; } }] }),
    } });
    window.AudioContext = class {
      constructor() { this.state = "running"; this.currentTime = 0; this.destination = {}; this.sampleRate = 48000; }
      resume() { return Promise.resolve(); }
      createMediaStreamSource() { return node(); }
      createScriptProcessor() { window.capture = node(); return window.capture; }
      createGain() { return { ...node(), gain: { value: 0 } }; }
      decodeAudioData() { return new Promise(resolve => proof.decodes.push(resolve)); }
      createBufferSource() {
        return { connect() {}, start(at) { proof.starts.push(at); }, stop() { proof.stops++; } };
      }
    };
    window.WebSocket = class {
      static OPEN = 1;
      constructor() { this.readyState = 1; window.peer = this; proof.epoch = 0; setTimeout(() => this.onopen?.(), 0); }
      send(data) {
        if (typeof data !== "string") { proof.binary.push(data.byteLength); return; }
        const msg = JSON.parse(data); proof.sent.push(msg.type);
        if (["start", "text", "cancel"].includes(msg.type)) proof.epoch++;
      }
      close() { this.readyState = 3; if (proof.delayClose) proof.closing.push(this); else this.onclose?.(); }
    };
    window.deliverAudio = () => {
      peer.onmessage({ data: JSON.stringify({ type: "audio", epoch: proof.epoch }) });
      peer.onmessage({ data: new ArrayBuffer(8) });
    };
  });
  await page.goto("http://wayfolk-playback.invalid/");
  await page.waitForFunction(() => window.peer && proof.sent.includes("auth"));
  await page.evaluate(() => peer.onmessage({ data: JSON.stringify({ type: "state", state: "paired", bot: "Fixture", player: "Fixture", epoch: 0 }) }));
  // Normal typed UI establishes the browser's audio context. The fake peer
  // records the same speech epoch rule as the server, without sending a job.
  await page.locator("#text").fill("[Isolated browser fixture] hello");
  await page.locator("#typed").evaluate(form => form.requestSubmit());
  return page;
}

async function pending(page) {
  await page.evaluate(() => deliverAudio());
  await page.waitForFunction(() => proof.decodes.length === 1);
}

async function finishDecode(page) {
  await page.evaluate(() => proof.decodes.shift()({ duration: 0.1 }));
  await page.evaluate(() => new Promise(resolve => setTimeout(resolve, 0)));
}

async function main() {
  const browser = await chromium.launch({ headless: true, args: ["--mute-audio"] });
  let failed = false;
  const run = async (name, body) => {
    const page = await fixture(browser);
    try { await body(page); console.log("PASS " + name); }
    catch (error) { failed = true; console.log("FAIL " + name + ": " + error.message); }
    finally { await page.close(); }
  };
  try {
    await run("ordered current speech still plays", async page => {
      await pending(page); await finishDecode(page);
      await pending(page); await finishDecode(page);
      const proof = await page.evaluate(() => window.proof);
      assert.deepEqual(proof.starts, [0.05, 0.15000000000000002]);
    });
    await run("unpair drops audio whose decode finishes later", async page => {
      await pending(page);
      await page.click("#disconnect");
      await finishDecode(page);
      const proof = await page.evaluate(() => window.proof);
      assert.equal(proof.starts.length, 0, "audio started after Unpair ended the session");
      assert.equal(await page.locator("#expired").isVisible(), true);
    });
    await run("expired session drops audio whose decode finishes later", async page => {
      await pending(page);
      await page.evaluate(() => peer.onmessage({ data: JSON.stringify({ type: "state", state: "expired" }) }));
      await finishDecode(page);
      assert.equal(await page.evaluate(() => proof.starts.length), 0, "audio started after session expiry");
    });
    await run("unpaired late audio is ignored before decoding", async page => {
      await page.click("#disconnect");
      await page.evaluate(() => deliverAudio());
      await page.evaluate(() => new Promise(resolve => setTimeout(resolve, 0)));
      assert.equal(await page.evaluate(() => proof.decodes.length), 0);
      assert.equal(await page.evaluate(() => proof.starts.length), 0);
    });
    await run("new pairing cannot revive old decode with a reused epoch", async page => {
      await pending(page);
      await page.click("#disconnect");
      await page.click("#newCode");
      await page.waitForFunction(() => proof.sent.filter(x => x === "auth").length === 2);
      await page.evaluate(() => peer.onmessage({ data: JSON.stringify({ type: "state", state: "paired", bot: "NewFixture", player: "Fixture", epoch: 0 }) }));
      await page.locator("#text").fill("[Isolated browser fixture] new pairing");
      await page.locator("#typed").evaluate(form => form.requestSubmit());
      await finishDecode(page);
      assert.equal(await page.evaluate(() => proof.starts.length), 0);
      await pending(page); await finishDecode(page);
      assert.equal(await page.evaluate(() => proof.starts.length), 1);
    });
    await run("new typed turn drops old decode and permits new speech", async page => {
      await pending(page);
      await page.locator("#text").fill("[Isolated browser fixture] another turn");
      await page.locator("#typed").evaluate(form => form.requestSubmit());
      await finishDecode(page);
      assert.equal(await page.evaluate(() => proof.starts.length), 0);
      await pending(page); await finishDecode(page);
      assert.equal(await page.evaluate(() => proof.starts.length), 1);
      assert.deepEqual(await page.evaluate(() => proof.sent.filter(x => x === "text")), ["text", "text"]);
    });
    await run("late old close cannot drop a new paired request", async page => {
      await page.evaluate(() => { proof.delayClose = true; });
      await page.click("#disconnect");
      await page.click("#newCode");
      await page.waitForFunction(() => proof.sent.filter(x => x === "auth").length === 2);
      await page.evaluate(() => {
        peer.onmessage({ data: JSON.stringify({ type: "state", state: "paired", bot: "NewFixture", player: "Fixture", epoch: 0 }) });
        proof.closing.shift().onclose();
      });
      await page.locator("#text").fill("[Isolated browser fixture] useful new request");
      await page.locator("#typed").evaluate(form => form.requestSubmit());
      assert.equal(await page.evaluate(() => proof.sent.filter(x => x === "text").length), 2, "late old close silently dropped the new request");
    });
    await run("late old session state cannot expire a newer pairing", async page => {
      await page.evaluate(() => { proof.delayClose = true; });
      await page.click("#disconnect");
      await page.click("#newCode");
      await page.waitForFunction(() => proof.sent.filter(x => x === "auth").length === 2);
      await page.evaluate(() => {
        peer.onmessage({ data: JSON.stringify({ type: "state", state: "paired", bot: "NewFixture", player: "Fixture", epoch: 0 }) });
        proof.closing[0].onmessage({ data: JSON.stringify({ type: "state", state: "expired" }) });
      });
      assert.equal(await page.locator("#paired").isVisible(), true, "old session expired the current pairing");
      await page.locator("#text").fill("[Isolated browser fixture] still connected");
      await page.locator("#typed").evaluate(form => form.requestSubmit());
      assert.equal(await page.evaluate(() => proof.sent.filter(x => x === "text").length), 2);
    });
    await run("old reconnect timer cannot create an extra current connection", async page => {
      await page.evaluate(() => peer.close());
      await page.click("#disconnect");
      await page.click("#newCode");
      await page.waitForFunction(() => proof.sent.filter(x => x === "auth").length === 2);
      await page.evaluate(() => peer.onmessage({ data: JSON.stringify({ type: "state", state: "paired", bot: "NewFixture", player: "Fixture", epoch: 0 }) }));
      await page.waitForTimeout(1200);
      assert.equal(await page.evaluate(() => proof.sent.filter(x => x === "auth").length), 2);
    });
    await run("genuine connection loss still reconnects and sends new work", async page => {
      await page.evaluate(() => peer.close());
      await page.waitForFunction(() => proof.sent.filter(x => x === "auth").length === 2);
      await page.evaluate(() => peer.onmessage({ data: JSON.stringify({ type: "state", state: "paired", bot: "Fixture", player: "Fixture", epoch: 0 }) }));
      await page.locator("#text").fill("[Isolated browser fixture] after reconnect");
      await page.locator("#typed").evaluate(form => form.requestSubmit());
      assert.equal(await page.evaluate(() => proof.sent.filter(x => x === "text").length), 2);
    });
    await run("offline typed submission retains its unsent draft", async page => {
      const draft = "[Isolated browser fixture] keep this unsent draft";
      const result = await page.evaluate(text => {
        peer.close();
        document.getElementById("text").value = text;
        document.getElementById("typed").requestSubmit();
        return { draft: document.getElementById("text").value, status: document.getElementById("status").textContent,
          sent: proof.sent.filter(x => x === "text").length };
      }, draft);
      assert.equal(result.draft, draft, "disconnected submit erased the unsent message");
      assert.equal(result.sent, 1, "disconnected submit unexpectedly sent work");
      assert.ok(result.status.length > 0, "no visible explanation for unsent work");
    });
    await run("retained draft sends once after reconnect", async page => {
      const draft = "[Isolated browser fixture] retry this retained draft";
      await page.evaluate(text => {
        peer.close();
        document.getElementById("text").value = text;
        document.getElementById("typed").requestSubmit();
      }, draft);
      assert.equal(await page.locator("#text").inputValue(), draft, "retry draft was lost before reconnect");
      await page.waitForFunction(() => proof.sent.filter(x => x === "auth").length === 2);
      await page.evaluate(() => peer.onmessage({ data: JSON.stringify({ type: "state", state: "paired", bot: "Fixture", player: "Fixture", epoch: 0 }) }));
      await page.locator("#typed").evaluate(form => form.requestSubmit());
      assert.equal(await page.evaluate(() => proof.sent.filter(x => x === "text").length), 2);
      assert.equal(await page.locator("#text").inputValue(), "");
    });
    await run("normal capture still sends PCM and one committed turn", async page => {
      await page.click("#mic");
      await page.waitForFunction(() => window.capture && typeof capture.onaudioprocess === "function");
      await page.evaluate(() => {
        for (let i = 0; i < 27; i++) {
          const input = new Float32Array(2048).fill(i < 3 ? 0.1 : 0);
          capture.onaudioprocess({ inputBuffer: { getChannelData: () => input } });
        }
      });
      const flow = await page.evaluate(() => ({ starts: proof.sent.filter(x => x === "start").length,
        commits: proof.sent.filter(x => x === "commit").length, sizes: proof.binary }));
      assert.equal(flow.starts, 1);
      assert.equal(flow.commits, 1);
      assert.ok(flow.sizes.length >= 20 && flow.sizes.every(n => n > 0 && n <= 1366 && n % 2 === 0));
      await page.click("#mic");
      assert.equal(await page.evaluate(() => proof.tracksStopped), 1);
    });
  } finally { await browser.close(); }
  process.exitCode = failed ? 1 : 0;
}
main().catch(error => { console.error(error); process.exitCode = 1; });
