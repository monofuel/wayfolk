"use strict";
// Browser side of Wayfolk voice: pairing, microphone turns as 16 kHz PCM16,
// transcript display and ordered playback of the bot's spoken replies.

const TokenKey = "wayfolkVoiceToken";
const VolumeKey = "wayfolkVoiceVolume";
const DefaultVolumePct = 150;
const TargetRate = 16000;
const SilenceCommitMs = 900;
const MaxTurnMs = 28000;
const PreRollFrames = 8;
const MaxTextBytes = 500;
const MeterBars = 40;
const MeterFloorDb = -60;
const MeterCeilDb = -10;
const MeterStaleMs = 500;
const MeterReducedMs = 250;
const MeterAriaMs = 250;
const MaxLogLines = 50;
const MaxReadingLines = 200;
const FollowSlackPx = 48;

const $ = (id) => document.getElementById(id);
let token = localStorage.getItem(TokenKey) || "";
let socket = null;
let state = "";
let epoch = 0;
let retryMs = 1000;
let expiresAt = 0;
let audioEpoch = -1;
let audioFormat = "wav";
let audioSampleRate = 24000;
let audioCtx = null;
let outputGain = null;
let volumePct = (() => {
  const saved = Number(localStorage.getItem(VolumeKey));
  return Number.isFinite(saved) && saved >= 50 && saved <= 250 ? saved : DefaultVolumePct;
})();
let playAt = 0;
let playing = [];
// Local playback lifetime also guards async decode across Unpair/expiry and
// a later pairing whose server speech epoch starts again at the same value.
let playbackGeneration = 0;
let decodeChain = Promise.resolve();
let mic = null;
// Recent microphone RMS per capture callback, oldest at `head`.
const meter = { levels: new Float32Array(MeterBars), head: 0, at: 0, frame: 0, key: "", drawnAt: 0, ariaAt: 0, ariaLabel: "Mic off" };
const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)");

function show(name) {
  for (const id of ["waiting", "expired", "paired"]) $(id).hidden = id !== name;
}

let waitTimer = null;
let waitStartedAt = 0;

function clearWaitTimer() {
  if (waitTimer) {
    clearInterval(waitTimer);
    waitTimer = null;
  }
  waitStartedAt = 0;
}

function startWaitTimer(botName) {
  clearWaitTimer();
  waitStartedAt = Date.now();
  status("Waiting for " + botName + "…", true);
  waitTimer = setInterval(() => {
    const sec = Math.floor((Date.now() - waitStartedAt) / 1000);
    if (sec >= 15) {
      status("Still waiting for first token (" + sec + "s — model may be stalled)", true);
    } else if (sec >= 5) {
      status("Waiting for first token (" + sec + "s)…", true);
    }
  }, 1000);
}

function status(text, busy = false) {
  $("status").textContent = text || "";
  const sp = $("spinner");
  if (sp) sp.hidden = !busy;
}

function log(kind, text) {
  // Oldest line first. Follow new lines only when the reader is already at
  // the bottom. While they read older lines, keep the line at the top of the
  // box in place and postpone trimming to the shorter limit.
  const box = $("log");
  const follow = box.scrollHeight - box.scrollTop - box.clientHeight <= FollowSlackPx;
  const edge = box.getBoundingClientRect().top;
  const anchor = follow ? null : [...box.children].find((l) => l.getBoundingClientRect().bottom > edge);
  const anchorTop = anchor ? anchor.getBoundingClientRect().top : 0;
  const line = document.createElement("div");
  line.className = kind;
  line.textContent = text;
  box.append(line);
  // While reading, trim in one batch: each scroll correction can round by a
  // fraction of a pixel, so correcting once per batch keeps the line steady.
  // If the batch removed the line being read, show the oldest retained line.
  if (box.children.length > (follow ? MaxLogLines : MaxReadingLines)) {
    const keep = follow ? MaxLogLines : MaxReadingLines - MaxLogLines;
    while (box.children.length > keep) box.firstElementChild.remove();
  }
  if (follow) box.scrollTop = box.scrollHeight;
  else if (anchor && anchor.isConnected) box.scrollTop += anchor.getBoundingClientRect().top - anchorTop;
  else if (anchor) box.scrollTop = 0;
}

