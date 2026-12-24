import fs from 'node:fs';
import path from 'node:path';

import { Assert } from './assertions.js';
import { BUNDLE_DIR } from './bundle.js';

// The script engine runs as a Node process, and its global-variables file sits beside the bundle.
// client.global is synchronous because scripts read a value on the line that follows the write.
const GLOBAL_VARIABLES_FILEPATH = path.join(BUNDLE_DIR, '..', 'global_variables.json');

// A script is plain JavaScript, so a saved value can be a string, a number or an object. The values stay unknown here, and a
// reader narrows the ones it needs. Only the file must be an object: one value of another type never discards the rest.
type GlobalVariables = Record<string, unknown>;

const isGlobalVariables = (value: unknown): value is GlobalVariables =>
  typeof value === 'object' && value !== null && !Array.isArray(value);

const getGlobalVariables = (): GlobalVariables => {
  if (!fs.existsSync(GLOBAL_VARIABLES_FILEPATH)) {
    return {};
  }
  const value: unknown = JSON.parse(fs.readFileSync(GLOBAL_VARIABLES_FILEPATH, { encoding: 'utf8' }));
  return isGlobalVariables(value) ? value : {};
};

const writeGlobalVariables = (json: Readonly<GlobalVariables>): void => {
  fs.writeFileSync(GLOBAL_VARIABLES_FILEPATH, JSON.stringify(json));
};

export const Client = {
  assert: Assert,
  exit: (): void => {
    process.exit();
  },
  global: {
    clear: (key: string): void => {
      const json = getGlobalVariables();
      if (key in json) {
        Reflect.deleteProperty(json, key);
      }
      writeGlobalVariables(json);
    },
    clearAll: (): void => {
      fs.writeFileSync(GLOBAL_VARIABLES_FILEPATH, '{}');
    },
    get: (key: string): unknown => getGlobalVariables()[key],
    isEmpty: (): boolean => {
      const noItemsInObject = 0;
      return Object.keys(getGlobalVariables()).length === noItemsInObject;
    },
    set: (key: string, value: unknown): void => {
      const json = getGlobalVariables();
      json[key] = value;
      writeGlobalVariables(json);
    },
  },
  log: (...args: readonly unknown[]): void => {
    console.log(...args);
  },
  test: (name: string | undefined, fn: () => void): void => {
    Assert.test(name, fn);
  },
};
