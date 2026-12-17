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
  console.log("Destination", await pc.locator(".destination").allTextContents())
  await shot(pc, "desktop");
  await pc.locator(".text").click();
  await shot(pc, "help");
  await pc.locator(".x").click();
  await pc.locator(".overlay").waitFor({ state: "detached", timeout: 3000 });
  await pc.locator(".output").click();
  await shot(pc, "outputs");
  await pc.locator(".menu button").first().click();
  assert.equal(new URL(url).hash,"")
  await pc.getByText("Updates",{exact:true}).click()
  await pc.locator(".updates p").filter({hasNotText:"Checking"}).waitFor({timeout:15000})
  console.log("Update check:",await pc.locator(".updates p").innerText())
  await shot(pc,"updates")
  await pc.getByText("Connection",{exact:true}).click()
  await page.goto(url)
  await page.locator(".mic").waitFor();
  await page.evaluate(() => document.fonts.ready);
  await shot(page, "phone");
  await page.locator(".inputs").click()
  await page.locator(".choices button").nth(1).waitFor({timeout:3000})
  await shot(page,"inputs")
  await page.locator(".choices button").nth(1).click()
  await page.locator(".filters").click()
  assert.equal(await page.getByRole("switch").count(),3)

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
  await pc.locator(".request").waitFor({timeout:4000})
  const code=(await page.locator(".pair-code").innerText()).split(" ")[1]
  assert.ok((await pc.locator(".request b").innerText()).includes(code))
  await shot(pc,"approval")
  await shot(page,"confirm")
  await pc.locator(".request .allow").click()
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
  await page.locator(".filters").click()
  await shot(page,"live-filters")
  for(const toggle of await page.getByRole("switch").all()){
    await toggle.click()
    await page.waitForFunction(()=>!document.querySelector(".switch").disabled)
    assert.equal(await toggle.getAttribute("aria-checked"),"false")
  }
  await page.locator(".inputs").click()
  await page.locator(".choices button").first().click()
  await page.locator(".choices").waitFor({state:"detached",timeout:3000})
  assert.equal(await page.locator(".inputs").innerText(),"Default microphone")
  await page.locator(".mic").click();
  await pc.getByText("Muted").waitFor({ timeout: 3000 });
  await page.locator(".filters").click()
  await page.getByRole("switch").first().click()
  await shot(page, "muted");
  assert.equal(await pc.locator("h1").innerText(),"Muted")
  assert.equal(await page.locator(".error").count(),0)
  await page.locator(".mic").click();
  await pc.locator(".action").click();
  await page.getByText("Start microphone").waitFor({ timeout: 3000 });

  await page.locator(".mic").click();
  await pc.getByText("Microphone live").waitFor({ timeout: 4000 });
  await pc.getByText("Devices",{exact:true}).click()
  const peer=pc.locator(".manage .peer").filter({hasText:code})
  await peer.getByText("Connected").waitFor({timeout:3000})
  await shot(pc,"devices")
  await peer.locator(".block").click()
  await page.getByText("Start microphone").waitFor({timeout:3000})
  await page.reload()
  await page.locator(".mic").click()
  await page.getByText(/Access denied/).waitFor({timeout:4000})
  await shot(pc,"blocked")
  await peer.locator(".allow").click()
  await page.locator(".mic").click()
  await peer.getByText("Connected").waitFor({timeout:4000})
  await peer.getByText("Disconnect").click()
  await page.getByText("Start microphone").waitFor({timeout:3000})
  await pc.getByText("Connection",{exact:true}).click()
  await pc.locator(".code").waitFor({timeout:3000})
  console.log("Device approval, block, reload, unblock and disconnect passed")
  console.log("Audio received, mute, disconnect and reconnect passed");
} finally {
  await browser.close();
  await desktop.close();
}
