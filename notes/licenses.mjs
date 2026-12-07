// Writes dist/LICENSES.txt: the license of every package esbuild put into notes.js, read from
// the packages themselves (dist/meta.json, esbuild's metafile), so the notices match the bundle.
import { existsSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const meta = JSON.parse(readFileSync("dist/meta.json", "utf8"));
const packages = new Set();
for (const input of Object.keys(meta.inputs)) {
  const match = input.match(/node_modules\/((?:@[^/]+\/)?[^/]+)\//);
  if (match) packages.add(match[1]);
}
const sections = [...packages].sort().map((name) => {
  const dir = join("node_modules", name);
  const manifest = JSON.parse(readFileSync(join(dir, "package.json"), "utf8"));
  const file = readdirSync(dir).find((entry) => /^licen[cs]e/i.test(entry));
  if (!file || !existsSync(join(dir, file))) throw new Error(`${name} has no license file`);
  const text = readFileSync(join(dir, file), "utf8").trim();
  return `${name} ${manifest.version} (${manifest.license})\n\n${text}`;
});
writeFileSync(
  "dist/LICENSES.txt",
  `The notes panel bundles these packages (notes.js):\n\n${sections.join("\n\n---\n\n")}\n`,
);
