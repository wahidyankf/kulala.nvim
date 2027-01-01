-- Neovim plugin in LuaJIT: the runtime is LuaJIT and Neovim provides the `vim` global.
std = "luajit"
max_line_length = 120
read_globals = {
  "vim",
}

-- Plugin code writes these Neovim tables on purpose (options, variables, environment).
globals = {
  "vim.g",
  "vim.b",
  "vim.w",
  "vim.o",
  "vim.bo",
  "vim.wo",
  "vim.go",
  "vim.env",
}

-- Vendored or generated code is not linted; each entry names its category.
exclude_files = {
  ".tests/**", -- generated: the pinned tools that scripts/bootstrap.sh downloads, not part of the repository
  "lua/cli/argparse.lua", -- vendored: third-party argparse module
  "lua/kulala/lib/shlex/**", -- vendored: third-party shlex module
  "lua/tree-sitter/**", -- generated: tree-sitter parser output
  "scripts/pandoc/include-files.lua", -- vendored: Albert Krewinkel's pandoc filter (MIT), copied upstream
  "scripts/pandoc/logging.lua", -- vendored: William Lupton's logging module (MIT), copied upstream
}

-- Pandoc Lua filters run inside pandoc, which provides PANDOC_* and the pandoc module. Each filter also defines
-- the element hooks that pandoc calls by name, so those hook names are globals by design.
files["scripts/pandoc/**"] = {
  read_globals = { "PANDOC_VERSION", "PANDOC_STATE", "pandoc" },
  globals = {
    "Writer", "Pandoc", "Meta", "Blocks", "RawBlock", "RawInline", "Header", "Para", "Plain", "BlockQuote", "Table",
    "OrderedList", "BulletList", "LineBlock", "HorizontalRule", "Div", "DefinitionList", "CodeBlock", "Str", "Cite",
    "Code", "Emph", "Image", "LineBreak", "Link", "Math", "Note", "Quoted", "SmallCaps", "SoftBreak", "Space", "Span",
    "Text", "Strikeout", "Strong", "Subscript", "Superscript", "Underline",
  },
}

-- Busted supplies the test globals. The test helpers replace these functions and extend these
-- library tables on purpose; their reset functions restore the originals.
files["tests/**"] = {
  std = "+busted",
  globals = {
    "io.write",
    "vim.fn",
    "vim.notify",
    "vim.print",
    "vim.system",
    "string.clean",
    "string.deindent",
    "string.to_string",
    "string.to_table",
    "string.to_object",
  },
}

-- Hermetic unit specs (contract C21). io and os are out of scope in every unit spec, so each use is an undefined-global
-- finding. math.random and the vim host API cannot be removed by luacheck; tests/unit/hermetic.lua stubs them at run
-- time. The helper itself is not a spec, so it keeps io and os: it is the enforcement that replaces them.
files["tests/unit/**/*_spec.lua"] = {
  not_globals = { "io", "os" },
}

-- Binding comments carry each scenario name verbatim (`-- @scenario ...`), so spec comments get a 200-column limit.
-- Code lines keep max_line_length.
files["tests/unit/**"] = { max_comment_line_length = 200 }
files["tests/functional/**"] = { max_comment_line_length = 200 }
files["tests/e2e/**"] = { max_comment_line_length = 200 }

-- The LuaLS declaration files name, as globals, what another host provides: the plugin's script environment gives
-- `request` and `client`, and pandoc gives `pandoc` and `PANDOC_VERSION`.
files["types/**"] = {
  globals = { "request", "client", "pandoc", "PANDOC_VERSION" },
}

-- Script fixtures run inside the plugin's Lua script environment, which provides `request` and `client`.
files["tests/functional/scripts/*.lua"] = {
  globals = {
    "request",
    "client",
  },
}
