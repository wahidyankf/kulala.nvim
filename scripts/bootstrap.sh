#!/usr/bin/env bash
# Fills .tests with the versions pinned in scripts/tool-pins.conf. This is the only step that uses the network.
# Idempotent: each artefact is checked first, so a second run downloads nothing and changes nothing.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TESTS="$ROOT/.tests"
TOOLS="$TESTS/tools"
BIN="$TOOLS/bin"
DL="$TESTS/cache/downloads"
PINS="$ROOT/scripts/tool-pins.conf"

# Keep every package manager cache inside .tests.
export XDG_CACHE_HOME="$TESTS/cache/xdg"
export PIP_CACHE_DIR="$TESTS/cache/pip"
export TMPDIR="${TMPDIR:-/var/tmp}"

log() { printf 'bootstrap: %s\n' "$*"; }
die() { printf 'bootstrap: %s\n' "$*" >&2; exit 1; }
need() { command -v "$1" > /dev/null 2>&1 || die "required tool not found on PATH: $1"; }

set -a
# shellcheck source=tool-pins.conf
. "$PINS"
set +a

[[ "$(uname -m)" == "x86_64" ]] || die "only x86_64 Linux is pinned"
for tool in curl git gcc python3 node pnpm tar sha256sum; do need "$tool"; done
[[ "$(node -p 'process.versions.node')" == "$NODE_VERSION" ]] || die "Node $NODE_VERSION is pinned; found $(node -p 'process.versions.node'). mise.toml pins it: run mise install."
[[ "$(pnpm --version)" == "$PNPM_VERSION" ]] || die "pnpm $PNPM_VERSION is pinned; found $(pnpm --version). mise.toml pins it: run mise install."

mkdir -p "$BIN" "$DL" "$TESTS/data/nvim/lazy" "$TESTS/data/nvim/site/parser" "$TESTS/data/nvim/site/queries"

# fetch URL DEST SHA256: download once, verify the checksum, never replace a verified file.
fetch() {
  local url=$1 dest=$2 want=$3
  if [[ -f $dest ]] && printf '%s  %s\n' "$want" "$dest" | sha256sum -c --status; then return 0; fi
  mkdir -p "$(dirname "$dest")"
  curl -fsSL --retry 3 -o "$dest.part" "$url" || die "download failed: $url"
  printf '%s  %s\n' "$want" "$dest.part" | sha256sum -c --status || die "checksum mismatch: $url"
  mv "$dest.part" "$dest"
}

# git_pin REPO SHA DIR: clone once, then check out the exact commit.
git_pin() {
  local repo=$1 sha=$2 dir=$3
  if [[ -e $dir/.git ]] && [[ "$(git -C "$dir" rev-parse HEAD 2> /dev/null || true)" == "$sha" ]]; then
    log "pinned checkout present: ${dir#"$ROOT/"} at ${sha:0:12}"
    return 0
  fi
  if [[ ! -e $dir/.git ]]; then
    rm -rf "$dir"
    git clone --quiet --filter=blob:none --no-checkout "$repo" "$dir" || die "clone failed: $repo"
  fi
  git -C "$dir" checkout --quiet --detach "$sha" || die "commit $sha not found in $repo"
  log "checked out ${dir#"$ROOT/"} at ${sha:0:12}"
}

# link TARGET LINK: create or repair a symlink without touching it when it is already right.
link() {
  [[ "$(readlink "$2" 2> /dev/null || true)" == "$1" ]] || ln -sfn "$1" "$2"
}

# write_if_changed PATH: stdin replaces PATH only when the content differs, so an unchanged file and its directory stay as they are.
write_if_changed() {
  local path=$1 content
  content="$(cat)"
  if [[ -f $path && "$(cat "$path")" == "$content" ]]; then return 0; fi
  printf '%s\n' "$content" > "$path.part" && mv "$path.part" "$path"
}

# Plugin settings: the state file the plugin reads at .tests/state/nvim/kulala/settings.json. The functions that read and
# write it are in scripts/bootstrap-settings.sh.
export SETTINGS="$TESTS/state/nvim/kulala/settings.json"
# shellcheck source=bootstrap-settings.sh
. "$ROOT/scripts/bootstrap-settings.sh"

# 1. lazy.nvim and nvim-treesitter: pinned git checkouts under .tests/data/nvim/lazy.
git_pin "$LAZY_NVIM_REPO" "$LAZY_NVIM_SHA" "$TESTS/data/nvim/lazy/lazy.nvim"
git_pin "$NVIM_TREESITTER_REPO" "$NVIM_TREESITTER_SHA" "$TESTS/data/nvim/lazy/nvim-treesitter"

