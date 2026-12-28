// SPDX-License-Identifier: MPL-2.0
// What a person hears from NVDA (ADR-0005). Every new version of Flutter has to
// pass this. It grows with the main path of the app.

import { nvdaTest as test } from "@guidepup/playwright";
import { expect } from "@playwright/test";

import { open } from "./app.mjs";

// Everything NVDA says, not only the first phrase after a key.
test.use({ nvdaStartOptions: { capture: true } });

test("move between the main places", async ({ page, nvda }) => {
  const press = async (key, wait = 1200) => {
    const before = (await nvda.spokenPhraseLog()).length;
    await nvda.press(key);
    await page.waitForTimeout(wait);
    const said = (await nvda.spokenPhraseLog()).slice(before).join(" | ");
    console.log(`${key}: ${said}`);
    return said;
  };
  const pressUntil = async (key, pattern) => {
    for (let i = 0; i < 8; i++) {
      const said = await press(key);
      if (pattern.test(said)) return said;
    }
    throw new Error(`NVDA never said ${pattern}`);
  };

  await open(page);
  await page.waitForTimeout(2000);
  await nvda.navigateToWebContent();
  // The line above leaves NVDA in focus mode, because the first control is a
  // tab. NVDA starts a new page in browse mode, as it does for a person.
  await page.reload();
  await open(page);
  await page.waitForTimeout(3000);

  await press("Control+Home");
  expect(await press("1")).toMatch(/Library.*heading.*level 1|heading.*level 1.*Library/);
  await press("Control+Home");
  expect(await pressUntil("Tab", /Settings/)).toMatch(/tab/i);
  await press("Enter", 2000);
  await expect(page).toHaveTitle("Settings · Bayun");
  expect(await pressUntil("Tab", /Open source licenses/)).toMatch(/button/i);
});
