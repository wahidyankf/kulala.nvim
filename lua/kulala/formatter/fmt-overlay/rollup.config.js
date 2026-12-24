import commonjs from '@rollup/plugin-commonjs';
import json from '@rollup/plugin-json';
import resolve from '@rollup/plugin-node-resolve';

/** @type {import("rollup").RollupOptions[]} */
const config = [
  {
    external: ['tree-sitter', '@mistweaverco/tree-sitter-kulala', 'oxfmt'],
    input: 'dist/src/index.js',
    output: {
      file: 'dist/cli.cjs',
      format: 'cjs',
      sourcemap: false,
    },
    plugins: [
      json(),
      commonjs(),
      resolve({
        preferBuiltins: true,
      }),
    ],
  },
];

export default config;
