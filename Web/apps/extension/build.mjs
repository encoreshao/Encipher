import { build } from "esbuild";
import { cpSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";

const out = "dist/chromium";
mkdirSync(out, { recursive: true });
await build({
  entryPoints: { background: "src/background/background.ts", popup: "src/popup/popup.ts", welcome: "src/welcome/welcome.ts", menu: "src/menu/menu.ts", savebar: "src/savebar/savebar.ts" },
  bundle: true,
  format: "esm",
  target: "chrome133",
  outdir: out,
});
await build({ entryPoints: { content: "src/content/content.ts" }, bundle: true, format: "iife", target: "chrome133", outdir: out });
cpSync("src/menu/menu.html", `${out}/menu.html`);
cpSync("src/savebar/savebar.html", `${out}/savebar.html`);
cpSync("src/popup/popup.html", `${out}/popup.html`);
cpSync("src/welcome/welcome.html", `${out}/welcome.html`);
cpSync("src/ui/encipher.css", `${out}/encipher.css`);
cpSync("icons", `${out}/icons`, { recursive: true });
cpSync("../../../Packages/EncipherKit/Sources/EncipherUtilities/Resources/eff_large_wordlist.txt", `${out}/wordlist.txt`);
const manifest = JSON.parse(readFileSync("manifest.json", "utf8"));
manifest.key = readFileSync("manifest-key.txt", "utf8").trim();
writeFileSync(`${out}/manifest.json`, JSON.stringify(manifest, null, 2));
