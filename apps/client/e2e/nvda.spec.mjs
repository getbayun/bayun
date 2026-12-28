// SPDX-License-Identifier: MPL-2.0
// What a person hears from NVDA (ADR-0005). Every new version of Flutter has to
// pass this. It grows with the main path of the app.

import { nvdaTest as test } from "@guidepup/playwright";
import { expect } from "@playwright/test";

import { LOGIN, open, PASSWORD } from "./app.mjs";

// Everything NVDA says, not only the first phrase after a key.
test.use({ nvdaStartOptions: { capture: true } });

/** Opens an address and returns ways to press keys and hear the answer. */
async function start(page, nvda, address) {
  const press = async (key, wait = 1200) => {
    const before = (await nvda.spokenPhraseLog()).length;
    await nvda.press(key);
    await page.waitForTimeout(wait);
    const said = (await nvda.spokenPhraseLog()).slice(before).join(" | ");
    console.log(`${key}: ${said}`);
    return said;
  };
  // For an answer of the server, which can take long. It has to be on the page
  // first, so that a slow server doesn't look like a silent NVDA.
  const pressAndHear = async (key, text) => {
    const before = (await nvda.spokenPhraseLog()).length;
    await nvda.press(key);
    await page.getByText(text).first().waitFor({ state: "attached", timeout: 30_000 });
    const said = async () => (await nvda.spokenPhraseLog()).slice(before).join(" | ");
    await expect.poll(said, { timeout: 10_000 }).toMatch(text);
    console.log(`${key}: ${await said()}`);
  };
  const pressUntil = async (key, pattern) => {
    for (let i = 0; i < 8; i++) {
      const said = await press(key);
      if (pattern.test(said)) return said;
    }
    throw new Error(`NVDA never said ${pattern}`);
  };

  await open(page, address);
  await page.waitForTimeout(2000);
  await nvda.navigateToWebContent();
  // The line above leaves NVDA in focus mode, because the first control is a
  // tab. NVDA starts a new page in browse mode, as it does for a person.
  await page.reload();
  await open(page, address);
  await page.waitForTimeout(3000);
  await press("Control+Home");
  return { press, pressAndHear, pressUntil };
}

test("move between the main places", async ({ page, nvda }) => {
  const { press, pressUntil } = await start(page, nvda, "/");
  expect(await press("1")).toMatch(/Library.*heading.*level 1|heading.*level 1.*Library/);
  await press("Control+Home");
  expect(await pressUntil("Tab", /Settings/)).toMatch(/tab/i);
  await press("Enter", 2000);
  await expect(page).toHaveTitle("Settings · Bayun");
  expect(await pressUntil("Tab", /Open source licenses/)).toMatch(/button/i);
});

test("find a comic", async ({ page, nvda }) => {
  const { press, pressUntil } = await start(page, nvda, "/");
  expect(await pressUntil("Tab", /Search the library/)).toMatch(/edit/i);
  await nvda.type("senv");
  await expect(page).toHaveURL(/\?q=senv$/);
  await page.waitForTimeout(2000);
  expect(await pressUntil("Tab", /Senvar.*1 of 4 read/)).toMatch(/button/i);
  await press("Enter", 3000);
  await expect(page).toHaveURL(/\/series\//);
  await press("Control+Home");
  expect(await pressUntil("h", /Volumes/)).toMatch(/heading.*level 2|level 2.*heading/i);
  await pressUntil("ArrowDown", /Volume 1.*Read/);
});

test.describe("without a connection", () => {
  test.use({ storageState: { cookies: [], origins: [] } });

  test("sign in", async ({ page, nvda }) => {
    const { press, pressAndHear, pressUntil } = await start(page, nvda, "/");
    const type = async (text) => {
      await nvda.type(text);
      await page.waitForTimeout(1000);
    };

    expect(await pressUntil("Tab", /Login/)).toMatch(/edit/i);
    await type(LOGIN);
    expect(await pressUntil("Tab", /Password/)).toMatch(/edit.*protected|protected.*edit/i);
    await type("wrong password");
    expect(await press("Tab")).toMatch(/Show password.*button|button.*Show password/i);
    await pressUntil("Tab", /Name of this device/);
    expect(await pressUntil("Tab", /Sign in/)).toMatch(/button/i);
    // The error is read without moving the focus.
    await pressAndHear("Enter", /Wrong login or password/);

    await pressUntil("Shift+Tab", /Password.*protected|protected.*Password/i);
    await press("Control+a");
    await type(PASSWORD);
    await pressUntil("Tab", /Name of this device/);
    await pressUntil("Tab", /Sign in/);
    await press("Enter");
    await expect(page).toHaveTitle("Library · Bayun", { timeout: 30_000 });
  });

  test("open a link", async ({ page, nvda }) => {
    const { press, pressAndHear, pressUntil } = await start(page, nvda, "/connect#AAAA-AAAA");
    // The heading is the first thing on the page, so "1" would look past it.
    expect(await press("Control+Home")).toMatch(/heading.*Connect with a link/);
    await pressUntil("ArrowDown", /127\.0\.0\.1/);
    expect(await pressUntil("Tab", /Connect this browser/)).toMatch(/button/i);
    await pressAndHear("Enter", /no longer works/);
  });
});
