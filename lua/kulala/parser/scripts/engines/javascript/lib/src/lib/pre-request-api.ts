import type { HeaderObject } from './request-types.js';
import { getHeaderObject, getRequestVariables, readRequest, writeRequestVariables } from './request-data.js';
import { getObjectValueByPath, setObjectValueByPath } from './utils.js';

const req = readRequest();

const variables = {
  get: (key: string): unknown => {
    const value = getObjectValueByPath(getRequestVariables(), key);
    return value === undefined ? null : value;
  },
  set: (key: string, value: string): void => {
    writeRequestVariables(setObjectValueByPath(getRequestVariables(), key, value));
  },
};

const body = {
  getComputed: (): string | undefined => req.body_computed,
  getRaw: (): string => req.body_raw,
  tryGetSubstituted: (): string | object => req.body,
};

const headers = {
  all: (): HeaderObject[] => {
    const items: HeaderObject[] = [];
    for (const [key, value] of Object.entries(req.headers)) {
      const item = getHeaderObject(key, req.headers_raw[key], value);
      if (item !== null) {
        items.push(item);
      }
    }
    return items;
  },
  findByName: (headerName: string): HeaderObject | null =>
    getHeaderObject(headerName, req.headers_raw[headerName], req.headers[headerName]),
};

const url = {
  getRaw: (): string => req.url_raw,
  tryGetSubstituted: (): string => req.url,
};

const environment = {
  get: (name: string): unknown => {
    const value = getObjectValueByPath(req.environment, name);
    return value === undefined ? null : value;
  },
  getName: (name: string): string | null => {
    if (name in req.environment) {
      return req.environment[name] ?? null;
    }
    return null;
  },
};

const skip = (): void => {
  variables.set('__skip_request', 'true');
};

export const Request = {
  body,
  contentType: { charset: null, mimeType: null },
  environment,
  headers,
  iteration: (): unknown => variables.get('__iteration'),
  method: (): string => req.method,
  skip,
  status: null,
  url,
  variables,
};
