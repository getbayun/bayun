// SPDX-License-Identifier: MPL-2.0

import { expect } from "@playwright/test";

export const PORT = 8321;
export const LOGIN = "tavi";
export const PASSWORD = "correct horse";

/** The cookie and settings of a browser that has signed in. */
export const STATE = "test-results/signed-in.json";

/** Opens the app and waits until it describes itself to screen readers. */
export async function open(page, address = "/") {
  await page.goto(address);
  await page.getByRole("heading", { level: 1 }).waitFor();
}

/** Presses Tab until the element has the focus. The app moves it a moment later. */
export async function tabTo(page, element) {
  for (let i = 0; i < 12; i++) {
    await page.keyboard.press("Tab");
    await page.waitForTimeout(200);
    if (await element.evaluate((e) => e === document.activeElement)) return;
  }
  throw new Error(`Tab never reached ${element}`);
}

/** Fills in the screen that asks for the login and password. */
export async function signIn(page, password = PASSWORD) {
  await type(page, "Login", LOGIN);
  await type(page, "Password", password);
  await page.getByRole("button", { name: "Sign in" }).click();
  if (password === PASSWORD) {
    // Checking a password is slow on purpose, and slower in a debug build.
    const library = page.getByRole("tab", { name: "Library" });
    await expect(library).toBeAttached({ timeout: 20_000 });
  }
}

/** Types like a person. Flutter gets the text only of a field that has the focus. */
export async function type(page, name, text, role = "textbox") {
  const field = page.getByRole(role, { name });
  await expect(async () => {
    await field.focus();
    await page.waitForTimeout(200);
    await page.keyboard.press("ControlOrMeta+a");
    await page.keyboard.type(text);
    await expect(field).toHaveValue(text, { timeout: 500 });
  }).toPass();
}
