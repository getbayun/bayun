// SPDX-License-Identifier: MPL-2.0
// Fills the server with a few comics. The titles and pictures are made up here.

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import zlib from "node:zlib";

const COMICS = [
  "Senvar/Senvar v01.cbz",
  "Senvar/Senvar v02.cbz",
  "Senvar/Senvar v03.cbz",
  "Senvar/Senvar c10.5.cbz",
  "Moon Lantern/Moon Lantern v01.cbz",
  "Moon Lantern/Moon Lantern v02.cbz",
  "The Quiet Kiln.cbz",
  // Long enough for a strip of numbers.
  ...Array.from({ length: 60 }, (_, i) => `Long Pier/Long Pier c${i + 1}.cbz`),
];
const PAGES = 5;

const number = (value, size = 4) => {
  const bytes = Buffer.alloc(size);
  if (size === 4) bytes.writeUInt32LE(value);
  else bytes.writeUInt16LE(value);
  return bytes;
};

/** A PNG in one colour with a lighter stripe. */
function picture(hue, page) {
  const [width, height] = [200, 300];
  const rows = Buffer.alloc((1 + width) * height);
  for (let y = 0; y < height; y++) {
    const isStripe = Math.floor(y / 30) === page + 2;
    rows.fill(isStripe ? 1 : 0, y * (1 + width) + 1, (y + 1) * (1 + width));
  }
  const header = Buffer.alloc(13);
  header.writeUInt32BE(width, 0);
  header.writeUInt32BE(height, 4);
  header.set([8, 3], 8);
  const colors = Buffer.from([hue, 90, 255 - hue, 240, 230, 210]);
  const chunk = (type, data) => {
    const body = Buffer.concat([Buffer.from(type), data]);
    const [length, sum] = [Buffer.alloc(4), Buffer.alloc(4)];
    length.writeUInt32BE(data.length);
    sum.writeUInt32BE(zlib.crc32(body));
    return Buffer.concat([length, body, sum]);
  };
  return Buffer.concat([
    Buffer.from("\x89PNG\r\n\x1a\n", "latin1"),
    chunk("IHDR", header),
    chunk("PLTE", colors),
    chunk("IDAT", zlib.deflateSync(rows)),
    chunk("IEND", Buffer.alloc(0)),
  ]);
}

/** A CBZ, which is a ZIP. The pictures are already compressed. */
function comic(pages) {
  const [files, list] = [[], []];
  let offset = 0;
  for (const [index, data] of pages.entries()) {
    const name = Buffer.from(`${index + 1}.png`);
    const about = Buffer.concat([
      number(20, 2), number(0, 2), number(0, 2), number(0), number(zlib.crc32(data)),
      number(data.length), number(data.length), number(name.length, 2), number(0, 2),
    ]);
    const file = Buffer.concat([number(0x04034b50), about, name, data]);
    files.push(file);
    list.push(number(0x02014b50), number(20, 2), about, Buffer.alloc(10), number(offset), name);
    offset += file.length;
  }
  const index = Buffer.concat(list);
  const count = number(pages.length, 2);
  return Buffer.concat([
    ...files, index, number(0x06054b50), Buffer.alloc(4), count, count,
    number(index.length), number(offset), number(0, 2),
  ]);
}

/** Adds the comics as the administrator who is signed in on this page. */
export async function addLibrary(page) {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), "bayun-e2e-comics-"));
  for (const [index, name] of COMICS.entries()) {
    const file = path.join(folder, name);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    const pages = Array.from({ length: PAGES }, (_, i) => picture((index * 35) % 256, i));
    fs.writeFileSync(file, comic(pages));
  }

  const api = (method, address, body, profile) =>
    page.evaluate(
      async ([method, address, body, profile]) => {
        const answer = await fetch(`/api/v1/${address}`, {
          method,
          headers: {
            "x-bayun-app": "1",
            ...(body && { "content-type": "application/json" }),
            ...(profile && { "x-profile-id": profile }),
          },
          body: body && JSON.stringify(body),
        });
        const text = await answer.text();
        if (!answer.ok) throw new Error(`${method} ${address}: ${text}`);
        return text && JSON.parse(text);
      },
      [method, address, body, profile],
    );

  const { id } = await api("POST", "admin/libraries", {
    name: "Comics",
    root_path: folder,
    default_kind: "comic",
  });
  const done = `admin/jobs?state=finished&library_id=${id}`;
  while ((await api("GET", done)).items.length === 0) await page.waitForTimeout(200);
  const account = await api("GET", "account");
  await api("PATCH", `admin/accounts/${account.id}`, { library_ids: [id] });
  const profile = (await api("GET", "profiles")).items[0].id;
  await api("PATCH", `profiles/${profile}`, { library_ids: [id] });

  // Volume 1 of Senvar is read, and Moon Lantern is started.
  const read = async (series, page) => {
    const found = await api("GET", `series?q=${series}`, null, profile);
    const works = `works?series_id=${found.items[0].id}`;
    const [work] = (await api("GET", works, null, profile)).items;
    const { editions } = await api("GET", `works/${work.id}`, null, profile);
    const progress = `renditions/${editions[0].renditions[0].id}/progress`;
    const place = { type: "page", index: page };
    const body = { position: place, read_at: new Date().toISOString() };
    await api("PUT", progress, body, profile);
  };
  await read("Senvar", PAGES - 1);
  await read("Moon", 1);
}