function context() {
  if (!audioCtx) {
    audioCtx = new AudioContext();
    outputGain = audioCtx.createGain();
    outputGain.gain.value = volumePct / 100;
    const limiter = audioCtx.createDynamicsCompressor();
    limiter.threshold.value = -6;
    limiter.knee.value = 6;
    limiter.ratio.value = 6;
    limiter.attack.value = 0.003;
    limiter.release.value = 0.1;
    outputGain.connect(limiter);
    limiter.connect(audioCtx.destination);
  }
  if (audioCtx.state === "suspended") audioCtx.resume();
  return audioCtx;
}

function setVolumePct(pct) {
  volumePct = Math.max(50, Math.min(250, Math.round(pct)));
  localStorage.setItem(VolumeKey, String(volumePct));
  if (outputGain && audioCtx) outputGain.gain.setValueAtTime(volumePct / 100, audioCtx.currentTime);
  if ($("volume")) $("volume").value = String(volumePct);
  if ($("volumeVal")) $("volumeVal").textContent = volumePct + "%";
}

function stopPlayback() {
  playbackGeneration += 1;
  for (const source of playing) { try { source.stop(); } catch (e) { /* already ended */ } }
  playing = [];
  playAt = 0;
}

function interrupt() {
  // Speaking or typing cancels speech only; the server keeps any physical work.
  epoch += 1;
  stopPlayback();
}

function playWav(data, forEpoch) {
  if (!audioCtx || !token || state !== "paired") return;
  const generation = playbackGeneration;
  decodeChain = decodeChain.then(async () => {
    let buffer;
    try { buffer = await audioCtx.decodeAudioData(data); } catch (e) { return; }
    if (forEpoch !== epoch || generation !== playbackGeneration) return;
    const source = audioCtx.createBufferSource();
    source.buffer = buffer;
    source.connect(outputGain || audioCtx.destination);
    playAt = Math.max(playAt, audioCtx.currentTime + 0.05);
    source.start(playAt);
    playAt += buffer.duration;
    playing.push(source);
    source.onended = () => { playing = playing.filter((s) => s !== source); };
  });
}

function playPcm(data, sampleRate, forEpoch) {
  if (!audioCtx || !token || state !== "paired") return;
  const count = Math.floor(data.byteLength / 2);
  if (count <= 0) return;
  const generation = playbackGeneration;
  const rate = sampleRate > 0 ? sampleRate : 24000;
  decodeChain = decodeChain.then(() => {
    if (forEpoch !== epoch || generation !== playbackGeneration) return;
    const samples = new Int16Array(data, 0, count);
    const buffer = audioCtx.createBuffer(1, count, rate);
    const channel = buffer.getChannelData(0);
    for (let i = 0; i < count; i++) channel[i] = samples[i] / 32768;
    const source = audioCtx.createBufferSource();
    source.buffer = buffer;
    source.connect(outputGain || audioCtx.destination);
    playAt = Math.max(playAt, audioCtx.currentTime + 0.03);
    source.start(playAt);
    playAt += buffer.duration;
    playing.push(source);
    source.onended = () => { playing = playing.filter((s) => s !== source); };
  });
}

function send(message) {
  if (!socket || socket.readyState !== WebSocket.OPEN) return false;
  try { socket.send(message); return true; } catch (e) { return false; }
}

function applyState(message) {
  state = message.state;
  if (state === "waiting") {
    $("command").textContent = message.command;
    expiresAt = Date.now() + message.expiresIn * 1000;
    epoch = message.epoch;
    show("waiting");
  } else if (state === "pairing") {
    // The code was accepted in game; the server reports paired once saved.
    epoch = message.epoch;
    show("waiting");
    $("expires").textContent = "";
    status("Code accepted; saving the pairing with " + message.bot + "…");
  } else if (state === "paired") {
    $("bot").textContent = message.bot;
    $("player").textContent = message.player;
    epoch = message.epoch;
    show("paired");
    status("");
  } else {
    token = "";
    localStorage.removeItem(TokenKey);
    stopMic();
    stopPlayback();
    show("expired");
    if (socket) socket.close();
  }
}

