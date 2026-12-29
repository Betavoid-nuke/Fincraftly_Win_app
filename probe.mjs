// Clicks the landing page's buttons in real Chromium and times how long until the browser actually leaves the page.
import { chromium } from 'playwright';
const SITE = process.env.SITE || 'https://raclink.si/';
const scenarios = [
  { name: '10 Mbps, as is', mbps: 10, cpu: 1 },
  { name: '10 Mbps, video blocked', mbps: 10, cpu: 1, block: true },
  { name: '10 Mbps, slow PC (4x), as is', mbps: 10, cpu: 4 },
  { name: 'fast net, slow PC (6x), as is', mbps: 0, cpu: 6 },
  { name: 'fast net, slow PC (6x), video blocked', mbps: 0, cpu: 6, block: true },
];
const targets = [['Start free (hero)', 'main a:has-text("Start Free")'], ['Pricing link (hero)', 'main a[href="/pricing"]'], ['Docs (top bar)', 'header a[href="/documentation"], nav a[href="/documentation"]']];
const browser = await chromium.launch({ channel: 'chrome', headless: true }).catch(() => chromium.launch());
for (const s of scenarios) for (const [label, selector] of targets) for (const at of [2500, 9000]) {
  const context = await browser.newContext({ viewport: { width: 1920, height: 950 } });
  const page = await context.newPage();
  const cdp = await context.newCDPSession(page);
  await cdp.send('Network.enable');
  let mp4 = 0; const ids = new Set();
  cdp.on('Network.requestWillBeSent', (e) => { if (/\.mp4/.test(e.request.url)) ids.add(e.requestId); });
  cdp.on('Network.dataReceived', (e) => { if (ids.has(e.requestId)) mp4 += e.encodedDataLength || 0; });
  if (s.block) await cdp.send('Network.setBlockedURLs', { urls: ['*.mp4*'] });
  if (s.mbps) await cdp.send('Network.emulateNetworkConditions', { offline: false, latency: 60, downloadThroughput: s.mbps * 125000, uploadThroughput: 250000 });
  if (s.cpu > 1) await cdp.send('Emulation.setCPUThrottlingRate', { rate: s.cpu });
  const t0 = Date.now();
  await page.goto(SITE, { waitUntil: 'commit', timeout: 60000 });
  await page.waitForTimeout(Math.max(0, at - (Date.now() - t0)));
  const box = await page.locator(selector).first().boundingBox({ timeout: 20000 }).catch(() => null);
  if (!box) { console.log(`${s.name} | ${label} | at ${at} | not visible`); await context.close(); continue; }
  let left = null; page.on('framenavigated', (f) => { if (f === page.mainFrame() && left === null) left = Date.now(); });
  let docReq = null; page.on('request', (r) => { if (r.isNavigationRequest() && r.frame() === page.mainFrame() && docReq === null) docReq = Date.now(); });
  const click = Date.now();
  await page.mouse.click(box.x + box.width / 2, box.y + box.height / 2);
  const end = click + 60000; while (left === null && Date.now() < end) await page.waitForTimeout(20);
  console.log(`${s.name} | ${label} | clicked at ${((click - t0) / 1000).toFixed(1)}s | browser reacts after ${docReq ? docReq - click : '>60000'} ms | new page after ${left ? left - click : '>60000'} ms | video so far ${(mp4 / 1048576).toFixed(1)} MB`);
  await context.close();
}
await browser.close();
