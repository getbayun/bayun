// SPDX-License-Identifier: MPL-2.0
// What only a real browser shows: addresses, the keyboard and the page that
// Flutter builds for screen readers.

import { existsSync } from "node:fs";

import AxeBuilder from "@axe-core/playwright";
import { expect, test } from "@playwright/test";

import { open, PASSWORD, signIn, tabTo, type } from "./app.mjs";

/** What axe finds, without the rows that a list cuts at its edge. */
async function axe(page) {
  const { violations } = await new AxeBuilder({ page })
    .withTags(["wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "wcag22aa"])
    .analyze();
  const isCut = (selector) =>
    page.locator(selector).evaluate((row) => {
      let list = row.parentElement;
      while (list && !/auto|scroll/.test(getComputedStyle(list).overflowY)) {
        list = list.parentElement;
      }
      if (!list) return false;
      const [inner, outer] = [row, list].map((e) => e.getBoundingClientRect());
      return inner.top <= outer.top + 1 || inner.bottom >= outer.bottom - 1;
    });
  // Flutter leaves a reference to a tooltip that is gone, which browsers ignore:
  // https://github.com/flutter/flutter/issues/196971
  const ownsGone = (selector) =>
    page.locator(selector).evaluate((element) => {
      const ids = element.getAttribute("aria-owns")?.split(" ") ?? [];
      return ids.some((id) => !document.getElementById(id));
    });
  const found = [];
  for (const { id, nodes } of violations) {
    for (const { html, target } of nodes) {
      if (id === "target-size" && (await isCut(target[0]))) continue;
      if (id === "aria-valid-attr-value" && (await ownsGone(target[0]))) continue;
      found.push(`${id}: ${html}`);
    }
  }
  return found;
}

const heading = (page, name) => page.getByRole("heading", { level: 1, name });

test("every screen has an address, a title and a way back", async ({ page }) => {
  await open(page);
  await expect(page).toHaveTitle("Library · Bayun");

  await page.getByRole("tab", { name: "Settings" }).click();
  await expect(heading(page, "Settings")).toBeAttached();
  await expect(page).toHaveTitle("Settings · Bayun");
  expect(page.url()).toMatch(/8321\/settings$/);

  await page.reload();
  await expect(heading(page, "Settings")).toBeAttached();
  await page.goBack();
  await expect(heading(page, "Library")).toBeAttached();
});

test("a new version waits for the person to refresh", async ({ page }) => {
  const isCheck = (request) =>
    request.method() === "HEAD" && request.url().endsWith("/main.dart.js");
  const first = page.waitForResponse((answer) => isCheck(answer.request()));
  await open(page, "/settings");
  const tag = (await first).headers().etag;
  expect(tag).toBeTruthy();

  const comeBackLater = () =>
    page.evaluate(() => {
      const now = Date.now;
      Date.now = () => now() + 3_600_000;
      window.dispatchEvent(new Event("blur"));
      window.dispatchEvent(new Event("focus"));
    });
  const second = page.waitForResponse((answer) => isCheck(answer.request()));
  await comeBackLater();
  expect((await second).headers().etag).toBe(tag);
  const refresh = page.getByRole("button", { name: "Refresh" });
  await expect(refresh).toHaveCount(0);

  await page.route("**/main.dart.js", (route) =>
    isCheck(route.request())
      ? route.fulfill({ headers: { etag: '"another"' } })
      : route.continue(),
  );
  await comeBackLater();
  await expect(refresh).toBeAttached();
  expect(await axe(page)).toEqual([]);
  await page.unroute("**/main.dart.js");
  const reload = page.waitForEvent("load");
  await tabTo(page, refresh);
  await page.keyboard.press("Enter");
  await reload;
  await expect(heading(page, "Settings")).toBeAttached();
  expect(page.url()).toMatch(/8321\/settings$/);
  await expect(refresh).toHaveCount(0);
});

test.describe("without a connection", () => {
  test.use({ storageState: { cookies: [], origins: [] } });

  test("signs in with the keyboard, stays and signs out", async ({ page }) => {
    await open(page, "/settings");
    await expect(page).toHaveTitle("Sign in · Bayun");
    await expect(heading(page, "Sign in")).toBeAttached();

    await signIn(page, "wrong password");
    // On the screen, and for a moment in an announcement for screen readers.
    await expect(
      page.getByText("Wrong login or password").first(),
    ).toBeAttached();
    expect(await axe(page)).toEqual([]);

    await type(page, "Password", PASSWORD);
    await tabTo(page, page.getByRole("button", { name: "Sign in" }));
    await page.keyboard.press("Enter");
    await expect(heading(page, "Settings")).toBeAttached();
    expect(page.url()).toMatch(/8321\/settings$/);

    // Scripts never see the token (ADR-0083).
    const [cookie] = await page.context().cookies(`${page.url()}/../api`);
    expect(cookie.httpOnly).toBe(true);
    const seen = await page.evaluate(() => JSON.stringify(localStorage) + document.cookie);
    expect(seen).not.toContain(cookie.value);

    await page.reload();
    await expect(heading(page, "Settings")).toBeAttached();
    await page.getByRole("button", { name: "Sign out" }).click();
    await expect(heading(page, "Sign in")).toBeAttached();
    expect(await page.context().cookies()).toEqual([]);
  });
});

test("a link connects another browser", async ({ page, browser, baseURL }) => {
  await open(page, "/settings");
  await page.getByRole("button", { name: "Connect a device" }).click();
  await expect(heading(page, "Connect a device")).toBeAttached();
  await type(page, "Name of the new device", "Kitchen tablet");
  await page.getByRole("button", { name: "Create a link" }).click();
  await expect(
    page.getByRole("img", { name: "QR code with the link below" }),
  ).toBeAttached();
  expect(await axe(page)).toEqual([]);
  const text = await page.locator("body").innerText();
  const [link, code] = text.match(/http:\S+\/connect#([0-9A-Z-]+)/);

  const other = await browser.newContext({
    baseURL,
    locale: "en-US",
    storageState: { cookies: [], origins: [] },
  });
  const next = await other.newPage();
  await open(next, link);
  await expect(heading(next, "Connect with a link")).toBeAttached();
  expect(await axe(next)).toEqual([]);
  // The code stays neither in the address nor in the history (ADR-0085).
  const addresses = () =>
    next.evaluate(() => navigation.entries().map((entry) => entry.url).join());
  expect(await addresses()).not.toContain(code);
  await next.getByRole("button", { name: "Connect this browser" }).click();
  await expect(heading(next, "Library")).toBeAttached();
  expect(await addresses()).not.toContain(code);
  await next.reload();
  await expect(heading(next, "Library")).toBeAttached();
  await other.close();
});

test("finds a comic and shows its progress", async ({ page }) => {
  await open(page);
  const next = page.getByRole("button", { name: /Senvar.*Volume 2.*Next to read/s });
  await expect(next).toBeAttached();
  await expect(
    page.getByRole("button", { name: /Moon Lantern.*Volume 1.*Page 2 of 5/s }),
  ).toBeAttached();
  await expect(page.getByText("The Quiet Kiln")).toBeAttached();

  // The covers came with the cookie, from this server.
  const covers = () => page.evaluate(() =>
    performance.getEntriesByType("resource")
      .filter((one) => one.name.includes("/thumbnail"))
      .map((one) => one.responseStatus));
  // They come after the names.
  await expect.poll(async () => (await covers()).length).toBeGreaterThan(2);
  expect(new Set(await covers())).toEqual(new Set([200]));

  const steps = await page.evaluate(() => history.length);
  await type(page, "Search the library", "senv", "searchbox");
  const series = page.getByRole("button", { name: /Senvar.*1 of 4 read/s });
  await expect(series).toBeAttached();
  await expect(page.getByText("The Quiet Kiln")).not.toBeAttached();
  await expect(page).toHaveURL(/\?q=senv$/);
  expect(await page.evaluate(() => history.length)).toBe(steps);

  await tabTo(page, series);
  await page.keyboard.press("Enter");
  await expect(heading(page, "Senvar")).toBeAttached();
  await expect(page.getByRole("heading", { level: 2, name: "Chapters" })).toBeAttached();
  await expect(page.getByText(/Volume 1.*Read/s).first()).toBeAttached();
  expect(await axe(page)).toEqual([]);

  await page.goBack();
  await expect(heading(page, "Library")).toBeAttached();
  await expect(page).toHaveURL(/\?q=senv$/);
  await expect(series).toBeAttached();
});

test("a strip goes through a long series with the keyboard", async ({ page }) => {
  await open(page, "/?q=pier");
  await page.getByRole("button", { name: /Long Pier/ }).click();
  const strip = page.getByRole("slider", { name: "Go to a number" });
  await expect(strip).toHaveAttribute("aria-valuetext", "Chapters 1–10, 10 chapters");
  await tabTo(page, strip);
  await page.keyboard.press("End");
  await expect(strip).toHaveAttribute("aria-valuetext", "Chapters 51–60, 10 chapters");
  await page.keyboard.press("ArrowUp");
  await expect(strip).toHaveAttribute("aria-valuetext", "Chapters 41–50, 10 chapters");
  await expect(page.getByText("Chapter 41").first()).toBeAttached();
  // Volumes and chapters can't be opened yet, so the list has nothing to focus.
  const found = await axe(page);
  expect(found.filter((one) => !one.startsWith("scrollable-region-focusable"))).toEqual([]);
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
  await tabTo(page, settings);
  await page.keyboard.press("Enter");
  await expect(heading(page, "Settings")).toBeAttached();

  const licenses = page.getByRole("button", { name: "Open source licenses" });
  await tabTo(page, licenses);
});

test("the arrows move along the rail", async ({ page }) => {
  await open(page);
  const tab = (name) => page.getByRole("tab", { name });
  await tabTo(page, tab("Library"));
  await page.keyboard.press("ArrowDown");
  await expect(tab("Settings")).toBeFocused();
  await page.keyboard.press("ArrowUp");
  await expect(tab("Library")).toBeFocused();
});

test("the expanded rail is accessible", async ({ page }) => {
  await open(page);
  await page.getByRole("button", { name: "Expand navigation" }).click();
  await expect(
    page.getByRole("button", { name: "Collapse navigation" }),
  ).toBeAttached();
  await expect(page.getByRole("tablist").getByRole("tab")).toHaveCount(2);
  const library = page.getByRole("tab", { name: "Library" });
  await expect(library).toHaveAttribute("aria-selected", "true");
  // The whole width reacts, not only the icon and the label.
  const { x, y, width, height } = await page
    .getByRole("tab", { name: "Settings" })
    .boundingBox();
  expect(width).toBeGreaterThanOrEqual(219);
  expect(await axe(page)).toEqual([]);
  await page.mouse.click(x + width - 4, y + height / 2);
  await expect(heading(page, "Settings")).toBeAttached();
});

for (const [name, viewport] of [
  ["a computer", { width: 1280, height: 800 }],
  ["a phone", { width: 360, height: 640 }],
]) {
  test(`axe finds nothing on ${name}`, async ({ page }) => {
    await page.setViewportSize(viewport);
    for (const address of [
      "/",
      "/settings",
      "/settings/add-device",
      "/settings/comics",
      "/settings/licenses",
    ]) {
      await open(page, address);
      expect(await axe(page)).toEqual([]);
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

test("our server has the letters of other scripts", async ({ page }) => {
  // Fonts come from .github/fetch-fonts.sh, which doesn't run on every computer.
  test.skip(!process.env.CI && !existsSync("../build/web/fonts/notosansjp"));
  const answer = page.waitForResponse(/\/fonts\/.*\.woff2$/);
  await page.context().clearCookies();
  await open(page);
  await type(page, "Login", "ねこ");
  const font = await answer;
  expect(font.status()).toBe(200);
  expect(new URL(font.url()).hostname).toBe("127.0.0.1");
  expect(font.headers()["cache-control"]).toContain("immutable");
});

test.describe("in Polish", () => {
  test.use({ locale: "pl-PL" });

  test("the page says its language", async ({ page }) => {
    await open(page);
    await expect(heading(page, "Biblioteka")).toBeAttached();
    await expect(page.locator("html")).toHaveAttribute("lang", /^pl/);
  });
});

test("reads a comic with the keyboard and finds the place again", async ({ page }) => {
  // A wide window shows two pages.
  await page.setViewportSize({ width: 700, height: 900 });
  await open(page);
  await page.getByRole("button", { name: /^The Quiet Kiln/ }).click();
  await expect(page).toHaveTitle("The Quiet Kiln · Bayun");
  expect(page.url()).toMatch(/8321\/read\/\d+$/);
  const place = (number) => page.getByRole("button", { name: `Page ${number} of 5` }).first();
  await expect(place(1)).toBeAttached();
  expect(await axe(page)).toEqual([]);

  await page.keyboard.press("ArrowRight");
  await page.keyboard.press("Space");
  await expect(place(3)).toBeAttached();
  await expect(page.getByRole("slider")).toHaveCount(0);
  expect(await axe(page)).toEqual([]);
  await page.getByRole("button", { name: "Previous page" }).click();
  await expect(place(2)).toBeAttached();

  await page.waitForResponse((answer) => /progress$/.test(answer.url()));
  await page.reload();
  await expect(place(2)).toBeAttached();

  // The button lies over the parts that turn pages.
  await page.route(/pages\/3$/, (route) => route.abort());
  await page.reload();
  await expect(place(2)).toBeAttached();
  await page.keyboard.press("PageDown");
  await expect(place(3)).toBeAttached();
  await page.keyboard.press("PageDown");
  const retry = page.getByRole("button", { name: "Try again" });
  await expect(retry).toBeAttached();
  await page.unroute(/pages\/3$/);
  await retry.click();
  await expect(retry).toHaveCount(0);
  await expect(place(4)).toBeAttached();
  await page.keyboard.press("Enter");

  await tabTo(page, page.getByRole("button", { name: "Close the reader" }));
  await page.keyboard.press("Enter");
  await expect(heading(page, "Library")).toBeAttached();
  await expect(page).toHaveTitle("Library · Bayun");
  await expect(page.getByRole("button", { name: /Quiet Kiln.*Page 4 of 5/s }).first()).toBeAttached();
});

test("shows a page that is wider than a graphics card takes", async ({
  playwright,
  baseURL,
  storageState,
  channel,
}) => {
  // Without a graphics card Flutter draws without WebGL, and then no page is
  // too wide.
  const browser = await playwright.chromium.launch({
    channel,
    args: ["--use-angle=swiftshader", "--enable-unsafe-swiftshader"],
  });
  const page = await browser.newPage({ baseURL, storageState });
  await open(page);
  const drawn = await page.evaluate(async () => {
    const canvas = new OffscreenCanvas(8400, 4200);
    const pen = canvas.getContext("2d");
    pen.fillStyle = "#336699";
    pen.fillRect(0, 0, canvas.width, canvas.height);
    const file = await canvas.convertToBlob({ type: "image/jpeg" });
    return [...new Uint8Array(await file.arrayBuffer())];
  });
  await page.route(/pages\/\d+$/, (route) =>
    route.fulfill({ contentType: "image/jpeg", body: Buffer.from(drawn) }),
  );
  const answer = page.waitForResponse(/pages\/\d+$/);
  await page.getByRole("button", { name: /^The Quiet Kiln/ }).first().click();
  await answer;
  await expect(page.getByRole("button", { name: /^Pages? .* of 5/ }).first()).toBeAttached();
  await page.waitForTimeout(3000);
  await expect(page.getByRole("button", { name: "Try again" })).toHaveCount(0);
  await browser.close();
});

test("reads a comic as a vertical strip", async ({ page }) => {
  await open(page);
  await page.route(/\/renditions\/\d+$/, async (route) => {
    const response = await route.fetch();
    const json = await response.json();
    json.page_settings.mode = "vertical_strip";
    await route.fulfill({ response, json });
  });
  await page.getByRole("button", { name: /^The Quiet Kiln/ }).first().click();
  const place = (number) => page.getByRole("button", { name: `Page ${number} of 5` }).first();
  const slider = page.getByRole("slider");
  await expect(slider).toBeAttached();
  const { width, height } = await slider.boundingBox();
  expect(height).toBeGreaterThan(width);
  expect(await axe(page)).toEqual([]);

  await page.keyboard.press("End");
  await expect(place(5)).toBeAttached();
  await expect(slider).toHaveCount(0);
  await page.keyboard.press("Home");
  await expect(place(1)).toBeAttached();
  await page.getByRole("button", { name: "Scroll forward" }).click();
  await page.waitForTimeout(500);
  await page.getByRole("button", { name: "Scroll forward" }).click();
  await expect(place(1)).toHaveCount(0);
  await page.mouse.move(400, 300);
  await page.mouse.wheel(0, 20000);
  // After the last page there is a way on.
  await page.getByRole("button", { name: "Back to the library" }).click();
  await expect(page).toHaveTitle("Library · Bayun");
});

test("thumbnails lead to a page", async ({ page }) => {
  // A wide window shows two pages.
  await page.setViewportSize({ width: 700, height: 900 });
  await open(page);
  await page.getByRole("button", { name: /^The Quiet Kiln/ }).first().click();
  await expect(page).toHaveTitle(/^The Quiet Kiln.* · Bayun$/);
  const made = page.waitForResponse(/pages\/4\/thumbnail$/);
  await page.getByRole("button", { name: "Thumbnails" }).click({ force: true });
  await expect(heading(page, "Thumbnails")).toBeAttached();
  const answer = await made;
  expect(answer.headers()["content-type"]).toBe("image/jpeg");
  expect(await axe(page)).toEqual([]);
  await page.getByRole("button", { name: "Page 5 of 5" }).last().click();
  await expect(heading(page, "Thumbnails")).toHaveCount(0);
  await expect(page.getByRole("button", { name: "Page 5 of 5" }).first()).toBeAttached();
});

test("the reader goes to full screen and leaves it", async ({ page }) => {
  const isOn = () => page.evaluate(() => document.fullscreenElement !== null);
  await open(page);
  await page.getByRole("button", { name: /^The Quiet Kiln/ }).first().click();
  await expect(page).toHaveTitle(/^The Quiet Kiln.* · Bayun$/);
  const button = page.getByRole("button", { name: "Full screen", exact: true });
  await button.click({ force: true });
  await expect.poll(isOn).toBe(true);
  // Someone leaves it with Escape, which only the browser sees.
  await page.evaluate(() => document.exitFullscreen());
  await expect(button).toBeAttached();
  await button.click({ force: true });
  await expect.poll(isOn).toBe(true);
  await page
    .getByRole("button", { name: "Close the reader" })
    .click({ force: true });
  await expect.poll(isOn).toBe(false);
});

test("the end of a volume leads to the next one", async ({ page }) => {
  // A wide window shows two pages.
  await page.setViewportSize({ width: 700, height: 900 });
  await open(page);
  // It is started, so the first one goes on with it.
  await page.getByRole("button", { name: /^Moon Lantern/ }).first().click();
  await expect(page).toHaveTitle("Moon Lantern, Volume 1 · Bayun");
  const first = page.url();
  await page.keyboard.press("End");
  await expect(page.getByRole("button", { name: "Page 5 of 5" }).first()).toBeAttached();
  await page.keyboard.press("PageDown");
  await expect(page.getByText("Next: Volume 2")).toBeAttached();
  expect(await axe(page)).toEqual([]);
  await page.getByRole("button", { name: "Previous page" }).click();
  await expect(page.getByRole("button", { name: "Page 5 of 5" }).first()).toBeAttached();
  await page.getByRole("button", { name: "Next page" }).click();
  await page.getByRole("button", { name: "Read", exact: true }).click();
  await expect(page).toHaveTitle("Moon Lantern, Volume 2 · Bayun");
  expect(page.url()).not.toBe(first);
});

test("the settings of the reader stay after a reload", async ({ page }) => {
  await page.setViewportSize({ width: 1200, height: 800 });
  await open(page);
  await page.getByRole("button", { name: /^The Quiet Kiln/ }).first().click();
  const settings = page.getByRole("button", { name: "Reader settings" });
  const choice = (group, name) =>
    page.getByRole("radio", { name, exact: true }).and(page.locator(`[aria-label="${group}"] *`));
  const openSettings = async () => {
    await tabTo(page, settings);
    await page.keyboard.press("Enter");
    await expect(heading(page, "Reader settings")).toBeAttached();
  };
  await expect(page.getByRole("button", { name: /of 5$/ }).first()).toBeAttached();
  await page.keyboard.press("Home");
  await page.keyboard.press("PageDown");
  await expect(page.getByRole("button", { name: "Pages 2–3 of 5" }).first()).toBeAttached();
  await page.keyboard.press("Enter");
  await openSettings();
  expect(await axe(page)).toEqual([]);

  // The device keeps this one, and the server the other.
  await choice("Two pages side by side on a wide screen", "Never").click();
  const saved = page.waitForResponse((answer) => /page-settings$/.test(answer.url()));
  await choice("How to read", "Left to right").focus();
  await page.keyboard.press("ArrowRight");
  expect((await saved).status()).toBe(200);
  await expect(choice("How to read", "Right to left")).toBeChecked();
  await page.keyboard.press("Escape");
  await expect(heading(page, "Reader settings")).toHaveCount(0);

  await page.reload();
  await expect(page.getByRole("button", { name: /^Page \d of 5$/ }).first()).toBeAttached();
  await openSettings();
  await expect(choice("How to read", "Right to left")).toBeChecked();
  await expect(choice("Two pages side by side on a wide screen", "Never")).toBeChecked();
  // Other tests read the same comic.
  await page.getByRole("button", { name: "Use the settings of the library" }).click();
  await expect(choice("How to read", "Left to right")).toBeChecked();
});
