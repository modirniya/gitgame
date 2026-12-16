#!/usr/bin/env bash
# Writes web/src/page-dates.json: for the landing page and every page in web/src/pages.js, the day its file was first
# committed and the day it last changed, from that file's Git history. The build reads it for the sitemap's <lastmod>
# and the articles' datePublished and dateModified (web/vite.config.js); the image is built without the repository's
# history, so the dates are written down here, never taken from the day of the build. Run it after committing a change
# to a page, and commit what it writes.
#
# Usage: scripts/page-dates.sh   # needs the whole history: in a shallow clone, `git fetch --unshallow` first
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

if [[ "$(git rev-parse --is-shallow-repository)" == "true" ]]; then
  echo "a shallow clone has only part of each page's history: git fetch --unshallow, then run this again" >&2
  exit 1
fi

cd web
node --input-type=module -e '
import { execFileSync } from "node:child_process";
import { writeFileSync } from "node:fs";
import { pages } from "./src/pages.js";

const days = (file) =>
  execFileSync("git", ["log", "--follow", "--format=%as", "--", file], { encoding: "utf8" }).trim().split("\n");
const dates = {};
for (const path of ["", ...pages.map((p) => p.path)]) {
  const file = path ? `${path}/index.html` : "index.html";
  const history = days(file);
  if (!history[0]) throw new Error(`${file} has no commits yet: commit it, then run this again`);
  dates[path] = { published: history.at(-1), modified: history[0] };
}
writeFileSync("src/page-dates.json", JSON.stringify(dates, null, 2) + "\n");
'
echo "wrote web/src/page-dates.json"
