import fs from 'node:fs';
import path from 'node:path';

import { BUNDLE_DIR, readJsonFile } from './bundle.js';
import type { RequestJson, RequestVariables, HeaderObject } from './request-types.js';
import { isRecord } from './utils.js';

// The engine writes these files beside the bundle: request.json two levels up, the variables file beside it.
export const REQUEST_FILEPATH = path.join(BUNDLE_DIR, '..', '..', 'request.json');
export const REQUEST_VARIABLES_FILEPATH = path.join(BUNDLE_DIR, 'request_variables.json');

const isRequestJson = (value: unknown): value is RequestJson => isRecord(value);

// The engine writes request.json itself, so a value that is an object is taken as the request.
export const readRequest = (): RequestJson => {
  const value = readJsonFile(REQUEST_FILEPATH);
  if (!isRequestJson(value)) {
    throw new Error('request.json is not a JSON object');
  }
  return value;
};

export const getRequestVariables = (): RequestVariables => {
  try {
    const value = readJsonFile(REQUEST_VARIABLES_FILEPATH);
    return isRecord(value) ? value : {};
  } catch {
    return {};
  }
};

export const writeRequestVariables = (variables: Readonly<RequestVariables>): void => {
  fs.writeFileSync(REQUEST_VARIABLES_FILEPATH, JSON.stringify(variables));
};

export const getHeaderObject = (
  headerName: string,
  headerRawValue: string | undefined,
  headerValue: string | undefined,
): HeaderObject | null => {
  if (headerValue === undefined) {
    return null;
  }
  return {
    getRawValue: () => headerRawValue,
    name: () => headerName,
    tryGetSubstituted: () => headerValue,
  };
};
