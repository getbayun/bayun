// SPDX-License-Identifier: MPL-2.0
// A file of its own, because the server lets the page run no other scripts (ADR-0084).

addEventListener("flutter-first-frame", () => document.getElementById("loading").remove());