function onMessage(event) {
  if (typeof event.data !== "string") {
    const forEpoch = audioEpoch;
    const fmt = audioFormat;
    const rate = audioSampleRate;
    audioEpoch = -1;
    if (forEpoch === epoch) {
      if (fmt === "pcm") playPcm(event.data, rate, forEpoch);
      else playWav(event.data, forEpoch);
    }
    return;
  }
  const message = JSON.parse(event.data);
  if (message.type === "state") { clearWaitTimer(); applyState(message); }
  else if (message.type === "heard") {
    if (message.text) {
      log("you", "You: " + message.text);
      const botName = ($("bot") && $("bot").textContent) || "AI";
      startWaitTimer(botName);
    } else {
      clearWaitTimer();
      status("I didn't catch that.");
    }
  } else if (message.type === "reply") {
    clearWaitTimer();
    log("bot", message.bot + ": " + message.text);
    status("");
  } else if (message.type === "audio") {
    clearWaitTimer();
    audioEpoch = message.epoch;
    audioFormat = message.format || "wav";
    audioSampleRate = message.sampleRate || 24000;
  } else if (message.type === "status") {
    clearWaitTimer();
    if (message.status === "transcribing") status("Transcribing…", true);
    else status(message.status, !!message.status);
  } else if (message.type === "error") {
    clearWaitTimer();
    log("note", message.error);
    status("");
  }
}

function connect() {
  if (!token) { show("expired"); return; }
  const url = new URL("ws", location.href);
  url.protocol = location.protocol === "https:" ? "wss:" : "ws:";
  const connection = new WebSocket(url);
  socket = connection;
  connection.binaryType = "arraybuffer";
  connection.onopen = () => {
    if (socket !== connection) return;
    retryMs = 1000;
    send(JSON.stringify({ type: "auth", token }));
  };
  connection.onmessage = (event) => { if (socket === connection) onMessage(event); };
  connection.onclose = () => {
    // A previous session may finish closing after a new pairing connects.
    // Only the current connection can change its state or schedule a retry.
    if (socket !== connection) return;
    socket = null;
    if (!token) return;
    status("Reconnecting…");
    const retryToken = token;
    setTimeout(() => { if (!socket && token === retryToken) connect(); }, retryMs);
    retryMs = Math.min(retryMs * 2, 30000);
  };
}

async function newSession() {
  const response = await fetch("api/sessions", { method: "POST" });
  if (!response.ok) { status("The voice service is unavailable."); return; }
  const body = await response.json();
  token = body.token;
  localStorage.setItem(TokenKey, token);
  applyState(body);
  connect();
}

function downsample(input, rate, carry) {
  // Average source samples into 16 kHz bins; `carry` keeps the fractional
  // position and partial bin between callbacks.
  const ratio = rate / TargetRate;
  const out = [];
  for (let i = 0; i < input.length; i++) {
    carry.sum += input[i];
    carry.count += 1;
    carry.pos += 1;
    if (carry.pos >= ratio) {
      out.push(carry.sum / carry.count);
      carry.pos -= ratio;
      carry.sum = 0;
      carry.count = 0;
    }
  }
  const pcm = new Int16Array(out.length);
  let energy = 0;
  for (let i = 0; i < out.length; i++) {
    const v = Math.max(-1, Math.min(1, out[i]));
    pcm[i] = v < 0 ? v * 0x8000 : v * 0x7fff;
    energy += v * v;
  }
  return { pcm, rms: Math.sqrt(energy / Math.max(1, out.length)) };
}

function meterInput(rms) {
  // Runs in the capture callback and only records the level, so capture never
  // waits on drawing and keeps its pace while animation frames are paused.
  meter.levels[meter.head] = rms;
  meter.head = (meter.head + 1) % MeterBars;
  meter.at = performance.now();
}

function meterScale(rms) {
  const db = 20 * Math.log10(Math.max(rms, 1e-6));
  return Math.max(0, Math.min(1, (db - MeterFloorDb) / (MeterCeilDb - MeterFloorDb)));
}

