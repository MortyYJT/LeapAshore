// One source for the Web rules and the native JavaScriptCore bundle.
import { build } from "esbuild";
import { fileURLToPath } from "node:url";

const [, , outfile] = process.argv;
if (!outfile) throw new Error("Expected an output file for Rules.js");
await build({
  entryPoints: [fileURLToPath(new URL("./Rules.ts", import.meta.url))],
  outfile,
  format: "iife",
  globalName: "LeapRules",
  platform: "browser",
  bundle: true,
  target: "safari16",
  minify: true,
  define: { "process.env.NODE_ENV": '"production"' },
});
