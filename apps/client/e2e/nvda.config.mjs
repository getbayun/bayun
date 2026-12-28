// SPDX-License-Identifier: MPL-2.0

import { withGuidepup } from "@guidepup/playwright";
import { devices } from "@playwright/test";

import { PORT, STATE } from "./app.mjs";

export default withGuidepup({
  testMatch: "nvda.spec.mjs",
  timeout: 5 * 60 * 1000,
  reporter: "list",
  globalSetup: "./sign-in.setup.mjs",
  use: {
    ...devices["Desktop Chrome"],
    baseURL: `http://127.0.0.1:${PORT}`,
    storageState: STATE,
  },
  webServer: { command: "node server.mjs", port: PORT },
});
