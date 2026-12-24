#!/usr/bin/env bash

set -o pipefail

PANDOC_DIR=./scripts/pandoc
PROJECT_NAME=kulala
VIM_VERSION="Neovim >= 0.8.0"
TOC=true
DESCRIPTION="A fully-featured REST Client Interface for Neovim."
DEDUP_SUBHEADINGS=true
TREESITTER=true
IGNORE_RAWBLOCKS=false

PRE_BUILD_TOC="lua $PANDOC_DIR/build-toc.lua"
TOC_FILE="./docs/docs/index.md"
CMD="$PANDOC_DIR/panvimdoc.sh --vim-version \"$VIM_VERSION\" --toc $TOC --description \"$DESCRIPTION\" --dedup-subheadings $DEDUP_SUBHEADINGS --treesitter $TREESITTER --ignore-rawblocks $IGNORE_RAWBLOCKS --scripts-dir $PANDOC_DIR"

PRE_CODE_BLOCKS="lua $PANDOC_DIR/normalize-code-blocks.lua"
PRE_CODE_IMPORTS="lua $PANDOC_DIR/include-imports.lua"

failed_files=0

process_file() {
  local file=$1
  local project_name=$2
  local cmd="$CMD --project-name \"$project_name\"" # --input-file \"$file\""

  [ "$3" == "--include-imports" ] && cmd="$PRE_CODE_IMPORTS | $cmd"
  cmd="cat $1 | $PRE_CODE_BLOCKS | $cmd"

  echo "Processing $file as project $project_name"
  eval "$cmd"
}

process_files() {
  local dir=$1
  local depth=$2
  local search_pattern=$3
  local extra_flags=$4

  # Process substitution keeps the loop in this shell, so failed_files records a failed file for the exit status.
  while read -r file; do
    filename=$(basename "$file")
    project_name="$PROJECT_NAME.${filename%.*}"
    process_file "$file" "$project_name" "$extra_flags" || failed_files=1
  done < <(find "$dir" -maxdepth $depth -type f ! -name "todo.md" -name "$search_pattern")
}


if [ -n "$1" ]; then
  process_files . 10 "$1" "$2"
else
  eval "$PRE_BUILD_TOC" || {
    echo "vimdocs.sh: the table of contents could not be built" >&2
    exit 1
  }
  process_files . 1 "NEWS.md"
  process_files . 1 "README.md"
  process_files ./docs/docs 10 "*.md"
  process_files ./docs/docs 10 "*.mdx" --include-imports
  rm -f "$TOC_FILE"
fi

if [[ "${GITHUB_ACTIONS:-false}" != "true" ]]; then
  echo "Generating help tags..."
  nvim --headless -c "helptags doc" -c "quit"
fi

if ((failed_files != 0)); then
  echo "vimdocs.sh: at least one file failed to convert" >&2
  exit 1
fi
