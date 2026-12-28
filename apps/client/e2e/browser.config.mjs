// SPDX-License-Identifier: MPL-2.0

import { defineConfig, devices } from "@playwright/test";

export default defineConfig({
  testMatch: "browser.spec.mjs",
  reporter: "list",
  use: { ...devices["Desktop Chrome"], baseURL: "http://127.0.0.1:8321" },
  webServer: { command: "node serve.mjs", port: 8321 },
});
