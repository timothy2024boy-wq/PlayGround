#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DIST_DIR="$PROJECT_DIR/dist"
PORT="${PORT:-3000}"
RUNNER_TEMP="${RUNNER_TEMP:-/home/runner/work/_temp}"
METADATA_DIR="${OPENCODE_WEB_DIR:-$RUNNER_TEMP/omgithub-web}"
export PROJECT_DIR DIST_DIR PORT
export METADATA_DIR

# This is a dependency-free static project; there is nothing to install.
/usr/bin/time -p mkdir -p "$DIST_DIR"
/usr/bin/time -p cp "$PROJECT_DIR/index.html" "$DIST_DIR/index.html"
/usr/bin/time -p mkdir -p "$METADATA_DIR"
/usr/bin/time -p node -e 'const fs=require("node:fs"); const p=process.env.PROJECT_DIR,d=process.env.DIST_DIR; fs.writeFileSync(process.env.METADATA_DIR+"/deployment-output.json", JSON.stringify({project:p,directory:d})+"\n")'

# Keep the static server in the foreground so the controller can supervise it.
/usr/bin/time -p node --input-type=module -e '
import { createServer } from "node:http";
import { readFileSync, statSync } from "node:fs";
import { resolve, extname, join } from "node:path";
const root = resolve(process.env.DIST_DIR);
const types = { ".html":"text/html; charset=utf-8", ".js":"text/javascript; charset=utf-8", ".css":"text/css; charset=utf-8", ".json":"application/json", ".png":"image/png", ".jpg":"image/jpeg", ".svg":"image/svg+xml" };
const server = createServer((req,res) => {
  try {
    const pathname = decodeURIComponent(new URL(req.url, "http://localhost").pathname);
    let file = resolve(root, "." + pathname);
    if (file !== root && !file.startsWith(root + "/")) { res.writeHead(403); res.end("Forbidden"); return; }
    if (statSync(file).isDirectory()) file = join(file, "index.html");
    const body = readFileSync(file);
    res.writeHead(200, { "Content-Type": types[extname(file)] || "application/octet-stream", "Cache-Control":"no-store" });
    res.end(body);
  } catch { res.writeHead(404); res.end("Not found"); }
});
server.listen(Number(process.env.PORT), "0.0.0.0", () => console.log(`Serving ${root} on port ${process.env.PORT}`));
'