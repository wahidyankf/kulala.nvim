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
  "lua/cli/argparse.lua", -- vendored: third-party argparse module
  "lua/kulala/lib/shlex/**", -- vendored: third-party shlex module
  "lua/tree-sitter/**", -- generated: tree-sitter parser output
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

-- Script fixtures run inside the plugin's Lua script environment, which provides `request` and `client`.
files["tests/functional/scripts/*.lua"] = {
  globals = {
    "request",
    "client",
  },
}