function drawMeter(now) {
  // Local input level only: it says nothing about what the server received.
  const track = mic ? mic.stream.getAudioTracks()[0] : null;
  const signal = !!track && track.readyState === "live" && !track.muted && now - meter.at < MeterStaleMs;
  let label = "Mic on";
  if (!mic) label = "Mic off";
  else if (!signal) label = "No mic signal";
  else if (!socket || socket.readyState !== WebSocket.OPEN) label = "Not sending";
  const gauge = reducedMotion.matches;
  if (gauge && signal && now - meter.drawnAt < MeterReducedMs) return;
  const key = meter.head + "|" + label + "|" + gauge;
  if (key === meter.key) return;
  meter.key = key;
  meter.drawnAt = now;
  const current = signal ? meterScale(meter.levels[(meter.head + MeterBars - 1) % MeterBars]) : 0;
  const bars = $("bars").children;
  $("bars").classList.toggle("gauge", gauge);
  for (let i = 0; i < MeterBars; i++) {
    if (gauge) {
      bars[i].style.height = "";
      bars[i].classList.toggle("on", current >= (i + 0.5) / MeterBars);
    } else {
      const level = signal ? meterScale(meter.levels[(meter.head + i) % MeterBars]) : 0;
      bars[i].style.height = (6 + level * 94).toFixed(1) + "%";
      bars[i].classList.remove("on");
    }
  }
  $("meter").classList.toggle("off", !signal);
  $("meterState").textContent = label;
  const value = Math.round(current * 100);
  const text = signal ? label + ", level " + value + "%" : label;
  // The meter is not a live region: screen readers read these values when
  // they reach it. State changes update at once; level-only changes are rate limited.
  if (text !== $("meter").getAttribute("aria-valuetext") && (now - meter.ariaAt >= MeterAriaMs || label !== meter.ariaLabel)) {
    meter.ariaAt = now;
    meter.ariaLabel = label;
    $("meter").setAttribute("aria-valuenow", String(value));
    $("meter").setAttribute("aria-valuetext", text);
  }
}

function meterLoop(now) {
  meter.frame = 0;
  drawMeter(now);
  if (mic) meter.frame = requestAnimationFrame(meterLoop);
}

async function startMic() {
  const ctx = context();
  const stream = await navigator.mediaDevices.getUserMedia({
    audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true, channelCount: 1 },
  });
  const source = ctx.createMediaStreamSource(stream);
  const processor = ctx.createScriptProcessor(2048, 1, 1);
  // The processor must reach the destination to run; a zero gain keeps the
  // microphone out of the speakers and out of the next capture.
  const sink = ctx.createGain();
  sink.gain.value = 0;
  const carry = { sum: 0, count: 0, pos: 0 };
  const vad = { floor: 0.01, loud: 0, peakRms: 0, inTurn: false, silentMs: 0, turnMs: 0, preRoll: [] };
  processor.onaudioprocess = (event) => {
    const track = stream.getAudioTracks()[0];
    if (!track || track.readyState !== "live" || track.muted) {
      if (vad.inTurn) {
        vad.inTurn = false;
        vad.loud = 0;
        vad.peakRms = 0;
        send(JSON.stringify({ type: "cancel" }));
      }
      meterInput(0);
      return;
    }
    const { pcm, rms } = downsample(event.inputBuffer.getChannelData(0), ctx.sampleRate, carry);
    meterInput(rms);
    const frameMs = (pcm.length / TargetRate) * 1000;
    // Barge-in over our own playback needs clearly louder speech than residue
    // that echo cancellation leaves behind.
    const threshold = Math.max(0.035, vad.floor * 4) * (playing.length > 0 ? 2.5 : 1);
    if (!vad.inTurn) {
      vad.floor = vad.floor * 0.95 + rms * 0.05;
      vad.preRoll.push(pcm);
      if (vad.preRoll.length > PreRollFrames) vad.preRoll.shift();
      vad.loud = rms > threshold ? vad.loud + 1 : 0;
      if (vad.loud >= 3) {
        vad.inTurn = true;
        vad.silentMs = 0;
        vad.turnMs = 0;
        vad.peakRms = rms;
        interrupt();
        send(JSON.stringify({ type: "start" }));
        for (const frame of vad.preRoll) send(frame.buffer);
        vad.preRoll = [];
        status("Hearing you…");
      }
      return;
    }
    send(pcm.buffer);
    if (rms > vad.peakRms) vad.peakRms = rms;
    vad.turnMs += frameMs;
    vad.silentMs = rms < threshold * 0.6 ? vad.silentMs + frameMs : 0;
    if (vad.silentMs >= SilenceCommitMs || vad.turnMs >= MaxTurnMs) {
      const strongEnough = vad.peakRms >= 0.045;
      vad.inTurn = false;
      vad.loud = 0;
      vad.peakRms = 0;
      send(JSON.stringify({ type: strongEnough ? "commit" : "cancel" }));
    }
  };
  source.connect(processor);
  processor.connect(sink);
  sink.connect(ctx.destination);
  mic = { stream, source, processor, sink, vad };
  $("mic").setAttribute("aria-pressed", "true");
  $("mic").textContent = "Mute microphone";
  if (!meter.frame) meter.frame = requestAnimationFrame(meterLoop);
}

