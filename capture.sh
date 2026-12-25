#!/usr/bin/env bash
set -euo pipefail

: "${CAPTURE_URL:?Set CAPTURE_URL to the preview URL}" ":${CAPTURE_DIR:?Set CAPTURE_DIR for screenshots}"

run_timed() {
  /usr/bin/time -p "$@"
}

run_timed mkdir -p "$CAPTURE_DIR"

runtime="$HOME/.local/share/omgithub-playwright"
playwright_package="$runtime/node_modules/@playwright/cli/node_modules/playwright"
if [[ ! -f "$playwright_package/package.json" ]]; then
  echo "Capture infrastructure missing Playwright runtime: $playwright_package" >&2
  exit 75
fi

CAPTURE_URL="$CAPTURE_URL" CAPTURE_DIR="$CAPTURE_DIR" run_timed node <<'NODE'
const { createRequire } = require('node:module');
const fs = require('node:fs');
const path = require('node:path');

const url = process.env.CAPTURE_URL;
const output = process.env.CAPTURE_DIR;
const runtime = path.join(process.env.HOME, '.local/share/omgithub-playwright');
const playwrightPackage = path.join(runtime, 'node_modules/@playwright/cli/node_modules/playwright');
const requireRuntime = createRequire(path.join(playwrightPackage, 'package.json'));
let chromium;
try {
  ({ chromium } = requireRuntime('playwright'));
} catch (error) {
  console.error('Browser module unavailable:', error.message);
  process.exit(75);
}

let config = {};
try {
  const file = process.platform === 'darwin' ? 'metal.json' : 'linux.json';
  config = JSON.parse(fs.readFileSync(path.join(runtime, file), 'utf8'));
  if (process.platform === 'linux') {
    process.env.DISPLAY ||= ':' + fs.readFileSync(path.join(runtime, 'display'), 'utf8').trim();
  }
} catch (error) {
  console.error('Browser configuration unavailable:', error.message);
  process.exit(75);
}

fs.mkdirSync(output, { recursive: true });
let browser;
let exitCode = 0;

function infrastructure(error) {
  console.error(error?.stack || error);
  exitCode = 75;
}

(async () => {
  try {
    const launchOptions = { ...config.browser?.launchOptions, timeout: 30000 };
    if (launchOptions.channel) delete launchOptions.channel;
    if (fs.existsSync('/usr/bin/chromium')) launchOptions.executablePath = '/usr/bin/chromium';
    browser = await chromium.launch(launchOptions);
  } catch (error) {
    infrastructure(error);
    return;
  }

  try {
    for (const [name, width, height] of [['desktop', 1440, 900], ['mobile', 390, 844]]) {
      let page;
      try {
        page = await browser.newPage({ viewport: { width, height } });
        page.setDefaultTimeout(30000);

        const pageErrors = [];
        page.on('pageerror', error => pageErrors.push(error.message));

        let response;
        try {
          response = await page.goto(url, { waitUntil: 'load', timeout: 45000 });
        } catch (error) {
          infrastructure(error);
          break;
        }

        if (!response) {
          infrastructure(new Error('No navigation response received'));
          break;
        }
        if (!response.ok()) {
          const transient = [408, 429, 500, 502, 503, 504].includes(response.status());
          console.error(`HTTP ${response.status()} loading preview: ${url}`);
          exitCode = transient ? 75 : 1;
          break;
        }

        await page.waitForFunction(() => {
          const canvas = document.querySelector('#world');
          return !!canvas && canvas instanceof HTMLCanvasElement && canvas.width > 0 && canvas.height > 0;
        }, null, { timeout: 30000 });
        await page.waitForTimeout(1200);

        const canvas = page.locator('#world');
        if (!await canvas.isVisible()) {
          throw new Error('Rendered game canvas is not visible');
        }
        await canvas.screenshot({ path: path.join(output, `final-${name}.png`) });

        if (pageErrors.length) {
          throw new Error(`Page JavaScript errors: ${pageErrors.join('; ')}`);
        }
      } catch (error) {
        if (error.name === 'TimeoutError' || /net::|Navigation|browser/i.test(error.message)) infrastructure(error);
        else {
          console.error(error.stack || error);
          exitCode = 1;
        }
        break;
      } finally {
        await page?.close().catch(() => {});
      }
    }
  } finally {
    await browser?.close().catch(error => infrastructure(error));
  }

  process.exitCode = exitCode;
})().catch(error => {
  console.error(error.stack || error);
  process.exitCode = 1;
});
NODE

exit $? 
