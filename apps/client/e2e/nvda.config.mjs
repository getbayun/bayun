// SPDX-License-Identifier: MPL-2.0

import { withGuidepup } from "@guidepup/playwright";
import { devices } from "@playwright/test";

export default withGuidepup({
  testMatch: "nvda.spec.mjs",
  timeout: 5 * 60 * 1000,
  reporter: "list",
  use: { ...devices["Desktop Chrome"], baseURL: "http://127.0.0.1:8321" },
  webServer: { command: "node serve.mjs", port: 8321 },
});
