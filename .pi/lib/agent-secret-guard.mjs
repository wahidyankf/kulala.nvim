// The classification of protected paths that the Pi extension beside this folder applies. It lives outside
// .pi/extensions/, so Pi does not load it as an extension of its own.
import { existsSync, realpathSync } from 'node:fs';
import nodePath from 'node:path';

const SUBTREE_SUFFIX = '/**';
const RECURSIVE_DIRECTORY = '**/';
const DOUBLE_STAR = '**';
// A git status, ls-files, or check-ignore call with no chaining, redirection, or substitution reveals filenames only.
const GIT_CARVE_OUT = /^\s*(?:rtk\s+)?(?:\/[-\w/.]+\/)?git\s+(?:check-ignore|ls-files|status)\b[^\n;&|<>`$()]*$/u;
const TOKEN_SEPARATORS = /[\s;|&()=<>`,]+/u;

/**
 * @typedef {object} Denial
 * @property {{ hookEventName: string, permissionDecision: string, permissionDecisionReason: string }} hookSpecificOutput
 */

/**
 * @typedef {object} ToolInput
 * @property {string} [workdir]
 * @property {string} [command]
 * @property {boolean} [include_ignored_files]
 * @property {string} [file_path]
 * @property {string} [path]
 * @property {string} [relative_path]
 */

/**
 * @typedef {object} Payload the hook payload the agent host sends for one model tool call
 * @property {string} tool_name
 * @property {ToolInput} tool_input
 * @property {string} [requested_path]
 * @property {string} [target_path]
 */

/**
 * @typedef {object} Policy the repository secret policy, from .agents/agent-policy.json
 * @property {string[]} protected_paths
 * @property {string[]} allowed_paths
 */

/**
 * @param {string} reason - why the call is refused
 * @returns {Denial} the decision the host reads
 */
function deny(reason) {
  return {
    hookSpecificOutput: {
      hookEventName: 'PreToolUse',
      permissionDecision: 'deny',
      permissionDecisionReason: reason,
    },
  };
}

/**
 * @param {unknown} value - any value the host sent
 * @returns {boolean} whether the value is a non-null, non-array object
 */
/**
 * @param {unknown} value - any value
 * @returns {value is Record<string, unknown>} whether it is a non-null object that is not an array
 */
const isPlainObject = (value) => typeof value === 'object' && value !== null && !Array.isArray(value);

/**
 * @param {unknown} value - the payload the host sent
 * @returns {value is Payload} whether it has the shape the policy reads
 */
const isPayload = (value) =>
  isPlainObject(value) &&
  'tool_name' in value &&
  typeof value.tool_name === 'string' &&
  'tool_input' in value &&
  isPlainObject(value.tool_input);

/**
 * @param {unknown} value - the policy the repository provided
 * @returns {value is Policy} whether both path lists are arrays of strings
 */
const isPolicy = (value) =>
  isPlainObject(value) &&
  'protected_paths' in value &&
  'allowed_paths' in value &&
  [value.protected_paths, value.allowed_paths].every(
    (list) => Array.isArray(list) && list.every((item) => typeof item === 'string'),
  );

/**
 * @param {string} glob - one protected or allowed path pattern
 * @returns {RegExp} the case-insensitive expression that matches it
 */
function pattern(glob) {
  const directory = glob.endsWith(SUBTREE_SUFFIX);
  const body = directory ? glob.slice(0, -SUBTREE_SUFFIX.length) : glob;
  let result = '^';
  for (let i = 0; i < body.length; i++) {
    if (body.slice(i, i + RECURSIVE_DIRECTORY.length) === RECURSIVE_DIRECTORY) {
      result += '(?:.*/)?';
      i += RECURSIVE_DIRECTORY.length - 1;
    } else if (body.slice(i, i + DOUBLE_STAR.length) === DOUBLE_STAR) {
      result += '.*';
      i++;
    } else if (body.charAt(i) === '*') {
      result += '[^/]*';
    } else if (body.charAt(i) === '?') {
      result += '[^/]';
    } else {
      result += body.charAt(i).replaceAll(/[.*+?^${}()|[\]\\]/gu, String.raw`\$&`);
    }
  }
  return new RegExp(`${result}${directory ? '(?:/.*)?' : ''}$`, 'iu');
}

