// SPDX-License-Identifier: MPL-2.0
// Starts a real Bayun server with a new database and the web build of the app.

import { spawn, spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

import { LOGIN, PASSWORD, PORT } from "./app.mjs";

const root = path.resolve(import.meta.dirname, "../../..");
const program = path.join(
  root,
  "target/debug",
  process.platform === "win32" ? "bayun.exe" : "bayun",
);
const env = {
  ...process.env,
  BAYUN_DATA_DIR: fs.mkdtempSync(path.join(os.tmpdir(), "bayun-e2e-")),
  BAYUN_LISTEN: `127.0.0.1:${PORT}`,
  BAYUN_WEB_DIR: path.join(root, "apps/client/build/web"),
};

const created = spawnSync(program, ["admin", "create", LOGIN], {
  env,
  input: `${PASSWORD}\n`,
  stdio: ["pipe", "inherit", "inherit"],
});
if (created.status !== 0) throw created.error ?? new Error("no administrator");
spawn(program, { env, stdio: "inherit" }).on("exit", (code) => process.exit(code ?? 1));
