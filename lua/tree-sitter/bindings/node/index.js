/**
 * The Node binding for the kulala_http grammar. It is CommonJS on purpose: the package's main entry is read with require().
 */
const path = require('node:path');

const root = path.join(__dirname, '..', '..');
const isBun = 'bun' in process.versions && typeof process.versions.bun === 'string';

// Support `bun build --compile` by being statically analyzable enough to find the .node file at build-time.
/** @type {unknown} */
const binding = isBun
  ? require(`../../prebuilds/${process.platform}-${process.arch}/tree-sitter-kulala-http.node`)
  : require('node-gyp-build')(root);

/** @type {unknown} */
let nodeTypeInfo;
try {
  nodeTypeInfo = require('../../src/node-types.json');
} catch {
  // The node-types file is optional: without it the binding loads, and it reports no node type information.
}

if (typeof binding === 'object' && binding !== null && nodeTypeInfo !== undefined) {
  Object.defineProperty(binding, 'nodeTypeInfo', {
    configurable: true,
    enumerable: true,
    value: nodeTypeInfo,
    writable: true,
  });
}

module.exports = binding;
