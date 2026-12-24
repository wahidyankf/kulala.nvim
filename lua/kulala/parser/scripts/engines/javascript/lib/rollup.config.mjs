import { nodeResolve } from '@rollup/plugin-node-resolve';
import terser from '@rollup/plugin-terser';

// Each entry is a module compiled into .build, bundled into one script that the user script is appended to.
// The reserved names are the bindings a user script reads, so terser must keep them.
/**
 * @param {string} input
 * @param {string} output
 * @param {string[]} reserved
 * @returns {object}
 */
const bundle = (input, output, reserved) => ({
  /**
   * @param {string} id
   * @returns {boolean}
   */
  external: (id) => id.startsWith('node:'),
  input,
  output: { file: output, format: 'cjs' },
  plugins: [nodeResolve(), terser({ mangle: { reserved } })],
});

const config = [
  bundle('.build/pre-request.js', 'dist/pre_request.js', ['client', 'request']),
  bundle('.build/post-request.js', 'dist/post_request.js', ['client', 'response', 'request', 'assert']),
];

export default config;
