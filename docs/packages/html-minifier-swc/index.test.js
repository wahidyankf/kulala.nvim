// Run by scripts/build-docs.sh. It loads what Docusaurus and html-webpack-plugin load: the "html-minifier-terser" name
// in docs/package.json. It exits non-zero on the first difference.
import { minify } from 'html-minifier-terser';

// The options @docusaurus/bundler passes, in lib/minifyHtml.js.
const docusaurusOptions = {
  minifyJS: true,
  removeComments: false,
  removeEmptyAttributes: false,
  removeRedundantAttributes: false,
  removeScriptTypeAttributes: true,
  removeStyleLinkTypeAttributes: true,
  sortAttributes: false,
  sortClassName: false,
  useShortDoctype: true,
};

// The options html-webpack-plugin passes to a production build, in index.js.
const htmlWebpackPluginOptions = {
  collapseWhitespace: true,
  keepClosingSlash: true,
  removeComments: true,
  removeRedundantAttributes: true,
  removeScriptTypeAttributes: true,
  removeStyleLinkTypeAttributes: true,
  useShortDoctype: true,
};

/**
 * @param {string} body
 * @returns {string} A whole document around the body.
 */
const page = (body) => `<!doctype html><html><head><title>t</title></head><body>${body}</body></html>`;

/**
 * @param {string} html
 * @param {Readonly<Record<string, unknown>>} options
 * @returns {Promise<string>} The minified document, or the error that refused it.
 */
const outcome = async (html, options) => {
  try {
    return await minify(html, options);
  } catch (error) {
    return String(error);
  }
};

const hydrated = '<ul><li class="b a" title="">x <!-- -->y</li></ul>  <a target="_self" href="/x">z</a>';

const cases = [
  {
    expected: page(hydrated),
    input: page(hydrated),
    name: 'keeps what React hydration reads',
    options: docusaurusOptions,
  },
  {
    expected: page('<script>var one=3</script>'),
    input: page('<script type="text/javascript">var one = 1 + 2;</script>'),
    name: 'minifies inline scripts and drops their default type',
    options: docusaurusOptions,
  },
  {
    expected: page('<p>a b</p><input>'),
    input: page('<!-- gone --><p>a    b</p><input type="text">'),
    name: 'removes comments, extra whitespace, and default attributes for html-webpack-plugin',
    options: htmlWebpackPluginOptions,
  },
  {
    expected: /^Error: Parse Error: /u,
    input: page('<p <<a=></div>'),
    name: 'rejects markup that does not parse',
    options: docusaurusOptions,
  },
  {
    expected: /^TypeError: .*removeOptionalTags/u,
    input: page(''),
    name: 'rejects an option it cannot honour',
    options: { removeOptionalTags: true },
  },
  {
    expected: /^TypeError: .*minifyJS/u,
    input: page(''),
    name: 'rejects an option value that is not a boolean',
    options: { minifyJS: {} },
  },
];

const failures = await Promise.all(
  cases.map(async ({ expected, input, name, options }) => {
    const actual = await outcome(input, options);
    const passed = typeof expected === 'string' ? actual === expected : expected.test(actual);

    return passed ? '' : `\n${name}: got ${actual}`;
  }),
);

if (failures.join('') !== '') {
  throw new Error(`html-minifier-swc:${failures.join('')}`);
}
