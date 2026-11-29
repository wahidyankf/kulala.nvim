## Description

Briefly describe what this PR does.

## Type of Change

- [ ] Bug fix
- [ ] New feature
- [ ] Documentation update
- [ ] Refactoring
- [ ] Tree-sitter grammar change

## Checklist

- [ ] I have read the [CONTRIBUTING.md](../CONTRIBUTING.md) guidelines
- [ ] The change is on a task branch and targets `main`
- [ ] `bash scripts/run.sh test:quick` and `bash scripts/run.sh test:integration` pass locally
- [ ] Documentation is updated in the Markdown sources (the `doc/*.txt` files are generated)
- [ ] The `quality-gate` check is green

> [!NOTE]
> Neovim help files will be generated automatically from `.md` documentation, so no need to edit `.txt` files manually.

### If this PR includes tree-sitter grammar changes:

- [ ] Updated version in `lua/tree-sitter/tree-sitter.json`
- [ ] Built tree-sitter (`tree-sitter generate && tree-sitter build`)
- [ ] Verified no parse errors in HTTP files
- [ ] Did NOT auto-update tree snapshots (only update when explicitly requested)

## Related Issues

Link any related issues: Fixes #123, Closes #456
