// Builds public/data/i18n/th-game.json from GGG's public trade data in English and Thai.
//
// Input folder (default scripts/trade-data/) must contain the JSON responses of:
//   en-items.json   <- https://www.pathofexile.com/api/trade2/data/items
//   th-items.json   <- https://th.pathofexile.com/api/trade2/data/items
//   en-stats.json   <- https://www.pathofexile.com/api/trade2/data/stats
//   th-stats.json   <- https://th.pathofexile.com/api/trade2/data/stats
//   en-static.json  <- https://www.pathofexile.com/api/trade2/data/static   (optional)
//   th-static.json  <- https://th.pathofexile.com/api/trade2/data/static    (optional)
//
// Usage: node scripts/build-th-game.mjs [inputDir]

import { readFileSync, writeFileSync, mkdirSync, existsSync } from "fs";
import { join, dirname } from "path";
import { fileURLToPath } from "url";

const here = dirname(fileURLToPath(import.meta.url));
const inDir = process.argv[2] || join(here, "trade-data");
const outFile = join(here, "..", "public", "data", "i18n", "th-game.json");

const load = (f) => {
  const p = join(inDir, f);
  return existsSync(p) ? JSON.parse(readFileSync(p, "utf8")) : null;
};

const names = {};
const stats = [];
let pairs = 0, skipped = 0;

function addName(en, th) {
  if (!en || !th || en === th) return;
  if (names[en] && names[en] !== th) return; // keep first mapping on conflict
  names[en] = th;
  pairs++;
}

// --- items: align entries by category and position ---
const enItems = load("en-items.json"), thItems = load("th-items.json");
if (enItems && thItems) {
  const thById = new Map(thItems.result.map((c) => [c.id, c]));
  for (const cat of enItems.result) {
    const tc = thById.get(cat.id);
    if (!tc) continue;
    addName(cat.label, tc.label);
    if (tc.entries.length !== cat.entries.length) { skipped += cat.entries.length; continue; }
    cat.entries.forEach((e, i) => {
      const t = tc.entries[i];
      addName(e.type, t.type);
      if (e.name) addName(e.name, t.name);
    });
  }
}

// --- stats: entries share ids across languages ---
const enStats = load("en-stats.json"), thStats = load("th-stats.json");
if (enStats && thStats) {
  const thText = new Map();
  for (const cat of thStats.result) for (const e of cat.entries) thText.set(e.id, e.text);
  const seen = new Set();
  for (const cat of enStats.result) {
    for (const e of cat.entries) {
      const th = thText.get(e.id);
      if (!th || !e.text) continue;
      // one visible line per entry; multi-line stats are split line by line
      const enLines = e.text.split("\n"), thLines = th.split("\n");
      if (enLines.length !== thLines.length) continue;
      enLines.forEach((en, i) => {
        const key = en + "\u0000" + thLines[i];
        if (seen.has(key)) return;
        seen.add(key);
        stats.push({ en, th: thLines[i] });
      });
    }
  }
}

// --- static (currency, fragments, ...) ---
const enStatic = load("en-static.json"), thStatic = load("th-static.json");
if (enStatic && thStatic) {
  const thText = new Map();
  for (const cat of thStatic.result) for (const e of cat.entries) thText.set(e.id, e.text);
  for (const cat of enStatic.result) for (const e of cat.entries) addName(e.text, thText.get(e.id));
}

mkdirSync(dirname(outFile), { recursive: true });
writeFileSync(outFile, JSON.stringify({ source: "GGG trade data (en/th)", names, stats }));
console.log(`names: ${Object.keys(names).length} (${pairs} pairs, ${skipped} skipped), stats: ${stats.length}`);
console.log(`wrote ${outFile}`);
