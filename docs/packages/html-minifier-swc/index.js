// Every html-minifier-terser release has open advisories that no release fixes. Docusaurus and html-webpack-plugin only
// call its minify(), so this module offers that one function over @swc/html. pnpm-workspace.yaml removes their copy,
// and docs/package.json links this folder under the html-minifier-terser name, so their require() finds it.
import { minify as minifySwc } from '@swc/html';

// The options Docusaurus and html-webpack-plugin pass. Any other one is refused, so that an upgrade which asks for more
// fails the build instead of being ignored. Two are accepted and change nothing here: a slash on a void element means
// nothing in HTML (keepClosingSlash), and the pages minified here already use the short doctype (useShortDoctype).
const KNOWN_OPTIONS = new Set([
  'collapseWhitespace',
  'keepClosingSlash',
  'minifyJS',
  'removeComments',
  'removeEmptyAttributes',
  'removeRedundantAttributes',
  'removeScriptTypeAttributes',
  'removeStyleLinkTypeAttributes',
  'sortAttributes',
  'sortClassName',
  'useShortDoctype',
]);

/** @param {Readonly<Record<string, unknown>>} options */
const assertSupported = (options) => {
  for (const [name, value] of Object.entries(options)) {
    if (!KNOWN_OPTIONS.has(name) || typeof value !== 'boolean') {
      throw new TypeError(`html-minifier-swc: unsupported option ${name}: ${JSON.stringify(value)}`);
    }
  }
};

/**
 * "smart" drops the default type of scripts, styles and stylesheet links. "all" also drops every other default value.
 *
 * @param {Readonly<Record<string, unknown>>} options
 * @returns {'all' | 'smart' | 'none'} The matching @swc/html setting.
 */
const redundantAttributes = (options) => {
  if (options.removeRedundantAttributes === true) {
    return 'all';
  }

  return options.removeScriptTypeAttributes === true || options.removeStyleLinkTypeAttributes === true
    ? 'smart'
    : 'none';
};

/**
 * @param {string} html
 * @param {Readonly<Record<string, unknown>>} [options]
 * @returns {Promise<string>}
 */
export const minify = async (html, options = {}) => {
  assertSupported(options);

  // @swc/html minifies much more by default. Every setting here keeps what html-minifier-terser keeps unless asked.
  const { code, errors = [] } = await minifySwc(html, {
    collapseBooleanAttributes: false,
    collapseWhitespaces: options.collapseWhitespace === true ? 'conservative' : 'none',
    minifyConditionalComments: false,
    minifyCss: false,
    minifyJs: options.minifyJS === true,
    minifyJson: false,
    normalizeAttributes: false,
    quotes: true,
    removeComments: options.removeComments === true,
    removeEmptyAttributes: options.removeEmptyAttributes === true,
    removeEmptyMetadataElements: false,
    removeRedundantAttributes: redundantAttributes(options),
    sortAttributes: options.sortAttributes === true,
    sortSpaceSeparatedAttributeValues: options.sortClassName === true,
    tagOmission: false,
  });

  if (errors.length > 0) {
    throw new Error(`Parse Error: ${errors.map(({ message }) => message).join('; ')}`);
  }

  return code;
};
