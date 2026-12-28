// SPDX-License-Identifier: MPL-2.0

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