/**
 * @param {string} path - a path that may not exist yet
 * @returns {string} the path with every existing ancestor resolved through symbolic links
 */
function physical(path) {
  let parent = path;
  while (!existsSync(parent)) {
    const next = nodePath.dirname(parent);
    if (next === parent) {
      return path;
    }
    parent = next;
  }
  return nodePath.resolve(realpathSync(parent), nodePath.relative(parent, path));
}

/**
 * @param {ToolInput} input - the tool input of a Bash call
 * @param {(path: string) => boolean} blocked - the path classification from judge
 * @returns {Denial | null} the refusal, or null when the command may proceed
 */
const shell = (input, blocked) => {
  if (typeof input.command !== 'string') {
    return deny('Invalid shell invocation; tool refused.');
  }
  if (GIT_CARVE_OUT.test(input.command)) {
    return null;
  }
  // Bounded literal reference guard, including quoted snippets and assignments. It is not a shell AST.
  const text = input.command.replaceAll(/["']/gu, '');
  const tokens = text.split(TOKEN_SEPARATORS).filter(Boolean);
  if (tokens.some((token) => blocked(token))) {
    return deny('Repository secret policy refuses shell references to protected paths.');
  }
  return null;
};

/**
 * @param {Payload} payload - the validated hook payload
 * @param {Policy} policy - the validated repository secret policy
 * @param {string} root - the repository root
 * @param {'namespace' | 'dereference'} effectKind - how the endpoint resolves a path
 * @returns {Denial | null} the refusal, or null when the call may proceed
 */
const judge = (payload, policy, root, effectKind) => {
  const protectedPatterns = policy.protected_paths.map((glob) => pattern(glob));
  const subtreePatterns = policy.protected_paths
    .filter((glob) => glob.endsWith(SUBTREE_SUFFIX))
    .map((glob) => pattern(glob));
  const filePatterns = policy.protected_paths
    .filter((glob) => !glob.endsWith(SUBTREE_SUFFIX))
    .map((glob) => pattern(glob));
  const allowedPatterns = policy.allowed_paths.map((glob) => pattern(glob));
  const input = payload.tool_input;
  /**
   * @param {string} path - a path from the call, relative or absolute
   * @returns {boolean} whether the path names protected content
   */
  const blocked = (path) => {
    const absolute = nodePath.resolve(input.workdir ?? root, path);
    // Only the endpoint may supply validated internal namespace effects. Raw native/CLI calls dereference.
    const effect =
      effectKind === 'namespace'
        ? nodePath.resolve(physical(nodePath.dirname(absolute)), nodePath.basename(absolute))
        : physical(absolute);
    const candidates = [path, nodePath.relative(root, absolute), nodePath.relative(root, effect)];
    return candidates.some(
      (candidate) =>
        subtreePatterns.some((glob) => glob.test(candidate)) ||
        (filePatterns.some((glob) => glob.test(candidate)) && !allowedPatterns.some((glob) => glob.test(candidate))),
    );
  };
  if (input.include_ignored_files === true && protectedPatterns.length > 0) {
    return deny('Repository secret policy refuses searches that include ignored files.');
  }
  for (const path of [payload.requested_path, payload.target_path, input.file_path, input.path, input.relative_path]) {
    if (typeof path === 'string' && blocked(path)) {
      return deny('Repository secret policy refuses this protected path.');
    }
  }
  if (payload.tool_name === 'Bash') {
    return shell(input, blocked);
  }
  return null;
};

/**
 * @param {unknown} payload - the hook payload the agent host sends for one model tool call
 * @param {unknown} policy - the repository secret policy
 * @param {string} root - the repository root
 * @param {'namespace' | 'dereference'} [effectKind] - how the endpoint resolves a path
 * @returns {Denial | null} the refusal, or null when the call may proceed
 */
export function decide(payload, policy, root, effectKind = 'dereference') {
  if (!['namespace', 'dereference'].includes(effectKind)) {
    return deny('Invalid repository effect kind; tool refused.');
  }
  if (!isPayload(payload)) {
    return deny('Invalid repository policy invocation; tool refused.');
  }
  if (!isPolicy(policy)) {
    return deny('Repository secret policy is invalid; tool refused.');
  }
  return judge(payload, policy, root, effectKind);
}
