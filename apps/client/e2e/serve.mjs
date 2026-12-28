// SPDX-License-Identifier: MPL-2.0
// Serves the web build of the app for the tests.

import fs from "node:fs";
import http from "node:http";
import path from "node:path";

const root = path.resolve(import.meta.dirname, "../build/web");
const types = {
  ".html": "text/html",
  ".js": "text/javascript",
  ".json": "application/json",
  ".mjs": "text/javascript",
  ".svg": "image/svg+xml",
  ".wasm": "application/wasm",
};

http
  .createServer((request, response) => {
    const { pathname } = new URL(request.url, "http://localhost");
    // Like the server: an address without a dot is a screen of the app.
    const isScreen = !path.basename(pathname).includes(".");
    const file = path.join(root, isScreen ? "index.html" : pathname);
    if (!file.startsWith(root) || !fs.existsSync(file)) {
      response.writeHead(404).end();
      return;
    }
    const type = types[path.extname(file)] ?? "application/octet-stream";
    response.writeHead(200, { "Content-Type": type });
    fs.createReadStream(file).pipe(response);
  })
  .listen(8321, "127.0.0.1");
