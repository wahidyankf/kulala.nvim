// Parity tests for the script engine bundles. Each case runs a user script in the built bundle, as the Lua engine does,
// and checks the output against what the previous npm-built engine printed and saved.
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { describe, it } from 'node:test';
import { fileURLToPath } from 'node:url';
import assert from 'node:assert/strict';

interface Expected {
  asserts: unknown;
  phase: string;
  status: number | null;
  stdout: string;
}

interface RunResult {
  asserts: unknown;
  globals: unknown;
  status: number | null;
  stderr: string;
  stdout: string;
}

interface RunOptions {
  body?: boolean;
  // Saved global variables, written before the script runs, as an earlier run would have left them.
  globals?: Readonly<Record<string, unknown>> | readonly unknown[];
  // The request_asserts.json text that an earlier run would have left, written before the script runs.
  asserts?: string;
}

const DIST = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'dist');

// The request, response and body files that the engine reads beside each script.
const DATA: Record<string, string> = {
  'body.txt': '{"document_var": "hello", "n": 2}',
  'headers.txt': 'HTTP/1.1 200 OK\nContent-Type: application/json\nX-Id: 7\n',
  'request.json':
    '{\n  "body": "{\\"a\\":1}",\n  "body_computed": "{\\"a\\":1}",\n  "body_raw": "{\\"a\\":1}",\n  "environment": {\n    "host": "example.com",\n    "nested": {\n      "x": 1\n    }\n  },\n  "headers": {\n    "Content-Type": "application/json",\n    "X-Key": "abc"\n  },\n  "headers_raw": {\n    "Content-Type": "application/json",\n    "X-Key": "{{key}}"\n  },\n  "method": "GET",\n  "url": "https://example.com/api?key1=v1",\n  "url_raw": "https://example.com/api?key1=v1"\n}',
};

// Runs one user script in the phase bundle, in a fresh directory laid out as the engine lays it out.
const runScript = (phase: string, script: string, options: Readonly<RunOptions> = {}): RunResult => {
  const root = mkdtempSync(path.join(tmpdir(), 'kulala-engine-'));
  try {
    const sub = path.join(root, 'req', 'sub');
    mkdirSync(sub, { recursive: true });
    for (const [name, text] of Object.entries(DATA)) {
      if (name !== 'body.txt' || options.body !== false) {
        writeFileSync(path.join(root, name), text);
      }
    }
    writeFileSync(path.join(root, 'req', 'request_variables.json'), '{"TOKEN_RAW":"tok"}');
    if (options.globals !== undefined) {
      writeFileSync(path.join(root, 'req', 'global_variables.json'), JSON.stringify(options.globals));
    }
    if (options.asserts !== undefined) {
      writeFileSync(path.join(root, 'request_asserts.json'), options.asserts);
    }
    const bundle = readFileSync(path.join(DIST, `${phase}.js`), 'utf8');
    const file = path.join(sub, 's.js');
    writeFileSync(file, `${bundle}\n${script}`);
    const run = spawnSync(process.execPath, [file], {
      cwd: root,
      encoding: 'utf8',
      env: { PATH: process.env.PATH },
    });
    const assertsFile = path.join(root, 'request_asserts.json');
    const asserts: unknown = existsSync(assertsFile) ? JSON.parse(readFileSync(assertsFile, 'utf8')) : null;
    const globalsFile = path.join(root, 'req', 'global_variables.json');
    const globals: unknown = existsSync(globalsFile) ? JSON.parse(readFileSync(globalsFile, 'utf8')) : null;
    return {
      asserts,
      globals,
      status: run.status,
      stderr: run.stderr.split(root).join('<root>'),
      stdout: run.stdout.split(root).join('<root>'),
    };
  } finally {
    rmSync(root, { force: true, recursive: true });
  }
};

