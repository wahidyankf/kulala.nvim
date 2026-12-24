// Types of the request data that the engine writes. The values live in request-data.ts.
export type RequestVariables = Record<string, unknown>;

export interface RequestJson {
  body: string | object;
  body_computed: string | undefined;
  body_raw: string;
  environment: Record<string, unknown>;
  headers: Record<string, string>;
  headers_raw: Record<string, string>;
  method: string;
  url: string;
  url_raw: string;
}

export interface HeaderObject {
  getRawValue: () => string | undefined;
  name: () => string;
  tryGetSubstituted: () => string;
}
