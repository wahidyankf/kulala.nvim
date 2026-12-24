import fs from 'node:fs';
import path from 'node:path';

import { BUNDLE_DIR, readJsonFile } from './bundle.js';
import { Response } from './post-request-response.js';
import { isRecord } from './utils.js';

const REQUEST_ASSERTS_FILEPATH = path.join(BUNDLE_DIR, '..', '..', 'request_asserts.json');

const SHORT_VALUE_LIMIT = 50;
const SHORT_VALUE_PREFIX = 47;
const DEFAULT_TEST_SUITE = 'Test Suite';

interface AssertResult {
  message: string;
  name: string;
  status: boolean;
}

interface Asserts {
  results: AssertResult[];
  status: boolean;
}

interface AssertFunction {
  (value: unknown, message?: string): void;
  test: (name: string | undefined, fn: () => void) => void;
  true: (value: unknown, message?: string) => void;
  false: (value: unknown, message?: string) => void;
  same: (value: unknown, expected: unknown, message?: string) => void;
  hasString: (value: unknown, expected: string, message?: string) => void;
  responseHas: (key: string, expected: unknown, message?: string) => void;
  headersHas: (key: string, expected: unknown, message?: string) => void;
  bodyHas: (expected: string, message?: string) => void;
  jsonHas: (key: string, expected: unknown, message?: string) => void;
  save: (status: boolean, message?: string, expected?: unknown, value?: unknown) => void;
}

// The name of the test that is running. client.assert.testSuite reads and writes it.
let currentTestSuite = '';

const isAssertResult = (value: unknown): value is AssertResult =>
  isRecord(value) &&
  typeof value.message === 'string' &&
  typeof value.name === 'string' &&
  typeof value.status === 'boolean';

const isAsserts = (value: unknown): value is Asserts =>
  isRecord(value) &&
  Array.isArray(value.results) &&
  value.results.every(isAssertResult) &&
  typeof value.status === 'boolean';

const defaultAsserts = (): Asserts => ({ results: [], status: true });

const getAsserts = (): Asserts => {
  if (!fs.existsSync(REQUEST_ASSERTS_FILEPATH)) {
    return defaultAsserts();
  }
  try {
    const value = readJsonFile(REQUEST_ASSERTS_FILEPATH);
    return isAsserts(value) ? value : defaultAsserts();
  } catch (error) {
    console.log(error);
    return defaultAsserts();
  }
};

const getNestedValue = (obj: unknown, key: string): unknown => {
  let current: unknown = obj;
  for (const part of key.split('.')) {
    if (current === null || typeof current !== 'object') {
      return undefined;
    }
    current = Reflect.get(current, part);
  }
  return current;
};

// A template string throws for a Symbol, as the engine always did; String() would print it instead.
const templateText = (value: unknown): string => {
  if (typeof value === 'symbol') {
    throw new TypeError('Cannot convert a Symbol value to a string');
  }
  return String(value);
};

const save = (status: boolean, message?: string, expected?: unknown, value?: unknown): void => {
  const statusStr = status ? 'succeeded' : 'failed';
  const name = currentTestSuite;

  let text = message ?? `Assertion ${statusStr}`;
  text +=
    expected !== undefined && expected !== null
      ? `: expected "${templateText(expected)}", got "${templateText(value)}"`
      : '';

  try {
    const asserts = getAsserts();

    asserts.results.push({ message: text, name, status });
    asserts.status &&= status;

    fs.writeFileSync(REQUEST_ASSERTS_FILEPATH, JSON.stringify(asserts));
  } catch (error) {
    console.log(error);
  }
};

const test = (name: string | undefined, fn: () => void): void => {
  currentTestSuite = name ?? DEFAULT_TEST_SUITE;
  try {
    fn();
  } catch (error) {
    console.log(error);
  }
  currentTestSuite = '';
};

// The value that an assertion message shows. A long string is cut short, as the message always did. A long
// non-string value fails on its length check, as it always did.
const shortValue = (value: unknown): unknown => {
  if (value === null || value === undefined) {
    throw new TypeError(`Cannot read properties of ${String(value)} (reading 'length')`);
  }
  if (typeof value === 'string') {
    return value.length > SHORT_VALUE_LIMIT ? `${value.slice(0, SHORT_VALUE_PREFIX)}...` : value;
  }
  if (
    (typeof value === 'object' || typeof value === 'function') &&
    Number(Reflect.get(value, 'length')) > SHORT_VALUE_LIMIT
  ) {
    throw new TypeError('value.substring is not a function');
  }
  return value;
};

const hasString = (value: unknown, expected: string, message?: string): void => {
  const status = typeof value === 'string' && value.includes(expected);
  save(status, message, expected, shortValue(value));
};

const assertOne = (value: unknown, message?: string): void => {
  save(Boolean(value), message);
};

const Assert = Object.assign(assertOne, {
  bodyHas: (expected: string, message?: string): void => {
    hasString(Response.body, expected, message);
  },
  false: (value: unknown, message?: string): void => {
    const status = value === false;
    save(status, message, false, !status);
  },
  hasString,
  headersHas: (key: string, expected: unknown, message?: string): void => {
    const value = Response.headers.valueOf(key);
    save(value === expected, message, expected, value);
  },
  jsonHas: (key: string, expected: unknown, message?: string): void => {
    const json = Response.body;
    let status = false;
    let value: unknown = null;

    if (typeof json === 'object') {
      value = getNestedValue(json, key);
      status = value === expected;
    }

    save(status, message, expected, value);
  },
  responseHas: (key: string, expected: unknown, message?: string): void => {
    const value: unknown = Reflect.get(Response, key);
    save(value === expected, message, expected, value);
  },
  same: (value: unknown, expected: unknown, message?: string): void => {
    save(value === expected, message, expected, value);
  },
  save,
  test,
  true: (value: unknown, message?: string): void => {
    const status = value === true;
    save(status, message, true, status);
  },
});

// The testSuite property is one that a script can read and assign, as it always was.
Object.defineProperty(Assert, 'testSuite', {
  enumerable: true,
  get: (): string => currentTestSuite,
  set: (suite: string): void => {
    currentTestSuite = suite;
  },
});

export { Assert };
export type { AssertFunction };
