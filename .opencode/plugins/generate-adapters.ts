// Generate this machine's agent adapters when OpenCode loads this project and when it creates a session here. The script
// bounds its own wait, reports its failure as one warning, and exits 0, so nothing here waits for it.
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { fileURLToPath } from 'node:url';

const script = fileURLToPath(new URL('../../scripts/generate-local-adapters.sh', import.meta.url));
const runScript = promisify(execFile);

interface Events {
  readonly subscribe: (filter: { readonly types: readonly string[] }) => AsyncIterable<unknown>;
}

interface ScriptFailure {
  readonly message: string;
  readonly stderr: string;
}

function isScriptFailure(value: unknown): value is ScriptFailure {
  return (
    typeof value === 'object' &&
    value !== null &&
    'message' in value &&
    typeof value.message === 'string' &&
    'stderr' in value &&
    typeof value.stderr === 'string'
  );
}

// The warning the script left, or undefined when it left none. A failed run reports its own message when stderr is empty.
async function runOnce(): Promise<string | undefined> {
  try {
    const { stderr } = await runScript('bash', [script]);
    return stderr.trim() || undefined;
  } catch (error: unknown) {
    if (!isScriptFailure(error)) {
      return 'adapter generation failed';
    }
    return error.stderr.trim() || error.message;
  }
}

const generateAdapters = {
  id: 'generate-adapters',
  setup: async ({ event }: { readonly event: Events }): Promise<void> => {
    let running = false;
    const generate = async (): Promise<void> => {
      if (running) {
        return;
      }
      running = true;
      const warning = await runOnce();
      running = false;
      if (warning !== undefined) {
        console.warn(warning);
      }
    };
    // OpenCode can create a project's first session before it loads the project's plugins, so loading generates too.
    // The starts are deliberately not awaited: plugin setup must not wait for the script. The no-void exception in the
    // config keeps no-floating-promises satisfied for those fire-and-forget starts.
    void generate();
    void (async () => {
      try {
        for await (const _ of event.subscribe({ types: ['session.created'] })) {
          void generate();
        }
      } catch (error: unknown) {
        console.warn(`warning: adapter generation stopped watching: ${String(error)}`);
      }
    })();
  },
};

export default generateAdapters;
