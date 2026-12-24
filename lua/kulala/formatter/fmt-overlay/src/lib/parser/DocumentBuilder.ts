import { format } from 'oxfmt';

import type { Block, BlockRequest, Document, Header } from './document-types.js';

type GraphQLSyntax = 'graphql' | 'json';

// The upstream index imports DocumentBuilder by this exact file name, so the file keeps its name.
const errorMessage = (error: { readonly message: string }): string => error.message;

async function formatBodySource(source: string, syntax: GraphQLSyntax): Promise<string> {
  const result = await format(`body.${syntax}`, source);
  if (result.errors.length > 0) {
    throw new Error(result.errors.map(errorMessage).join('\n'));
  }
  return result.code;
}

function headerToPascalCase(str: string): string {
  return str
    .split('-')
    .map((word) => word.charAt(0).toUpperCase() + word.slice(1))
    .join('-');
}

function formatFormBody(body: string): string {
  const compact = body.replaceAll('\n', '').replaceAll(/\s+/gu, '');
  const parts = compact.split('&');
  if (parts.length === 1) {
    return compact;
  }
  return parts.join('&\n').replaceAll(/\n\s*\n/gu, '\n');
}

// Get header value based on case insensitive key
function getHeader(headers: readonly Header[], key: string): string | undefined {
  const found = headers.find((candidate) => candidate.key.toLowerCase() === key.toLowerCase());
  return found?.value.toLowerCase();
}