# 2. hererocks at a pinned commit builds Lua 5.1.5 and LuaRocks 3.13.0 in .tests/tools/lua.
fetch "https://raw.githubusercontent.com/luarocks/hererocks/$HEREROCKS_COMMIT/hererocks.py" \
  "$TOOLS/hererocks/hererocks.py" "$HEREROCKS_SHA256"
LUA_ENV="$TOOLS/lua"
if [[ ! -x "$LUA_ENV/bin/luarocks" ]]; then
  log "building Lua $LUA_VERSION and LuaRocks $LUAROCKS_VERSION"
  python3 -I "$TOOLS/hererocks/hererocks.py" "$LUA_ENV" -l "$LUA_VERSION" -r "$LUAROCKS_VERSION" \
    --no-readline --downloads "$TESTS/cache/hererocks" || die "hererocks failed"
else
  log "present: Lua and LuaRocks env in ${LUA_ENV#"$ROOT/"}"
fi

# 3. Rocks at exact versions, installed with their dependencies pinned in this list (--deps-mode none).
for entry in busted:BUSTED_VERSION luassert:LUASSERT_VERSION say:SAY_VERSION penlight:PENLIGHT_VERSION \
  lua_cliargs:LUA_CLIARGS_VERSION luafilesystem:LUAFILESYSTEM_VERSION luasystem:LUASYSTEM_VERSION dkjson:DKJSON_VERSION \
  mediator_lua:MEDIATOR_LUA_VERSION ansicolors:ANSICOLORS_VERSION luacov:LUACOV_VERSION luacheck:LUACHECK_VERSION \
  lua-term:LUA_TERM_VERSION argparse:ARGPARSE_VERSION; do
  rock="${entry%%:*}"
  var="${entry##*:}"
  version="${!var}"
  if [[ -d "$LUA_ENV/lib/luarocks/rocks-5.1/$rock/$version" ]]; then
    continue
  fi
  log "installing rock $rock $version"
  "$LUA_ENV/bin/luarocks" install --deps-mode none "$rock" "$version" > /dev/null || die "luarocks install $rock $version failed"
done
link "$LUA_ENV/bin/busted" "$BIN/busted"
link "$LUA_ENV/bin/luacheck" "$BIN/luacheck"
link "$LUA_ENV/bin/lua" "$BIN/lua"
link "$LUA_ENV/bin/luarocks" "$BIN/luarocks"

# 4. Node tools. The lint, format, and type-check tools come from the root package.json, installed with a frozen pnpm
# lock into the root node_modules and linked into .tests/tools/bin. The runtime no longer runs npm or prettier.
# pnpm itself is linked too, so health finds it in .tests/tools/bin. The link takes the pnpm on PATH, which may be a mise
# shim; the shim finds its tool from the name it is run as, so the link keeps that name. A pnpm already on the bin path
# is this link, so it is left alone.
pnpm_path="$(command -v pnpm)"
if [[ $pnpm_path != "$BIN/pnpm" ]]; then link "$pnpm_path" "$BIN/pnpm"; fi
log "installing the root lint, format, and type tools with pnpm"
(cd "$ROOT" && pnpm install --frozen-lockfile --reporter silent > /dev/null) || die "pnpm install failed for the root tools"
for tool in oxlint oxfmt tsgolint; do
  link "$ROOT/node_modules/.bin/$tool" "$BIN/$tool"
done
# The typed lint reads the types of the docs site and of the tree-sitter package from their own frozen installs. The
# scripts stay off: the lint needs the types, and the native tree-sitter build is not a gate.
log "installing the docs and tree-sitter workspaces with pnpm for the typed lint"
(cd "$ROOT/docs" && pnpm install --frozen-lockfile --ignore-scripts --reporter silent > /dev/null) || die "pnpm install failed for the docs workspace"
(cd "$ROOT/lua/tree-sitter" && pnpm install --frozen-lockfile --ignore-scripts --reporter silent > /dev/null) || die "pnpm install failed for the tree-sitter workspace"
# The engine library is checked with its own lock installed, so the typed lint resolves the same types as a local checkout.
(cd "$ROOT/lua/kulala/parser/scripts/engines/javascript/lib" && pnpm install --frozen-lockfile --ignore-scripts --reporter silent > /dev/null) || die "pnpm install failed for the engine library"
# 5. yamllint at an exact version, installed with pip --target into .tests/tools/pylib.
PYLIB="$TOOLS/pylib"
if [[ ! -d "$PYLIB/yamllint-$YAMLLINT_VERSION.dist-info" ]]; then
  log "installing yamllint $YAMLLINT_VERSION"
  python3 -m pip install --quiet --disable-pip-version-check --target "$PYLIB" "yamllint==$YAMLLINT_VERSION" || die "pip install yamllint failed"
