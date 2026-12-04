# Pi Binding

- [`extensions/agent-policy.js`](extensions/agent-policy.js) judges every model tool call against
  [the agent path policy](../.agents/agent-policy.json) and refuses a protected path, and a call it cannot judge. It
  also refuses an argument that a Pi built-in tool does not declare, and `grep` with an including glob.
- [`extensions/generate-adapters.js`](extensions/generate-adapters.js) runs
  [the generation script](../scripts/generate-local-adapters.sh) when a session starts.
- [`lib/agent-secret-guard.mjs`](lib/agent-secret-guard.mjs) is the path classification that the extension applies.

The `pi` profile's agent adapters under `.pi/agents/` are generated on each machine and ignored by Git.

## Limits

Pi loads project extensions only from `.pi/` under the directory it starts in, and only in a project you trust. Start it
at the repository root: a session started elsewhere, or without trust, has no guard.

The guard judges paths. It enforces no HIPPO boundary, because this repository tracks no compute guard for any harness.
It reads a shell command's words and is not a sandbox.

Pi has no built-in subagents and no built-in web tool, so a generated adapter proves nothing about discovery, and agents
that need the network are not rendered. These observations were made against Pi 1.4.0. No live model session has been
observed.
