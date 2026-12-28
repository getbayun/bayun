// SPDX-License-Identifier: MPL-2.0
// What only a real browser shows: addresses, the keyboard and the page that
// Flutter builds for screen readers.

import AxeBuilder from "@axe-core/playwright";
import { expect, test } from "@playwright/test";

import { open } from "./app.mjs";

const heading = (page, name) => page.getByRole("heading", { level: 1, name });

test("every screen has an address, a title and a way back", async ({ page }) => {
  await open(page);
  await expect(page).toHaveTitle("Library · Bayun");

  await page.getByRole("tab", { name: "Settings" }).click();
  await expect(heading(page, "Settings")).toBeAttached();
  await expect(page).toHaveTitle("Settings · Bayun");
  expect(page.url()).toMatch(/#\/settings$/);

  await page.reload();
  await expect(heading(page, "Settings")).toBeAttached();
  await page.goBack();
  await expect(heading(page, "Library")).toBeAttached();
});

test("shows that it is loading until the first screen", async ({ page }) => {
  const loading = page.getByRole("progressbar", { name: "Bayun" });
  let release;
  const held = new Promise((resolve) => (release = resolve));
  await page.route("**/main.dart.js", async (route) => {
    await held;
    await route.continue();
  });
  await page.goto("/", { waitUntil: "commit" });
  await expect(loading).toBeVisible();
  release();
  await expect(heading(page, "Library")).toBeAttached();
  await expect(loading).toHaveCount(0);
});

test("the keyboard reaches everything", async ({ page }) => {
  await open(page);
  const settings = page.getByRole("tab", { name: "Settings" });
  for (let i = 0; i < 5; i++) {
    await page.keyboard.press("Tab");
    if (await settings.evaluate((e) => e === document.activeElement)) break;
  }
  await expect(settings).toBeFocused();
  await page.keyboard.press("Enter");
  await expect(heading(page, "Settings")).toBeAttached();

  const licenses = page.getByRole("button", { name: "Open source licenses" });
  for (let i = 0; i < 5; i++) {
    await page.keyboard.press("Tab");
    if (await licenses.evaluate((e) => e === document.activeElement)) break;
  }
  await expect(licenses).toBeFocused();
});

for (const [name, viewport] of [
  ["a computer", { width: 1280, height: 800 }],
  ["a phone", { width: 360, height: 640 }],
]) {
  test(`axe finds nothing on ${name}`, async ({ page }) => {
    await page.setViewportSize(viewport);
    for (const address of ["/", "/settings", "/settings/licenses"]) {
      await open(page, address);
      const { violations } = await new AxeBuilder({ page })
        .withTags(["wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "wcag22aa"])
        .analyze();
      expect(violations).toEqual([]);
    }
  });
}

test("asks no other server for anything", async ({ page }) => {
  const others = [];
  page.on("request", (request) => {
    const url = new URL(request.url());
    if (url.protocol.startsWith("http") && url.hostname !== "127.0.0.1") {
      others.push(request.url());
    }
  });
  await open(page);
  await open(page, "/settings");
  expect(others).toEqual([]);
});

test.describe("in Polish", () => {
  test.use({ locale: "pl-PL" });

  test("the page says its language", async ({ page }) => {
    await open(page);
    await expect(heading(page, "Biblioteka")).toBeAttached();
    await expect(page.locator("html")).toHaveAttribute("lang", /^pl/);
  });
});
