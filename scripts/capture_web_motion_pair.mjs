#!/usr/bin/env node

import { mkdir, readFile, writeFile } from "node:fs/promises";
import { basename, join, resolve } from "node:path";
import { createHash } from "node:crypto";
import { moduleSpecifier } from "./component_browser_helpers.mjs";

const [scenarioPath, outputPath, ...extra] = process.argv.slice(2);
if (!scenarioPath || !outputPath || extra.length) {
  throw new Error("Usage: node scripts/capture_web_motion_pair.mjs scenario.json output-directory");
}
const scenarioText = await readFile(scenarioPath, "utf8");
const scenario = JSON.parse(scenarioText);
const output = resolve(outputPath);
const viewport = scenario.viewport ?? { width: 1440, height: 1000 };
const durationMs = scenario.durationMs ?? 600;
const theme = scenario.theme ?? "light";
const reducedMotion = scenario.reducedMotion ?? "no-preference";
const captureMode = scenario.captureMode ?? "surface";
const clip = scenario.clip;
if (![viewport.width, viewport.height].every((side) => Number.isInteger(side) && side > 0 && side <= 2560)
    || !Number.isInteger(durationMs) || durationMs < 50 || durationMs > 5000
    || !["light", "dark"].includes(theme) || !["reduce", "no-preference"].includes(reducedMotion)
    || !["surface", "screencast"].includes(captureMode)) {
  throw new Error("Use a positive viewport up to 2560 px, durationMs 50–5000, and valid theme, motion and capture mode.");
}
if (clip && (captureMode !== "surface" || ![clip.x, clip.y, clip.width, clip.height].every(Number.isInteger)
    || clip.x < 0 || clip.y < 0 || clip.width <= 0 || clip.height <= 0
    || clip.x + clip.width > viewport.width || clip.y + clip.height > viewport.height)) {
  throw new Error("A clip must lie inside the viewport and uses surface mode.");
}

const { chromium } = await import(moduleSpecifier(process.env.PLAYWRIGHT_MODULE || "playwright"));
const browser = await chromium.launch({
  executablePath: process.env.PLAYWRIGHT_EXECUTABLE_PATH || undefined,
  headless: true,
});
const sides = ["local", "reference"];

function element(page, target) {
  if (!target || Boolean(target.selector) === Boolean(target.role)) {
    throw new Error("Each locator needs either selector or role (optionally with name).");
  }
  const locator = target.selector
    ? page.locator(target.selector)
    : page.getByRole(target.role, { name: target.name, exact: true });
  return target.index === undefined ? locator : locator.nth(target.index);
}

async function recordSurface(session, page, frames, act) {
  const clock = () => page.evaluate(() => performance.timeOrigin + performance.now());
  const sample = async () => {
    const requested = await clock();
    const { data } = await session.send("Page.captureScreenshot", {
      format: "png",
      fromSurface: true,
      optimizeForSpeed: true,
      ...(clip ? { clip: { ...clip, scale: 1 } } : {}),
    });
    const returned = await clock();
    frames.push({ data, epochMs: (requested + returned) / 2, window: [requested, returned] });
  };
  await sample();
  await act();
  const deadline = performance.now() + durationMs;
  do {
    await sample();
  } while (performance.now() < deadline);
}

async function recordScreencast(session, page, frames, act) {
  let resolveFirstFrame;
  const firstFrame = new Promise((resolve) => { resolveFirstFrame = resolve; });
  session.on("Page.screencastFrame", ({ data, metadata, sessionId }) => {
    if (Number.isFinite(metadata.timestamp)) {
      frames.push({ epochMs: metadata.timestamp * 1000, data });
      resolveFirstFrame();
    }
    // Acknowledge before any image encoding or disk write can back up the capture.
    void session.send("Page.screencastFrameAck", { sessionId }).catch(() => {});
  });
  await session.send("Page.startScreencast", { format: "png", everyNthFrame: 1 });
  let timer;
  try {
    await Promise.race([
      firstFrame,
      new Promise((_, reject) => {
        timer = setTimeout(() => reject(new Error("No original compositor frame.")), 3000);
      }),
    ]);
    // Leave a measurable pre-input interval between the first swap and the action.
    await page.waitForTimeout(100);
    await act();
    await page.waitForTimeout(durationMs);
  } finally {
    clearTimeout(timer);
    await session.send("Page.stopScreencast");
  }
}

