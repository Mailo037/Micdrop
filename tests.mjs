import { chromium } from "playwright";
import assert from "node:assert/strict";
import fs from "node:fs";
import vm from "node:vm";
let Processor;
vm.runInNewContext(fs.readFileSync("public/capture.js", "utf8"), {
  AudioWorkletProcessor: class {},
  registerProcessor: (_, c) => (Processor = c),
  sampleRate: 48000,
  Int16Array,
});
for (const rate of [44100, 48000, 96000]) {
  const capture = new Processor({ processorOptions: { rate } });
  let count = 0;
  capture.port = {
    postMessage(data) {
      assert.equal(data.byteLength, rate / 50);
      count++;
    },
  };
  for (let i = 0; i < 375; i++)
    capture.process([[new Float32Array(128).fill(0.25)]]);
  assert.ok(count >= 99 && count <= 100);
}
console.log("Audio packet tests passed");
if (!process.env.MICDROP_TEST_CDP) process.exit();
const desktop = await chromium.connectOverCDP(process.env.MICDROP_TEST_CDP);
const pc = desktop.contexts()[0].pages()[0];
const browser = await chromium.launch({
  executablePath: process.env.CHROME_BIN,
  args: [
    "--use-fake-device-for-media-stream",
    "--use-fake-ui-for-media-stream",
  ],
});
try {
  await pc.locator(".code img").waitFor({ timeout: 5000 });
  const url = await pc.evaluate(
    async () => (await window.__TAURI_INTERNALS__.invoke("status"))[0],
  );
  const page = await browser.newPage({
    ignoreHTTPSErrors: true,
    viewport: { width: 390, height: 844 },
  });
  page.on("pageerror", (e) => console.error(e.message));
  const shot = async (p, name) =>
    p
      .waitForTimeout(500)
      .then(() => p.screenshot({ path: "docs/" + name + ".png" }));
  await shot(pc, "desktop");
  await pc.locator(".text").click();
  await shot(pc, "help");
  await pc.locator(".x").click();
  await pc.locator(".overlay").waitFor({ state: "detached", timeout: 3000 });
  await pc.locator(".output").click();
  await shot(pc, "outputs");
  await pc.locator(".menu button").first().click();
  await page.goto(url.split("#")[0] + "#wrong-key");
  await page.locator(".mic").click();
  await page.getByText(/Disconnected/).waitFor({ timeout: 5000 });
  assert.equal(await pc.locator(".code").count(), 1);
  await page.goto(url);
  await page.reload();
  await page.locator(".mic").waitFor();
  await page.evaluate(() => document.fonts.ready);
  await shot(page, "phone");
  for (const toggle of await page.getByRole("switch").all()) {
    await toggle.click();
    assert.equal(await toggle.getAttribute("aria-checked"), "true");
  }
  await shot(page, "processing");
  const response = page.waitForResponse(
    (r) => r.url().endsWith("/speex.wasm"),
    { timeout: 8000 },
  );
  await page.locator(".mic").click();
  assert.ok((await response).ok());
  await page.waitForTimeout(1600);
  console.log(await page.locator("section").innerText());
  await shot(page, "live");
  await shot(pc, "receiving");
  assert.equal(await pc.locator("h1").innerText(), "Microphone live");
  await pc.waitForFunction(
    () =>
      [...document.querySelectorAll(".wave i")].some((i) => i.offsetHeight > 5),
    null,
    { timeout: 5000 },
  );
  await page.locator(".mic").click();
  await pc.getByText("Muted").waitFor({ timeout: 3000 });
  await shot(page, "muted");
  await page.locator(".mic").click();
  await pc.locator(".action").click();
  await page.getByText("Start microphone").waitFor({ timeout: 3000 });
  for (const toggle of await page.getByRole("switch").all())
    await toggle.click();
  await page.locator(".mic").click();
  await pc.getByText("Microphone live").waitFor({ timeout: 4000 });
  await page.locator(".action").click();
  await pc.locator(".code").waitFor({ timeout: 3000 });
  console.log("Audio received, mute, disconnect and reconnect passed");
} finally {
  await browser.close();
  await desktop.close();
}
