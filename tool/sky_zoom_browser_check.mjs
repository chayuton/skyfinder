// Temporary: opens the web app (the live site when BASE says so) in headless Chromium and drives the sky
// map's zoom with real input: a two-finger pinch and one-finger drags through
// the DevTools touch API, taps on the zoom buttons, and Ctrl + wheel with a
// mouse. The zoom level is read back from the reset chip's label in Flutter's
// semantics tree, and whether the page scrolled from where the + button sits.
// Screenshots are printed as base64. Removed again before merging.
import { chromium } from 'playwright';

const BASE = process.env.BASE || 'http://127.0.0.1:8080/';
const WHEN = '2026-12-16T14:30:00Z'; // 21:30 in Bangkok, a dark sky
const browser = await chromium.launch({
  args: ['--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist'],
});
const log = (...a) => console.log(...a);
let failures = 0;
const check = (label, ok, got) => {
  if (!ok) failures++;
  log(`${ok ? 'PASS' : 'FAIL'} ${label}${ok ? '' : ' :: ' + JSON.stringify(got).slice(0, 600)}`);
};
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

async function open(mobile) {
  const context = await browser.newContext(mobile
    ? { viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true, locale: 'th-TH', timezoneId: 'Asia/Bangkok' }
    : { viewport: { width: 700, height: 900 }, deviceScaleFactor: 1, locale: 'th-TH', timezoneId: 'Asia/Bangkok' });
  const page = await context.newPage();
  const errors = [];
  page.on('pageerror', (e) => errors.push('pageerror: ' + e.message));
  page.on('console', (m) => { if (m.type() === 'error') errors.push('console: ' + m.text()); });
  await page.clock.setFixedTime(new Date(WHEN));
  await page.goto(BASE, { waitUntil: 'load' });
  await page.waitForFunction(() => !!document.querySelector('flutter-view'), null, { timeout: 90000 });
  await page.waitForFunction(() => !document.getElementById('skyfinder-loader'), null, { timeout: 90000 });
  await wait(2500);
  await page.evaluate(() => {
    const p = document.querySelector('flt-semantics-placeholder');
    if (p) p.dispatchEvent(new MouseEvent('click', { bubbles: true }));
  });
  await wait(1500);
  return { context, page, errors, cdp: mobile ? await context.newCDPSession(page) : null };
}

// Every labelled semantics node with where it sits on screen. A label is an
// aria-label, or the node's own text (buttons carry theirs as text).
async function nodes(page) {
  return page.evaluate(() => [...document.querySelectorAll('flt-semantics')].map((el) => {
    let label = el.getAttribute('aria-label');
    if (!label) {
      const c = el.cloneNode(true);
      c.querySelectorAll('flt-semantics').forEach((x) => x.remove());
      label = c.textContent.trim();
    }
    const r = el.getBoundingClientRect();
    return { label, role: el.getAttribute('role'), x: r.left, y: r.top, w: r.width, h: r.height, disabled: el.getAttribute('aria-disabled') };
  }).filter((n) => n.label));
}
async function find(page, text) { return (await nodes(page)).find((n) => n.label && n.label.includes(text)); }
// The zoom level, from the chip's label "ซูม ×2.6 แตะเพื่อกลับไปดูทั้งฟ้า"; 1 when there is no chip.
async function zoom(page) {
  const chip = await find(page, 'กลับไปดูทั้งฟ้า');
  if (!chip) return 1;
  const m = chip.label.match(/×([0-9.]+)/);
  return m ? parseFloat(m[1]) : NaN;
}
// The dome: its bottom-right corner is the bottom-right of the + / − column.
async function dome(page) {
  const plus = await find(page, 'ซูมเข้า');
  const minus = await find(page, 'ซูมออก');
  if (!plus || !minus) return null;
  const right = plus.x + plus.w, bottom = minus.y + minus.h;
  const size = right - 16; // the sky tab's list has 16 px side padding here
  return { x: right - size, y: bottom - size, size, cx: right - size / 2, cy: bottom - size / 2, plus, minus };
}
const touch = (cdp, type, pts) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: pts.map(([x, y], id) => ({ x, y, id })) });
async function pinch(cdp, cx, cy, from, to, steps = 12) {
  await touch(cdp, 'touchStart', [[cx - from / 2, cy], [cx + from / 2, cy]]);
  for (let i = 1; i <= steps; i++) {
    const d = from + (to - from) * i / steps;
    await touch(cdp, 'touchMove', [[cx - d / 2, cy], [cx + d / 2, cy]]);
    await wait(16);
  }
  await touch(cdp, 'touchEnd', []);
  await wait(700);
}
async function drag(cdp, x0, y0, x1, y1, steps = 12) {
  await touch(cdp, 'touchStart', [[x0, y0]]);
  for (let i = 1; i <= steps; i++) { await touch(cdp, 'touchMove', [[x0 + (x1 - x0) * i / steps, y0 + (y1 - y0) * i / steps]]); await wait(16); }
  await touch(cdp, 'touchEnd', []);
  await wait(700);
}
async function tap(cdp, x, y) { await touch(cdp, 'touchStart', [[x, y]]); await wait(40); await touch(cdp, 'touchEnd', []); await wait(700); }
// Screenshots are held back and printed after the result, one short-ish line
// each: a very long line can swallow the log that follows it.
const shots = [];
async function shot(page, name, d) {
  const clip = d
    ? { x: Math.max(0, d.x - 4), y: Math.max(0, d.y - 4), width: Math.min(d.size + 8, 700), height: Math.min(d.size + 8, 700) }
    : { x: 0, y: 0, width: 390, height: 560 };
  const buf = await page.screenshot({ clip, type: 'jpeg', quality: 60, scale: 'css' });
  shots.push(`SHOT ${name} ${buf.toString('base64')}`);
}