fi
write_if_changed "$BIN/yamllint" <<EOF
#!/usr/bin/env bash
exec env PYTHONPATH="$PYLIB" python3 -m yamllint "\$@"
EOF
chmod +x "$BIN/yamllint"

# 6. stylua release zip, checksum-verified, extracted per version.
STYLUA_DIR="$TOOLS/stylua-$STYLUA_VERSION"
if [[ ! -x "$STYLUA_DIR/stylua" ]]; then
  fetch "https://github.com/JohnnyMorganz/StyLua/releases/download/v$STYLUA_VERSION/stylua-linux-x86_64.zip" \
    "$DL/stylua-$STYLUA_VERSION.zip" "$STYLUA_SHA256"
  mkdir -p "$STYLUA_DIR"
  python3 -I -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$DL/stylua-$STYLUA_VERSION.zip" "$STYLUA_DIR"
  chmod +x "$STYLUA_DIR/stylua"
fi
link "$STYLUA_DIR/stylua" "$BIN/stylua"

# 7. jq binary, checksum-verified.
JQ_BIN="$TOOLS/jq-$JQ_VERSION"
if [[ ! -x $JQ_BIN ]]; then
  fetch "https://github.com/jqlang/jq/releases/download/jq-$JQ_VERSION/jq-linux-amd64" "$JQ_BIN" "$JQ_SHA256"
  chmod +x "$JQ_BIN"
fi
link "$JQ_BIN" "$BIN/jq"

# 8. xmllint: the system one when on PATH, otherwise the pinned libxml2-utils package unpacked without root.
# shellcheck source=bootstrap-xmllint.sh
. "$ROOT/scripts/bootstrap-xmllint.sh"
ensure_xmllint

# 9. kulala_http tree-sitter parser, compiled from the tracked generated parser.c (no grammar download).
PARSER="$TESTS/data/nvim/site/parser/kulala_http.so"
if [[ ! -f $PARSER || $ROOT/lua/tree-sitter/src/parser.c -nt $PARSER ]]; then
  gcc -shared -fPIC -O2 -I"$ROOT/lua/tree-sitter/src" -o "$PARSER.part" "$ROOT/lua/tree-sitter/src/parser.c" || die "parser build failed"
  mv "$PARSER.part" "$PARSER"
fi
link "$ROOT/lua/tree-sitter/queries/kulala_http" "$TESTS/data/nvim/site/queries/kulala_http"
# The record the plugin compares with this parser, so a warm .tests whose record is missing or stale gets it too.
ensure_parser_version_record

# 10. JS script build cache, the same tree install_dependencies() would build, so tests never npm-install.
JS_LIB="$ROOT/lua/kulala/parser/scripts/engines/javascript/lib"
JS_BUILD="$TESTS/cache/nvim/kulala/scripts/build"
JS_VER="$(node -p "require('$JS_LIB/package.json').version")"
built_ver="$(setting_get js_build_ver_local)"
if [[ ! -f $JS_BUILD/dist/pre_request.js || ! -f $JS_BUILD/dist/post_request.js || "$built_ver" != "$JS_VER" ]]; then
  log "building JS script engine $JS_VER into ${JS_BUILD#"$ROOT/"}"
  rm -rf "$JS_BUILD"
  mkdir -p "$(dirname "$JS_BUILD")"
  cp -R "$JS_LIB" "$JS_BUILD"
  pnpm --dir "$JS_BUILD" install --frozen-lockfile --ignore-scripts > /dev/null || die "JS install failed"
  js_build_out="$(pnpm --dir "$JS_BUILD" run build 2>&1)" || {
    printf '%s\n' "$js_build_out" >&2
    die "JS build failed"
  }
  setting_set js_build_ver_local "$JS_VER"
else
  log "present: JS script engine $JS_VER"
fi

# 11. kulala-fmt: the fmt submodule at its pinned commit, built with pnpm from a copy that the converter overlay patches.
# The identity matches lua/kulala/formatter/fmt.lua: the overlay manifest, the submodule package, and the node that builds.
git_pin "https://github.com/mistweaverco/kulala-fmt.git" "$KULALA_FMT_COMMIT" "$ROOT/fmt"
FMT_BUILD="$TESTS/cache/nvim/kulala/fmt"
FMT_OVERLAY="$ROOT/lua/kulala/formatter/fmt-overlay"
NODE_BIN="$(command -v node)"
# The overlay is maintained code: its own lock installs the types that the typed lint and the typecheck gate read, and each
# file must match its digest in manifest.json before anything is copied.
pnpm --dir "$FMT_OVERLAY" install --frozen-lockfile --ignore-scripts --reporter silent > /dev/null || die "converter overlay install failed"
node -p "Object.entries(require('$FMT_OVERLAY/manifest.json').files).map(([f, d]) => d + '  ' + f).join('\n')" \
  | (cd "$FMT_OVERLAY" && sha256sum -c - > /dev/null) || die "the converter overlay does not match its manifest.json"
