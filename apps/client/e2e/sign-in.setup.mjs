// SPDX-License-Identifier: MPL-2.0
// Signs in once, so that the other tests start in the library.

import { chromium } from "@playwright/test";

import { open, signIn, STATE } from "./app.mjs";

export default async function setup(config) {
  const { baseURL, channel, headless } = config.projects[0].use;
  const browser = await chromium.launch({ channel, headless });
  const page = await browser.newPage({ baseURL, locale: "en-US" });
  await open(page);
  await signIn(page);
  await page.context().storageState({ path: STATE });
  await browser.close();
}
