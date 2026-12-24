import fs from 'node:fs';
import path from 'node:path';

import { Assert } from './assertions.js';
import { BUNDLE_DIR } from './bundle.js';

// The script engine runs as a Node process, and its global-variables file sits beside the bundle.
// client.global is synchronous because scripts read a value on the line that follows the write.
const GLOBAL_VARIABLES_FILEPATH = path.join(BUNDLE_DIR, '..', 'global_variables.json');

type GlobalVariables = Record<string, string>;

const isGlobalVariables = (value: unknown): value is GlobalVariables => typeof value === 'object' && value !== null;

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
    get: (key: string): string | undefined => getGlobalVariables()[key],
    isEmpty: (): boolean => {
      const noItemsInObject = 0;
      return Object.keys(getGlobalVariables()).length === noItemsInObject;
    },
    set: (key: string, value: string): void => {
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
