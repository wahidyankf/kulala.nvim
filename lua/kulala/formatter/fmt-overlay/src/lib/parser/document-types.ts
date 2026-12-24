// The shapes of a parsed .http document, as the upstream parser produces them. The builder needs only these types.
export interface Header {
  readonly key: string;
  readonly value: string;
}

export interface BlockRequest {
  readonly method: string;
  readonly url: string;
  readonly httpVersion: string;
  readonly headers: readonly Header[];
  readonly body: string | null;
}

export interface Metadata {
  readonly key: string;
  readonly value: string;
}

export interface PreRequestScript {
  readonly script: string;
  readonly inline: boolean;
}

export interface PostRequestScript {
  readonly script: string;
  readonly inline: boolean;
}

export interface Variable {
  readonly key: string;
  readonly value: string;
}

export interface BlockRequestSeparator {
  readonly text: string | null;
}

export interface Block {
  readonly requestSeparator: BlockRequestSeparator;
  readonly metadata: readonly Metadata[];
  readonly comments: readonly string[];
  readonly request: BlockRequest | null;
  readonly preRequestScripts: readonly PreRequestScript[];
  readonly postRequestScripts: readonly PostRequestScript[];
  readonly responseRedirect: string | null;
}

export interface Document {
  readonly variables: readonly Variable[];
  readonly blocks: readonly Block[];
}