FMT_IDENTITY="$(bash "$ROOT/scripts/fmt-identity.sh")"
if [[ ! -f $FMT_BUILD/dist/cli.cjs || "$(setting_get fmt_build_ver_local)" != "$FMT_IDENTITY" ]]; then
  log "building kulala-fmt ${KULALA_FMT_COMMIT:0:12} into ${FMT_BUILD#"$ROOT/"}"
  rm -rf "$FMT_BUILD"
  mkdir -p "$(dirname "$FMT_BUILD")"
  cp -R "$ROOT/fmt" "$FMT_BUILD"
  rm -rf "$FMT_BUILD/.git"
  node -p "Object.keys(require('$FMT_OVERLAY/manifest.json').files).join('\n')" | while IFS= read -r relative; do
    mkdir -p "$(dirname "$FMT_BUILD/$relative")"
    cp "$FMT_OVERLAY/$relative" "$FMT_BUILD/$relative"
  done
  pnpm --dir "$FMT_BUILD" install --frozen-lockfile --ignore-scripts > /dev/null || die "kulala-fmt install failed"
  # The Node headers come from the running Node when it ships them, as lua/kulala/formatter/fmt.lua chooses them.
  node_prefix="$(dirname "$(dirname "$("$NODE_BIN" -p process.execPath)")")"
  nodedir_args=()
  if [[ -f $node_prefix/include/node/common.gypi ]]; then nodedir_args=(--nodedir "$node_prefix"); fi
  pnpm --dir "$FMT_BUILD" exec node-gyp rebuild --directory "$FMT_BUILD/node_modules/@mistweaverco/tree-sitter-kulala" \
    "${nodedir_args[@]}" > /dev/null || die "kulala-fmt native build failed"
  pnpm --dir "$FMT_BUILD" run build > /dev/null || die "kulala-fmt build failed"
  setting_set fmt_build_ver_local "$FMT_IDENTITY"
else
  log "present: kulala-fmt ${KULALA_FMT_COMMIT:0:12}"
fi

# 12. vale: the prose linter behind scripts/lint.sh check-docs, checksum-verified tarball.
VALE_DIR="$TOOLS/vale-$VALE_VERSION"
if [[ ! -x $VALE_DIR/vale ]]; then
  fetch "https://github.com/errata-ai/vale/releases/download/v$VALE_VERSION/vale_${VALE_VERSION}_Linux_64-bit.tar.gz" \
    "$DL/vale-$VALE_VERSION.tar.gz" "$VALE_SHA256"
  mkdir -p "$VALE_DIR"
  tar -xzf "$DL/vale-$VALE_VERSION.tar.gz" -C "$VALE_DIR" vale || die "vale extraction failed"
  chmod +x "$VALE_DIR/vale"
fi
link "$VALE_DIR/vale" "$BIN/vale"

# 13. ripgrep: the search tool the search checks use, checksum-verified tarball, linked as rg.
RG_DIR="$TOOLS/ripgrep-$RIPGREP_VERSION"
if [[ ! -x $RG_DIR/rg ]]; then
  fetch "https://github.com/BurntSushi/ripgrep/releases/download/$RIPGREP_VERSION/ripgrep-$RIPGREP_VERSION-x86_64-unknown-linux-musl.tar.gz" \
    "$DL/ripgrep-$RIPGREP_VERSION.tar.gz" "$RIPGREP_SHA256"
  mkdir -p "$RG_DIR"
  tar -xzf "$DL/ripgrep-$RIPGREP_VERSION.tar.gz" -C "$RG_DIR" --strip-components=1 \
    "ripgrep-$RIPGREP_VERSION-x86_64-unknown-linux-musl/rg" || die "ripgrep extraction failed"
  chmod +x "$RG_DIR/rg"
fi
link "$RG_DIR/rg" "$BIN/rg"

# 14. Git hooks: a relative path, so each linked worktree runs its own .githooks. Git resolves it from the top of the
# worktree a hook runs in. The setting is written to the repository config that all worktrees share.
if git -C "$ROOT" rev-parse --is-inside-work-tree > /dev/null 2>&1; then
  hooks_path="$(git -C "$ROOT" config --get core.hooksPath || true)"
  if [[ "$hooks_path" != ".githooks" ]]; then
    git -C "$ROOT" config core.hooksPath .githooks
    log "set core.hooksPath to .githooks (was: ${hooks_path:-unset})"
  else
    log "present: core.hooksPath is .githooks"
  fi
else
  log "not a Git checkout: core.hooksPath not set"
fi

log "done: .tests is ready for scripts/tests.sh"