// ---------------- phone ----------------
{
  const { context, page, errors, cdp } = await open(true);
  let d = await dome(page);
  check('zoom buttons are on the sky tab', !!d, await nodes(page));
  if (d) {
    log(`DOME ${JSON.stringify({ x: d.x, y: d.y, size: d.size })}`);
    check('starts at the whole sky', (await zoom(page)) === 1, await zoom(page));
    check('zoom-out disabled at 1x', d.minus.disabled === 'true', d.minus);
    await shot(page, 'phone-1x', d);

    await pinch(cdp, d.cx, d.cy, 80, 240);
    let z = await zoom(page);
    check('pinch out zooms about 3x', z >= 2.8 && z <= 3.2, z);
    let d2 = await dome(page);
    check('pinch did not scroll the page', d2 && Math.abs(d2.y - d.y) < 1, d2);
    await shot(page, 'phone-pinch-3x', d);

    const before = await page.screenshot({ clip: { x: d.x, y: d.y, width: d.size, height: d.size } });
    await drag(cdp, d.cx, d.cy - 40, d.cx - 30, d.cy + 70);
    const after = await page.screenshot({ clip: { x: d.x, y: d.y, width: d.size, height: d.size } });
    d2 = await dome(page);
    check('zoomed: one finger moves the map', !before.equals(after), 'map unchanged');
    check('zoomed: the drag did not scroll the page', d2 && Math.abs(d2.y - d.y) < 1, d2);
    check('zoomed: the drag kept the zoom', Math.abs((await zoom(page)) - z) < 0.05, await zoom(page));
    // a sheet over the page would hide the + button from the semantics tree
    check('zoomed: no sheet opened by the drag', !!(await find(page, 'ซูมเข้า')), (await nodes(page)).map((n) => n.label).slice(0, 30));
    await shot(page, 'phone-dragged', d);

    // a drag from the dark corner outside the lens (bottom left, above the chip) scrolls the page
    await drag(cdp, d.x + 10, d.y + d.size - 50, d.x + 10, d.y + d.size - 200);
    d2 = await dome(page);
    check('zoomed: corner drag scrolls the page', d2 && d2.y < d.y - 40, d2);
    // back to the top: drag the list down from below the dome
    await drag(cdp, 200, 700, 200, 840);
    await drag(cdp, 200, 600, 200, 840);
    d = await dome(page);

    const chip = await find(page, 'กลับไปดูทั้งฟ้า');
    if (chip) await tap(cdp, chip.x + chip.w / 2, chip.y + chip.h / 2);
    check('the chip goes back to the whole sky', (await zoom(page)) === 1, await zoom(page));

    // at 1x one finger scrolls the page
    d = await dome(page);
    await drag(cdp, d.cx, d.cy + 60, d.cx, d.cy - 140);
    d2 = await dome(page);
    check('1x: one finger on the dome scrolls the page', d2 && d2.y < d.y - 60, { before: d.y, after: d2 && d2.y });
    check('1x: and does not zoom', (await zoom(page)) === 1, await zoom(page));
    await drag(cdp, 200, 600, 200, 840);
    await drag(cdp, 200, 600, 200, 840);
    d = await dome(page);

    // the + button, twice
    await tap(cdp, d.plus.x + d.plus.w / 2, d.plus.y + d.plus.h / 2);
    await tap(cdp, d.plus.x + d.plus.w / 2, d.plus.y + d.plus.h / 2);
    z = await zoom(page);
    check('+ twice is 2.6x', Math.abs(z - 2.6) < 0.05, z);
    await shot(page, 'phone-plus-2x', d);

    // a tap while zoomed: picking is covered by the widget tests; here it must simply not break anything
    await tap(cdp, d.cx + 20, d.cy - 30);
    log(`TEXT after tap: ${(await nodes(page)).map((n) => n.label.replace(/\s+/g, ' ')).join(' | ').slice(0, 400)}`);
    await shot(page, 'phone-after-tap');
  }
  check('no page errors (phone)', errors.length === 0, errors);
  await context.close();
}

// ---------------- desktop ----------------
{
  const { context, page, errors } = await open(false);
  const d = await dome(page);
  check('desktop: zoom buttons present', !!d, await nodes(page));
  if (d) {
    await page.mouse.move(d.cx + d.size * 0.12, d.cy - d.size * 0.1);
    await page.mouse.wheel(0, 300);
    await wait(700);
    let d2 = await dome(page);
    check('desktop: plain wheel scrolls the page', d2 && d2.y < d.y - 50 && (await zoom(page)) === 1, { y0: d.y, y1: d2 && d2.y, z: await zoom(page) });
    await page.mouse.wheel(0, -2000);
    await wait(700);
    const d3 = await dome(page);
    await page.mouse.move(d3.cx + d3.size * 0.12, d3.cy - d3.size * 0.1);
    await page.keyboard.down('Control');
    for (let i = 0; i < 4; i++) { await page.mouse.wheel(0, -100); await wait(80); }
    await page.keyboard.up('Control');
    await wait(800);
    const z = await zoom(page);
    d2 = await dome(page);
    check('desktop: Ctrl + wheel zooms the map', z > 1.5, z);
    check('desktop: Ctrl + wheel does not scroll the page', d2 && Math.abs(d2.y - d3.y) < 1, { y0: d3.y, y1: d2 && d2.y });
    await shot(page, 'desktop-ctrl-wheel', d3);
  }
  check('no page errors (desktop)', errors.length === 0, errors);
  await context.close();
}

await browser.close();
log(failures ? `RESULT ${failures} check(s) failed` : 'RESULT all checks passed');
for (const s of shots) log(s);
log('DONE');
process.exitCode = failures ? 1 : 0;
