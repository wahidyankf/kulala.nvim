import fs from 'node:fs';
import path from 'node:path';

import { BUNDLE_DIR } from './bundle.js';

const RESPONSE_HEADERS_FILEPATH = path.join(BUNDLE_DIR, '..', '..', 'headers.txt');
const RESPONSE_BODY_FILEPATH = path.join(BUNDLE_DIR, '..', '..', 'body.txt');

const DELIMITER = ':';
const DECIMAL_RADIX = 10;
const NO_STATUS = 0;

interface HeaderObject {
  name: string;
  value: string[];
}

type Headers = Record<string, HeaderObject>;

interface ResponseHeaders {
  valueOf: (headerName: string) => string | null;
  valuesOf: (headerName: string) => HeaderObject | null;
  all: () => Headers;
}

export interface ResponseType {
  body: unknown;
  contentType: object;
  headers: ResponseHeaders;
  responseCode: number;
  status: number;
}

let responseCode = NO_STATUS;
let status = NO_STATUS;
let body: unknown = null;
const headers: Headers = {};

if (fs.existsSync(RESPONSE_HEADERS_FILEPATH)) {
  const bodyRaw = fs.readFileSync(RESPONSE_HEADERS_FILEPATH, { encoding: 'utf8' });
  const lines = bodyRaw.split('\n');

  for (const line of lines) {
    if (!line.includes(DELIMITER)) {
      continue;
    }

    const key = line.slice(0, line.indexOf(DELIMITER));
    if (!(key in headers)) {
      headers[key] = { name: key, value: [] };
    }

    headers[key]?.value.push(line.slice(key.length + DELIMITER.length).trim());
  }

  const statusLine = lines[0] ?? '';
  if (statusLine.length > 0) {
    const matches = /HTTP\/\d(?:\.\d)?\s+(?<code>\d+)/u.exec(statusLine);
    const code = matches?.groups?.code;
    responseCode = code === undefined ? NO_STATUS : Number.parseInt(code, DECIMAL_RADIX);
    status = responseCode;
  }
}

if (fs.existsSync(RESPONSE_BODY_FILEPATH)) {
  const bodyRaw = fs.readFileSync(RESPONSE_BODY_FILEPATH, { encoding: 'utf8' });
  try {
    body = JSON.parse(bodyRaw);
  } catch {
    body = bodyRaw;
  }
}

export const Response: ResponseType = {
  body,
  contentType: { charset: null, mimeType: null },
  headers: {
    all: (): Headers => headers,
    valueOf: (headerName: string): string | null => headers[headerName]?.value[0] ?? null,
    valuesOf: (headerName: string): HeaderObject | null => headers[headerName] ?? null,
  },
  responseCode,
  status,
};
