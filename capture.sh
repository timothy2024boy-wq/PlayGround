#!/usr/bin/env bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
: "${CAPTURE_URL:?Set CAPTURE_URL to the exact preview URL}"
: "${CAPTURE_DIR:?Set CAPTURE_DIR to an evidence directory}"
export PROJECT_DIR CAPTURE_URL CAPTURE_DIR

case "$(cd "$CAPTURE_DIR" 2>/dev/null && pwd || true)/" in
  "$PROJECT_DIR/"|"$PROJECT_DIR/"*) echo 'CAPTURE_DIR must be outside the project source.' >&2; exit 1 ;;
esac
/usr/bin/time -p mkdir -p "$CAPTURE_DIR"
/usr/bin/time -p node --input-type=module <<'NODE'
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

const runtime = join(process.env.HOME, '.local/share/omgithub-playwright');
let browser;
let exitCode = 0;
try {
  const require = createRequire(join(runtime, 'package.json'));
  const { chromium } = require('playwright');
  const configPath = join(runtime, process.platform === 'darwin' ? 'metal.json' : 'linux.json');
  const config = JSON.parse(readFileSync(configPath, 'utf8'));
  if (process.platform === 'linux') process.env.DISPLAY ||= ':' + readFileSync(join(runtime, 'display'), 'utf8').trim();
  try {
    browser = await chromium.launch({ ...config.browser.launchOptions, timeout: 30000 });
  } catch (error) {
    console.error(`Browser launch failed: ${error.message}`);
    process.exitCode = 75;
    throw error;
  }
  for (const [name, width, height] of [['desktop', 1440, 900], ['mobile', 390, 844]]) {
    let page;
    try {
      page = await browser.newPage({ viewport: { width, height } });
      page.setDefaultTimeout(30000);
      const pageErrors = [];
      const failedResponses = [];
      page.on('pageerror', error => pageErrors.push(error.message));
      page.on('response', response => {
        if (response.status() >= 400 && new URL(response.url()).origin === new URL(process.env.CAPTURE_URL).origin) {
          failedResponses.push(`HTTP ${response.status()} ${response.url()}`);
        }
      });
      let response;
      try {
        response = await page.goto(process.env.CAPTURE_URL, { waitUntil: 'load', timeout: 45000 });
      } catch (error) {
        console.error(`Navigation failed (${name}): ${error.message}`);
        exitCode = 75;
        throw error;
      }
      if (!response) {
        console.error(`Navigation returned no document (${name}).`);
        exitCode = 75;
        throw new Error('No response from preview');
      }
      if (!response.ok()) {
        console.error(`Preview returned HTTP ${response.status()} (${name}).`);
        exitCode = [408, 429, 500, 502, 503, 504].includes(response.status()) ? 75 : 1;
        throw new Error(`Preview HTTP ${response.status()}`);
      }
      await page.locator('canvas').waitFor({ state: 'visible', timeout: 30000 });
      await page.waitForFunction(() => document.fonts.status === 'loaded');
      const rendered = await page.locator('canvas').evaluate(canvas => ({
        width: canvas.width,
        height: canvas.height,
        visible: !!(canvas.getClientRects().length && canvas.getBoundingClientRect().width && canvas.getBoundingClientRect().height),
        context: !!canvas.getContext('2d')
      }));
      if (!rendered.visible || !rendered.context || rendered.width < 100 || rendered.height < 100) {
        throw new Error(`Canvas did not render correctly (${JSON.stringify(rendered)})`);
      }
      await page.waitForTimeout(1000);
      if (pageErrors.length || failedResponses.length) {
        throw new Error(`Rendered page errors: ${[...pageErrors, ...failedResponses].join('; ')}`);
      }
      await page.screenshot({ path: join(process.env.CAPTURE_DIR, `final-${name}.png`), timeout: 30000 });
      console.log(`Captured ${name} ${width}x${height}: rendered canvas ${rendered.width}x${rendered.height}`);
    } catch (error) {
      if (process.exitCode !== 75) exitCode = 1;
      console.error(`Capture ${name} failed: ${error.message}`);
      break;
    } finally {
      if (page) await page.close().catch(error => console.error(`Page close failed: ${error.message}`));
    }
  }
} catch (error) {
  if (!process.exitCode) exitCode = 75;
} finally {
  if (browser) await browser.close().catch(error => { console.error(`Browser close failed: ${error.message}`); if (!exitCode) exitCode = 75; });
}
process.exitCode = exitCode;
NODE