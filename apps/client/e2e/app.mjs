// SPDX-License-Identifier: MPL-2.0

/** Opens the app and waits until it describes itself to screen readers. */
export async function open(page, address = "/") {
  await page.goto(`/#${address}`);
  await page.getByRole("heading", { level: 1 }).waitFor();
}