// Helper function to split GraphQL body and variables
function splitGraphQLBody(body: string): {
  query: string;
  variables: string | null;
} {
  // Split on first occurrence of two newlines followed by a JSON-like structure
  const parts = body.split(/\n\s*\n(?<json>\s*\{)/u);

  if (parts.length > 1) {
    // Rejoin the JSON part if it was split
    const variables = parts.slice(1).join('');
    return {
      query: (parts[0] ?? '').trim(),
      variables: variables.trim(),
    };
  }

  return {
    query: body.trim(),
    variables: null,
  };
}

function getFormatParser(headers: readonly Header[]): GraphQLSyntax | null {
  if (getHeader(headers, 'x-request-type') === 'graphql') {
    return 'graphql';
  }
  if (getHeader(headers, 'content-type') === 'application/json') {
    return 'json';
  }
  return null;
}

function replaceCommentPrefix(comment: string): string {
  return comment.replace(/^\/\//u, '#');
}

type Placeholder = readonly [key: string, original: string];

function preservePlaceholders(body: string): {
  placeholders: Placeholder[];
  replacedBody: string;
} {
  const placeholderRegex = /(?<!")\{\{\$?\w+\}\}(?!")/gu;
  const placeholders: Placeholder[] = [];

  const replacedBody = body
    .replaceAll(placeholderRegex, (match: string) => {
      const key = `__KULALA_FMT_PLACEHOLDER_${placeholders.length}__`;
      placeholders.push([key, match]);
      return `"${key}"`;
    })
    .replaceAll('__""__KULALA_FMT_PLACEHOLDER_', '____KULALA_FMT_PLACEHOLDER_');

  return { placeholders, replacedBody };
}

function restorePlaceholders(formattedBody: string, placeholders: readonly Placeholder[]): string {
  let restoredBody = formattedBody;
  const placeholdersLength = placeholders.length;
  let idx = 0;
  for (const [key, original] of placeholders) {
    const firstQuote = idx === 0 ? '"' : '';
    const lastQuote = idx === placeholdersLength - 1 ? '"' : '';
    restoredBody = restoredBody.replace(`${firstQuote}${key}${lastQuote}`, () => original);
    idx++;
  }
  return restoredBody;
}

// A body that does not format stops the run: its message is printed and the process exits with status 1.
async function exitOnFormatError(run: () => Promise<string>): Promise<string> {
  try {
    return await run();
  } catch (error: unknown) {
    console.log(error instanceof Error ? error.message : error);
    return process.exit(1);
  }
}

async function formatGraphQLBody(body: string): Promise<string> {
  const { replacedBody, placeholders } = preservePlaceholders(body);
  const { query, variables } = splitGraphQLBody(replacedBody);

  const formattedQuery = await formatBodySource(query, 'graphql');

  // Format the variables if they exist
  let formattedVariables = '';
  if (variables !== null && variables !== '') {
    formattedVariables = await formatBodySource(variables, 'json');
  }
  let formatted = formattedQuery.trim();
  if (formattedVariables !== '') {
    formatted += `\n\n${formattedVariables.trim()}`;
  }
  return restorePlaceholders(formatted, placeholders).trim();
}

async function formatJsonBody(body: string): Promise<string> {
  const { replacedBody, placeholders } = preservePlaceholders(body);
  const formatted = await formatBodySource(replacedBody, 'json');
  return restorePlaceholders(formatted, placeholders).trim();
}

async function formatRequestBody(
  body: string,
  headers: readonly Header[],
  parser: GraphQLSyntax | null,
): Promise<string> {
  if (parser === 'graphql') {
    return exitOnFormatError(async () => formatGraphQLBody(body));
  }
  if (parser === 'json') {
    return exitOnFormatError(async () => formatJsonBody(body));
  }
  if (getHeader(headers, 'content-type') === 'application/x-www-form-urlencoded') {
    return formatFormBody(body);
  }
  return body;
}

// The header name as the request's HTTP version writes it.
function formatHeaderKey(key: string, httpVersion: string): string {
  switch (httpVersion) {
    case 'HTTP/1.0':
    case 'HTTP/1.1': {
      return headerToPascalCase(key);
    }
    case 'HTTP/2':
    case 'HTTP/3': {
      return key.toLowerCase();
    }
    default: {
      return key;
    }
  }
}

async function buildRequest(request: BlockRequest, formatBody: boolean): Promise<string> {
  const parser = getFormatParser(request.headers);
  let output = `${request.method} ${request.url} ${request.httpVersion}\n`;
  for (const header of request.headers) {
    output += `${formatHeaderKey(header.key, request.httpVersion)}: ${header.value}\n`;
  }
  if (request.body !== null && request.body !== '') {
    const body = request.body.trim();
    const formatted = formatBody ? await formatRequestBody(body, request.headers, parser) : body;
    output += `\n${formatted}\n`;
  }
  return output;
}

async function buildBlock(block: Block, formatBody: boolean): Promise<string> {
  const separator = block.requestSeparator.text;
  const requestSeparatorText = separator !== null && separator !== '' ? ` ${separator}` : '';
  let output = `\n###${requestSeparatorText}\n\n`;

  for (const comment of block.comments) {
    output += replaceCommentPrefix(comment);
  }
  for (const script of block.preRequestScripts) {
    output += `< ${script.script}\n`;
  }
  for (const metadata of block.metadata) {
    output += `# @${metadata.key} ${metadata.value}\n`;
  }
  if (block.request !== null) {
    output += await buildRequest(block.request, formatBody);
  }
  for (const script of block.postRequestScripts) {
    output += `\n> ${script.script}\n`;
  }
  const redirect = block.responseRedirect;
  if (redirect !== null && redirect !== '') {
    output += `\n${redirect.trim()}\n`;
  }
  return output;
}

// The blocks are formatted one after another, so the first body that fails is the one reported.
async function buildBlocksFrom(blocks: readonly Block[], index: number, formatBody: boolean): Promise<string> {
  const block = blocks.at(index);
  if (block === undefined) {
    return '';
  }
  const current = await buildBlock(block, formatBody);
  return `${current}${await buildBlocksFrom(blocks, index + 1, formatBody)}`;
}

const build = async (document: Document, formatBody = true): Promise<string> => {
  let output = '';

  for (const variable of document.variables) {
    output += `@${variable.key} = ${variable.value}\n`;
  }
  output += '\n';

  output += await buildBlocksFrom(document.blocks, 0, formatBody);

  return `${output.trim()}\n`;
};

export const DocumentBuilder = {
  build,
};