async function record(side) {
  const target = scenario[side];
  const url = new URL(target.url);
  if (!["http:", "https:"].includes(url.protocol) || url.username || url.password) {
    throw new Error(`${side} must use HTTP or HTTPS without embedded credentials.`);
  }
  const context = await browser.newContext({ viewport, deviceScaleFactor: 1, colorScheme: theme, reducedMotion });
  try {
    if (target.localStorage) {
      await context.addInitScript(({ entries, origin }) => {
        if (window.top !== window || location.origin !== origin) return;
        for (const [key, value] of Object.entries(entries)) localStorage.setItem(key, value);
      }, { entries: target.localStorage, origin: url.origin });
    }
    const page = await context.newPage();
    const checkOrigin = () => {
      const current = new URL(page.url());
      if (current.origin !== url.origin || current.username || current.password) {
        throw new Error(`${side}: the top-level page left the requested origin or includes credentials.`);
      }
      return current.origin + current.pathname;
    };
    const response = await page.goto(url.href, { waitUntil: "load" }).catch(() => {
      throw new Error(`${side}: could not load the configured target.`);
    });
    if (!response?.ok()) throw new Error(`${side}: navigation returned HTTP ${response?.status()}.`);
    checkOrigin();
    if (target.ready) await element(page, target.ready).waitFor({ state: "visible" });
    for (const setup of target.setupClicks ?? []) {
      checkOrigin();
      await element(page, setup).click({ force: target.canvasInput === true });
    }
    checkOrigin();
    const trigger = element(page, target.trigger);
    await trigger.scrollIntoViewIfNeeded();
    await page.evaluate(() => document.fonts.ready);
    if (target.action === "press" && typeof target.key === "string" && target.key.length) await trigger.focus();
    else if (target.action === "click") {
      if (!target.canvasInput) await trigger.click({ trial: true });
    }
    else throw new Error(`${side} action must be click or press with a key.`);
    const box = await trigger.boundingBox();
    if (!box) throw new Error(`${side}: trigger is off screen.`);

    const inputEvents = target.action === "press" ? ["keydown", "keyup"] : ["pointerdown", "pointerup", "click"];
    await page.evaluate((eventTypes) => {
      globalThis.__motionPairInputs = [];
      for (const type of eventTypes) {
        window.addEventListener(type, (event) => {
          if (event.isTrusted) {
            globalThis.__motionPairInputs.push({
              type: event.type,
              epochMs: performance.timeOrigin + event.timeStamp,
            });
          }
        }, { capture: true });
      }
    }, inputEvents);

    const session = await context.newCDPSession(page);
    const frames = [];
    const act = async () => {
      checkOrigin();
      if (target.action === "press") await page.keyboard.press(target.key);
      else await page.mouse.click(box.x + box.width / 2, box.y + box.height / 2);
    };
    const acquire = captureMode === "surface" ? recordSurface : recordScreencast;
    await acquire(session, page, frames, act);
    const recordedPage = checkOrigin();
    const events = await page.evaluate(() => globalThis.__motionPairInputs);
    const start = events.find((event) => event.type === inputEvents[0])?.epochMs;
    if (!Number.isFinite(start)) throw new Error(`${side}: the page did not receive a trusted ${inputEvents[0]} event.`);
    const times = frames.map((frame) => frame.epochMs - start);
    if (!times.some((time) => time < 0) || !times.some((time) => time >= 0)) {
      throw new Error(`${side}: received ${frames.length} browser frames (${Math.min(...times).toFixed(1)} to ${Math.max(...times).toFixed(1)} ms relative to input), without an observation on both sides of the event.`);
    }
    if (target.expect) {
      await element(page, target.expect).waitFor({ state: target.expect.state ?? "visible", timeout: 5000 });
    }
    checkOrigin();
    const after = await page.screenshot({ animations: "allow", clip });
    checkOrigin();
    const directory = join(output, side);
    await mkdir(directory);
    const timeline = [];
    for (const [index, frame] of frames.sort((a, b) => a.epochMs - b.epochMs).entries()) {
      const name = `${String(index).padStart(4, "0")}.png`;
      await writeFile(join(directory, name), frame.data, "base64");
      const sample = { timeMs: frame.epochMs - start, file: `${side}/${name}` };
      if (frame.window) sample.windowMs = frame.window.map((epochMs) => epochMs - start);
      timeline.push(sample);
    }
    await writeFile(join(directory, "after.png"), after);
    const result = {
      url: recordedPage,
      events: events.map((event) => ({ type: event.type, timeMs: event.epochMs - start })),
      timeline,
      distinctAfterInput: new Set(frames.filter((frame) => (frame.window?.[0] ?? frame.epochMs) >= start)
        .map((frame) => frame.data)).size,
      after: `${side}/after.png`,
    };
    await writeFile(join(directory, "trace.json"), JSON.stringify(result, null, 2));
    return result;
  } finally {
    await context.close();
  }
}

try {
  await mkdir(output);
  const metadata = {
    scenario: basename(scenarioPath),
    scenarioSha256: createHash("sha256").update(scenarioText).digest("hex"),
    browser: browser.version(), viewport, clip, theme, reducedMotion, durationMs, captureMode,
  };
  for (const side of sides) {
    metadata[side] = await record(side);
    const { timeline, distinctAfterInput, url } = metadata[side];
    console.log(`${side}: ${timeline.length} ${captureMode} frames, ${distinctAfterInput} distinct after input, from ${url}`);
  }
  const data = JSON.stringify(metadata, null, 2);
  await writeFile(join(output, "trace.json"), data);
  const viewer = await readFile(new URL("./web_motion_pair_viewer.html", import.meta.url), "utf8");
  await writeFile(join(output, "comparison.html"), viewer.replace("__MOTION_TRACE__", () => data.replaceAll("<", "\\u003c")));
  console.log(join(output, "comparison.html"));
} finally {
  await browser.close();
}
