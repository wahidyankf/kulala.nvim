// Declares the one node-gyp-build function that the binding calls, because that package ships no types.
declare module 'node-gyp-build' {
  /**
   * @param directory - the package directory whose build output holds the native binding
   * @returns the loaded native binding
   */
  function nodeGypBuild(directory: string): unknown;
  export = nodeGypBuild;
}