// Expected output, recorded from the npm-built engine at the base commit.
const EXPECTED: Record<string, Expected> = {
  'a_suite_pre.js': {
    asserts: null,
    phase: 'pre_request',
    status: 0,
    stdout: 'in: outer\nafter: ""\n',
  },
  'b_suite_set_post.js': {
    asserts: {
      results: [
        {
          message: 'one',
          name: 'manual',
          status: true,
        },
      ],
      status: true,
    },
    phase: 'post_request',
    status: 0,
    stdout: 'set ok\n',
  },
  'c_body_post.js': {
    asserts: {
      results: [
        {
          message: 'Assertion failed: expected "hello", got "[object Object]"',
          name: '',
          status: false,
        },
        {
          message: 'missing text: expected "zzz", got "[object Object]"',
          name: '',
          status: false,
        },
        {
          message: 'json n: expected "2", got "2"',
          name: '',
          status: true,
        },
      ],
      status: false,
    },
    phase: 'post_request',
    status: 0,
    stdout: 'body done\n',
  },
  'd_msgs_post.js': {
    asserts: {
      results: [
        {
          message: 'objects: expected "[object Object]", got "[object Object]"',
          name: '',
          status: false,
        },
        {
          message: 'arr: expected "x", got "1,2"',
          name: '',
          status: false,
        },
        {
          message: 'long: expected "zz", got "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa..."',
          name: '',
          status: false,
        },
        {
          message: 't: expected "true", got "false"',
          name: '',
          status: false,
        },
        {
          message: 'f: expected "false", got "false"',
          name: '',
          status: true,
        },
        {
          message: 'Assertion succeeded: expected "200", got "200"',
          name: '',
          status: true,
        },
        {
          message: 'hdr: expected "7", got "7"',
          name: '',
          status: true,
        },
      ],
      status: false,
    },
    phase: 'post_request',
    status: 0,
    stdout: 'msgs done\n',
  },
  'e_long_pre.js': {
    asserts: {
      results: [
        {
          message: 'long needle: expected "needle", got "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx..."',
          name: '',
          status: true,
        },
        {
          message: 'num: expected "1", got "12345"',
          name: '',
          status: false,
        },
      ],
      status: false,
    },
    phase: 'pre_request',
    status: 0,
    stdout: 'long done\n',
  },
};

const CASES: Record<string, string> = {
  'a_suite_pre.js':
    'client.test("outer", function () { console.log("in:", client.assert.testSuite); }); console.log("after:", JSON.stringify(client.assert.testSuite));',
  'b_suite_set_post.js':
    'client.assert.testSuite = "manual"; client.assert(true, "one"); client.assert.testSuite = ""; console.log("set ok");',
  'c_body_post.js':
    'client.assert.bodyHas("hello"); client.assert.bodyHas("zzz", "missing text"); client.assert.jsonHas("n", 2, "json n"); console.log("body done");',
  'd_msgs_post.js':
    'client.assert.same({a:1}, {a:1}, "objects"); client.assert.same([1,2], "x", "arr"); client.assert.hasString("a".repeat(60), "zz", "long"); client.assert.true(false, "t"); client.assert.false(false, "f"); client.assert.responseHas("status", 200); client.assert.headersHas("X-Id", "7", "hdr"); console.log("msgs done");',
  'e_long_pre.js':
    'client.assert.hasString("x".repeat(80) + "needle", "needle", "long needle"); client.assert.hasString(12345, "1", "num"); console.log("long done");',
};

await describe('script engine parity with the npm build', async () => {
  await Promise.all(
    Object.entries(CASES).map(async ([name, script]: readonly [string, string]) => {
      await it(name, () => {
        const expected = EXPECTED[name];
        assert.ok(expected);
        const actual = runScript(expected.phase, script);
        assert.equal(actual.status, expected.status);
        assert.equal(actual.stdout, expected.stdout);
        assert.deepEqual(actual.asserts, expected.asserts);
      });
    }),
  );

  await it('keeps every saved global variable when a script sets one, whatever the type of the others', () => {
    const actual = runScript(
      'pre_request',
      'console.log(client.global.get("count") === 5 ? "count kept" : "count lost"); client.global.set("added", "yes");',
      { globals: { count: 5, keep: 'text', nested: { x: 1 } } },
    );
    assert.equal(actual.status, 0);
    assert.equal(actual.stdout, 'count kept\n');
    assert.deepEqual(actual.globals, { added: 'yes', count: 5, keep: 'text', nested: { x: 1 } });
  });

  await it('keeps the template error that a Symbol in an assertion message always raised', () => {
    const actual = runScript('post_request', 'client.assert.same(Symbol("a"), Symbol("a"));');
    assert.equal(actual.status, 1);
    assert.equal(actual.stderr.includes('Cannot convert a Symbol value to a string'), true);
  });

  await it('replaces a global variables file that holds a JSON array before it sets a value', () => {
    const actual = runScript('pre_request', 'client.global.set("added", "yes");', { globals: [] });
    assert.equal(actual.status, 0);
    assert.deepEqual(actual.globals, { added: 'yes' });
  });

  await it('discards saved assert results whose entries do not have the result shape', () => {
    const actual = runScript('post_request', 'client.assert(true, "one");', {
      asserts: '{"results":["ok"],"status":"yes"}',
    });
    assert.equal(actual.status, 0);
    assert.deepEqual(actual.asserts, { results: [{ message: 'one', name: '', status: true }], status: true });
  });

  await it('fails a bodyHas on a missing body with the same error as before', () => {
    const actual = runScript('post_request', 'client.assert.bodyHas("x");', { body: false });
    assert.equal(actual.status, 1);
    assert.equal(actual.stderr.includes("Cannot read properties of null (reading 'length')"), true);
  });
});
