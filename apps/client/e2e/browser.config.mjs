// SPDX-License-Identifier: MPL-2.0

import { defineConfig, devices } from "@playwright/test";

import { PORT, STATE } from "./app.mjs";

export default defineConfig({
  testMatch: "browser.spec.mjs",
  reporter: "list",
  // The first start of the app takes a few seconds on a busy computer.
  expect: { timeout: 15_000 },
  globalSetup: "./sign-in.setup.mjs",
  use: {
    ...devices["Desktop Chrome"],
    baseURL: `http://127.0.0.1:${PORT}`,
    storageState: STATE,
  },
  webServer: { command: "node server.mjs", port: PORT },
});
