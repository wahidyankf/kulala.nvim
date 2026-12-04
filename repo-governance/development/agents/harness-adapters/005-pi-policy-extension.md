---
description: >-
  States what the Pi extension that guards secret and environment files allows and refuses, and what Pi does not do for
  this repository.
when_to_use: >-
  Use when changing a Pi extension or the protected-path policy, or when a Pi tool call is refused.
---

# Pi Policy Extension

[agent-policy.js](../../../../.pi/extensions/agent-policy.js) judges every Pi model tool call with
[agent-secret-guard.mjs](../../../../.pi/lib/agent-secret-guard.mjs) against
[agent-policy.json](../../../../.agents/agent-policy.json). It protects environment files and the `secrets` and
`credentials` folders. This repository tracks no compute guard, so the extension judges paths only. These observations
were made against Pi 1.4.0; verify them again before relying on a newer release.

## What It Refuses

- Every call that names a protected path, in any letter case, directly or through a link.
- Every call it cannot judge: a missing or invalid policy or classifier refuses.
- A built-in tool call that carries an argument the tool does not declare, so the policy judges the call Pi runs.
- A `grep` with an including glob. `grep` runs only without one: no glob, an empty one, or one that starts with `!`.

Before judging, the extension rewrites a path as Pi's tools do before they open it, such as a leading `@`, `~`, or a
file URL. It reads the words of a shell command and is not a sandbox.

## Precondition: Git Ignores Every Protected Path

The extension judges what a call names, not what a search returns, so `.gitignore` ignores every path the policy
protects, in every letter case. No nested ignore file may re-include one. Protection by ignore rules applies only inside
a Git checkout.

## What Pi Does Not Do

- It loads project extensions only from `.pi/extensions/` under the directory it was started in, and only in a project
  you trust. A session started in a subdirectory, or without trust, has no guard.
- It has no built-in subagents. An extension you install reads `.pi/agents/`, so a generated adapter proves nothing
  about discovery.
- It has no built-in web tool, so its profile declares the network grant unsupported.

## Enforcement

The `script-tests` gate runs [pi-agent-policy.test.sh](../../../../scripts/pi-agent-policy.test.sh), which loads the
extension against a disposable checkout holding the repository's own policy files. That a given Pi session loaded it is unenforced by decision, because only a live session shows it.
