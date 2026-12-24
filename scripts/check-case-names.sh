#!/usr/bin/env bash
# Compares tracked names with the names on disk and the module references in tracked sources, by exact case. A case-only
# rename that Git did not record passes on a case-insensitive disk and breaks a case-sensitive build, so the names are
# compared programmatically: every tracked name must be the name the file has on disk, every relative TypeScript or
# JavaScript import must resolve to a tracked file, and every kulala Lua require must resolve to a tracked module.
# Usage: check-case-names.sh [ROOT]. Exit 0 clean, 1 findings (one line each), 2 the check could not run.
set -euo pipefail

root=${1:-$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)}
command -v node > /dev/null 2>&1 || {
  echo "check-case-names: node is not on PATH; run scripts/bootstrap.sh" >&2
  exit 2
}

program=$(cat << 'JS'
const { execFileSync } = require("node:child_process");
const { readdirSync, readFileSync } = require("node:fs");
const path = require("node:path");

const root = process.env.CASE_ROOT;
const tracked = execFileSync("git", ["-C", root, "ls-files", "-z"], { encoding: "utf8" }).split("\0").filter(Boolean);
const trackedSet = new Set(tracked);
const problems = [];

const listing = new Map();
for (const file of tracked) {
  const dir = path.join(root, path.posix.dirname(file));
  if (!listing.has(dir)) {
    let names = [];
    try {
      names = readdirSync(dir);
    } catch {
      names = [];
    }
    listing.set(dir, new Set(names));
  }
  if (!listing.get(dir).has(path.posix.basename(file))) {
    problems.push(`name    ${file}    on disk the name differs in case or is missing`);
  }
}

const isCode = (file) => /\.(ts|tsx|js|mjs|cjs|mts|cts)$/.test(file);
const codeFiles = tracked.filter(isCode);
const importRe = /(?:from\s+|import\s*\(\s*|require\s*\(\s*|import\s+)["'](\.{1,2}\/[^"']+)["']/g;
for (const file of codeFiles) {
  const dir = path.posix.dirname(file);
  const text = readFileSync(path.join(root, file), "utf8");
  for (const match of text.matchAll(importRe)) {
    const target = path.posix.normalize(path.posix.join(dir, match[1]));
    const stem = target.replace(/\.(js|mjs|cjs)$/, "");
    const candidates = [target, stem + ".ts", stem + ".js", stem + ".mjs", stem + ".cjs", target + ".ts", target + ".js", target + "/index.ts", target + "/index.js"];
    if (!candidates.some((candidate) => trackedSet.has(candidate))) {
      problems.push(`import  ${file}    ${match[1]}`);
    }
  }
}

const luaFiles = tracked.filter((file) => file.endsWith(".lua"));
const requireRe = /require\(?\s*["'](kulala(?:\.[\w-]+)+)["']/g;
for (const file of luaFiles) {
  const text = readFileSync(path.join(root, file), "utf8");
  for (const match of text.matchAll(requireRe)) {
    const rel = match[1].split(".").join("/");
    if (!trackedSet.has("lua/" + rel + ".lua") && !trackedSet.has("lua/" + rel + "/init.lua")) {
      problems.push(`require ${file}    ${match[1]}`);
    }
  }
}

if (problems.length > 0) {
  for (const problem of problems) console.log(problem);
  console.log(`case-names: ${problems.length} problem(s) in ${tracked.length} tracked file(s); a name must match its disk name and each import by exact case`);
  process.exit(1);
}
console.log(`case-names: checked ${tracked.length} tracked file(s), ${codeFiles.length} code file(s) and ${luaFiles.length} Lua file(s); 0 problem(s)`);
JS
)

CASE_ROOT="$root" node -e "$program" || exit $?