function stopMic() {
  if (!mic) return;
  if (mic.vad.inTurn) { interrupt(); send(JSON.stringify({ type: "cancel" })); }
  mic.processor.onaudioprocess = null;
  mic.source.disconnect();
  mic.processor.disconnect();
  mic.sink.disconnect();
  for (const track of mic.stream.getTracks()) track.stop();
  mic = null;
  $("mic").setAttribute("aria-pressed", "false");
  $("mic").textContent = "Start microphone";
  cancelAnimationFrame(meter.frame);
  meter.frame = 0;
  meter.levels.fill(0);
  meter.at = 0;
  drawMeter(performance.now());
}

$("mic").onclick = async () => {
  if (mic) { stopMic(); return; }
  try { await startMic(); } catch (e) { status("Microphone unavailable: " + e.message); }
};

$("typed").onsubmit = (event) => {
  event.preventDefault();
  const text = $("text").value.trim();
  if (!text) return;
  // The server limit counts UTF-8 bytes; refuse here without touching the
  // speech epoch so the two sides stay in step.
  if (new TextEncoder().encode(text).length > MaxTextBytes) {
    status("That message is too long to send; please shorten it.");
    return;
  }
  if (!socket || socket.readyState !== WebSocket.OPEN) {
    status("You're disconnected. Your message is still here; send it after reconnecting.");
    return;
  }
  context();
  if (!send(JSON.stringify({ type: "text", text }))) {
    status("That message wasn't sent. Your text is still here; try again after reconnecting.");
    return;
  }
  // WebSocket delivery is asynchronous: update the local speech epoch before
  // any reply event can run, but only after this input was queued for sending.
  interrupt();
  const botName = ($("bot") && $("bot").textContent) || "AI";
  status(botName + " is thinking…", true);
  $("text").value = "";
};

$("disconnect").onclick = async () => {
  stopMic();
  stopPlayback();
  const old = token;
  token = "";
  localStorage.removeItem(TokenKey);
  if (socket) socket.close();
  await fetch("api/session", { method: "DELETE", headers: { Authorization: "Bearer " + old } });
  show("expired");
};

$("newCode").onclick = () => { newSession(); };
$("copy").onclick = () => { navigator.clipboard.writeText($("command").textContent); };
if ($("volume")) {
  setVolumePct(volumePct);
  $("volume").oninput = (event) => { setVolumePct(Number(event.target.value)); };
}

setInterval(() => {
  if (state !== "waiting") return;
  const left = Math.max(0, Math.round((expiresAt - Date.now()) / 1000));
  $("expires").textContent = left > 0 ? "Code expires in " + left + " s." : "Code expired.";
  if (left === 0) applyState({ state: "expired" });
}, 1000);

for (let i = 0; i < MeterBars; i++) $("bars").appendChild(document.createElement("span"));
drawMeter(performance.now());

if (token) connect(); else newSession();
