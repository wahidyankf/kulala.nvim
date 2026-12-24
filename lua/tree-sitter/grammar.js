/**
 * @file Kulala HTTP Parser
 * @author Yaro Apletov <yaro@dream-it.es>
 * @license MIT
 */

/// <reference types="./node_modules/tree-sitter-cli/dsl.d.ts" />
// @ts-check

const PREC = {
  BODY_PREFIX: 2,
  BOUNDARY_VALUE: 10,
  COMMENT_PREFIX: 1,
  GRAPHQL_JSON_PREFIX: 4,
  METADATA: 3,
  METADATA_EQUALS: 2,
  METADATA_VALUE: 3,
  MULTIPART_BOUNDARY: 100,
  MULTIPART_ITEM: 3,
  MULTIPART_LINE: 2,
  RAW_BODY: 3,
  REQ_SEPARATOR: 9,
  VALUE_SPACES: 2,
  VAR_COMMENT_PREFIX: 2,
};

const WORD_CHAR = /[\p{L}\p{N}]/u;
const PUNCTUATION = /[^\n\r\p{Z}\p{L}\p{N}]/u;
const WS = /\p{Zs}+/u;
const NL = token(choice('\n', '\r', '\r\n', '\0'));
const LINE_TAIL = token(seq(/.*/, NL));
const ESCAPED = token(/\\[^\n\r]/);
const COMMENT_PREFIX = token(prec(PREC.COMMENT_PREFIX, choice(/#\s*/, /\/\/\s*/)));

const OPTIONAL_WS = optional(WS);
const OPTIONAL_TOKEN_WS = optional(token(prec(1, WS)));

const SPACES_TABS = /[ \t]+/;
const PARAM_VALUE_CHARS = /[^\n\r&#\s]+/;
const FORM_PARAM_NAME_CHARS = /[a-zA-Z0-9_@.\[\]]/;
const FORM_PARAM_EXCLUSIONS = /[^\s\n\r=&#<{\[\]\}\-:,]+/;

module.exports = grammar({
  conflicts: ($) => [[$.target_url], [$._section_content], [$.value]],

  extras: () => [],

  inline: ($) => [$._target_url_line, $.__body],

  name: 'kulala_http',

  rules: {
    document: ($) => repeat($.section),

    comment: () => seq(COMMENT_PREFIX, LINE_TAIL),

    metadata: ($) =>
      prec(
        PREC.METADATA,
        seq(
          COMMENT_PREFIX,
          token(prec(PREC.VAR_COMMENT_PREFIX, '@')),
          field('name', $.identifier),
          optional(
            choice(
              prec.left(PREC.METADATA_VALUE, seq('=', OPTIONAL_WS, field('value', $.value))),
              prec.left(PREC.METADATA_EQUALS, seq(WS, '=', OPTIONAL_WS, field('value', $.value))),
              prec.left(1, seq(WS, field('value', $.value))),
              prec.right(WS),
            ),
          ),
          NL,
        ),
      ),

    request_separator: ($) =>
      seq(
        token(prec(PREC.REQ_SEPARATOR, /###+\p{Zs}*/u)),
        optional(token(prec(1, WS))),
        optional(field('value', $.value)),
        NL,
      ),

    section: ($) => prec.right(choice(seq($.request_separator, optional($._section_content)), $._section_content)),

    _section_content: ($) =>
      choice(
        seq($._blank_line, optional($._section_content)),
        seq($.comment, optional($._section_content)),
        seq($.metadata, optional($._section_content)),
        seq($.variable_declaration, optional($._section_content)),
        seq($.command, optional($._section_content)),
        seq($.pre_request_script, optional($._section_content)),
        field('request', $.request),
        field('response', $.response),
      ),

    method: () => /(OPTIONS|GET|HEAD|POST|PUT|DELETE|TRACE|CONNECT|PATCH|LIST|GRAPHQL|GRPC|WEBSOCKET|WS|WSS)/,

    http_version: () => prec.dynamic(1, token(prec(0, /HTTP\/[\d\.]+/))),

    _target_url_line: ($) =>
      repeat1(choice($.query_string, $.query_param_continuation, $.fragment, $.variable, WORD_CHAR, PUNCTUATION, WS)),
    target_url: ($) => seq($._target_url_line, repeat(seq(NL, WS, $._target_url_line))),

    query_string: ($) => seq(alias('?', sym('operator')), field('params', $.query_param)),

    query_param_continuation: ($) => seq(alias('&', sym('operator')), field('params', $.query_param)),

    query_param: ($) =>
      prec.right(
        seq(
          field('name', $.query_param_name),
          optional(seq(alias('=', sym('operator')), optional(field('value', $.query_param_value)))),
        ),
      ),

    query_param_name: ($) =>
      prec.right(
        choice(
          $.variable,
          seq(
            token(/[^\s\n\r=&#]+/),
            repeat(
              choice(
                $.variable,
                token(/[^\s\n\r=&#]+/),
                token(prec(1, seq(/\s+/, /[^\s\n\r=&#H]/))),
                token(prec(1, seq(/\s+/, /H[^T]/))),
                token(prec(1, seq(/\s+/, /HT[^T]/))),
                token(prec(1, seq(/\s+/, /HTT[^P]/))),
                token(prec(1, seq(/\s+/, /HTTP[^\/]/))),
              ),
            ),
          ),
        ),
      ),

    query_param_value: ($) =>
      prec.right(
        choice(
          $.variable,
          seq(
            token.immediate(/[^\n\r&#\s]+/),
            repeat(
              choice(
                $.variable,
                token(/[^\n\r&#\s]+/),
                token(prec(PREC.VALUE_SPACES, seq(SPACES_TABS, /[^\n\r&#\sH]/))),
                token(prec(PREC.VALUE_SPACES, seq(SPACES_TABS, /H[^T]/))),
                token(prec(PREC.VALUE_SPACES, seq(SPACES_TABS, /HT[^T]/))),
                token(prec(PREC.VALUE_SPACES, seq(SPACES_TABS, /HTT[^P]/))),
                token(prec(PREC.VALUE_SPACES, seq(SPACES_TABS, /HTTP[^\/]/))),
              ),
            ),
          ),
        ),
      ),

    fragment: () => seq(alias('#', sym('operator')), optional(token(prec(1, /[^\s\n\r]+/)))),

    status_code: () => /[1-5]\d{2}/,
    status_text: () =>
      /(Continue|Switching Protocols|Processing|OK|Created|Accepted|Non-Authoritative Information|No Content|Reset Content|Partial Content|Multi-Status|Already Reported|IM Used|Multiple Choices|Moved Permanently|Found|See Other|Not Modified|Use Proxy|Switch Proxy|Temporary Redirect|Permanent Redirect|Bad Request|Unauthorized|Payment Required|Forbidden|Not Found|Method Not Allowed|Not Acceptable|Proxy Authentication Required|Request Timeout|Conflict|Gone|Length Required|Precondition Failed|Payload Too Large|URI Too Long|Unsupported Media Type|Range Not Satisfiable|Expectation Failed|I'm a teapot|Misdirected Request|Unprocessable Entity|Locked|Failed Dependency|Too Early|Upgrade Required|Precondition Required|Too Many Requests|Request Header Fields Too Large|Unavailable For Legal Reasons|Internal Server Error|Not Implemented|Bad Gateway|Service Unavailable|Gateway Timeout|HTTP Version Not Supported|Variant Also Negotiates|Insufficient Storage|Loop Detected|Not Extended|Network Authentication Required)/,

    __body: ($) =>
      seq(
        repeat1($._blank_line),
        prec.right(
          repeat(
            choice(
              alias($.metadata, sym('comment')),
              field(
                'body',
                choice(
                  $.multipart_form_data,
                  $.xml_body,
                  $.json_body,
                  $.graphql_body,
                  $.form_urlencoded_body,
                  $._external_body,
                  $.raw_body,
                ),
              ),
              NL,
              $.res_handler_script,
              $.res_redirect,
            ),
          ),
        ),
      ),

    response: ($) =>
      prec.right(
        seq(
          $.http_version,
          WS,
          $.status_code,
          WS,
          optional($.status_text),
          NL,
          repeat(field('header', $.header)),
          optional($.__body),
        ),
      ),

    request: ($) =>
      prec.right(
        seq(
          optional(seq(field('method', $.method), WS)),
          field('url', $.target_url),
          optional(seq(WS, field('version', $.http_version))),
          NL,
          repeat(choice($.comment, field('header', $.header))),
          optional($.__body),
        ),
      ),

    header: ($) =>
      seq(field('name', $.header_entity), OPTIONAL_WS, ':', OPTIONAL_TOKEN_WS, optional(field('value', $.value)), NL),

    // {{foo}} {{$bar}} {{ fizzbuzz }}
    variable: ($) =>
      seq(token(prec(1, '{{')), OPTIONAL_WS, field('name', $.identifier), OPTIONAL_WS, token(prec(1, '}}'))),

    pre_request_script: ($) => seq('<', WS, choice($.script, $.path), token(repeat1(NL))),
    res_handler_script: ($) =>
      seq(token(prec(PREC.REQ_SEPARATOR, '>')), WS, choice($.script, $.path), token(repeat1(NL))),
    script: () => seq(token(prec(1, '{%')), NL, repeat(LINE_TAIL), token(prec(1, '%}'))),

    res_redirect: ($) => seq(token(prec(PREC.REQ_SEPARATOR, />>!?/)), WS, field('path', $.path), token(repeat1(NL))),

    variable_declaration: ($) =>
      seq('@', field('name', $.identifier), OPTIONAL_WS, '=', OPTIONAL_TOKEN_WS, field('value', $.value), NL),

    variable_declaration_inline: ($) =>
      seq('@', field('name', $.identifier), OPTIONAL_WS, '=', OPTIONAL_TOKEN_WS, field('value', $.value)),

    command: ($) =>
      seq(
        field('name', alias(choice('run', 'import'), sym('command_name'))),
        WS,
        field('value', prec.left($.value)),
        optional(
          seq(
            OPTIONAL_WS,
            '(',
            OPTIONAL_WS,
            optional(
              seq(
                field('variable', $.variable_declaration_inline),
                repeat(seq(OPTIONAL_WS, ',', OPTIONAL_WS, field('variable', $.variable_declaration_inline))),
              ),
            ),
            OPTIONAL_WS,
            ')',
          ),
        ),
        NL,
      ),

    xml_body: ($) => seq(token(prec(PREC.BODY_PREFIX, /<[^\s@]/)), $._raw_body),

    json_body: ($) => seq(token(prec(PREC.BODY_PREFIX, /[{\[]\s*/)), $._raw_body),

    graphql_body: ($) =>
      prec.right(
        seq(
          $.graphql_data,
          optional(alias($.graphql_json_body, sym('json_body'))),
          optional(alias($.graphql_external_body, sym('external_body'))),
        ),
      ),
    graphql_data: ($) =>
      seq(
        token(prec(PREC.BODY_PREFIX, seq(choice('query', 'mutation'), WS, /[^\n]*(\n[^\n{(]*)*[\{\(]\s*/, NL))),
        $._raw_body,
      ),
    graphql_json_body: ($) => seq(token(prec(PREC.GRAPHQL_JSON_PREFIX, /[{\[]\s*/)), $._raw_body),

    graphql_external_body: ($) => seq(token(prec(PREC.GRAPHQL_JSON_PREFIX, '<')), WS, field('path', $.path), NL),

    _external_body: ($) => seq($.external_body, NL),
    external_body: ($) => seq(token(prec(PREC.BODY_PREFIX, '<')), WS, field('path', $.path)),

    multipart_form_data: ($) =>
      prec.right(
        seq(
          $.multipart_boundary_first,
          repeat(choice($.multipart_boundary, $.multipart_external_body, $.header, $.multipart_content_line, NL)),
          $.multipart_boundary_last,
        ),
      ),

    multipart_content_line: () => seq(/[^\n\r-]+/, NL),

    multipart_external_body: ($) => seq(token(prec(PREC.BODY_PREFIX + 1, '<')), WS, field('path', $.path), NL),

    multipart_boundary_first: ($) =>
      seq(token(prec(PREC.BODY_PREFIX, /--/)), alias($._boundary_value, sym('boundary_value')), NL),

    multipart_boundary: ($) =>
      seq(token(prec(PREC.BODY_PREFIX, /--/)), alias($._boundary_value, sym('boundary_value')), NL),

    multipart_boundary_last: ($) =>
      prec.dynamic(
        PREC.MULTIPART_ITEM,
        seq(
          token(prec(PREC.BODY_PREFIX, /--/)),
          alias($._boundary_value, sym('boundary_value')),
          token(prec(PREC.MULTIPART_BOUNDARY, /--[\t \n\r]/)),
        ),
      ),

    _boundary_value: ($) => prec.right(PREC.BOUNDARY_VALUE, repeat1(choice($.variable, token(prec(1, /[^\s\n\r{]/))))),

    form_urlencoded_body: ($) =>
      prec.right(
        seq(
          field('params', alias($._form_param_first, sym('form_param'))),
          repeat(seq(alias('&', sym('operator')), optional(NL), field('params', $.form_param))),
          NL,
        ),
      ),

    _form_param_first: ($) =>
      seq(
        field(
          'name',
          alias(
            token(prec(1, seq(FORM_PARAM_EXCLUSIONS, repeat(seq(/\s+/, FORM_PARAM_EXCLUSIONS))))),
            $.form_param_name,
          ),
        ),
        alias('=', sym('operator')),
        optional(field('value', $.form_param_value)),
      ),

    form_param: ($) =>
      prec.right(
        seq(
          field('name', $.form_param_name),
          optional(seq(alias('=', sym('operator')), optional(field('value', $.form_param_value)))),
        ),
      ),

    form_param_name: ($) =>
      prec.right(
        seq(
          choice($.variable, token(FORM_PARAM_NAME_CHARS)),
          repeat(choice($.variable, token(FORM_PARAM_NAME_CHARS), token(prec(1, seq(/\s+/, FORM_PARAM_NAME_CHARS))))),
        ),
      ),

    form_param_value: ($) =>
      prec.right(
        choice(
          $.variable,
          seq(
            token(PARAM_VALUE_CHARS),
            repeat(
              choice(
                $.variable,
                token(PARAM_VALUE_CHARS),
                token(prec(PREC.VALUE_SPACES, seq(SPACES_TABS, /[^\n\r&#]/))),
              ),
            ),
          ),
        ),
      ),

    raw_body: ($) =>
      prec(
        PREC.MULTIPART_LINE,
        seq(
          choice(
            token(prec(PREC.MULTIPART_LINE, seq(/[^=\n\r\-<{\[]+/, NL))),
            token(prec(PREC.MULTIPART_LINE, seq(/-[^-=\n\r]+/, NL))),
          ),
          optional($._raw_body),
        ),
      ),
    _raw_body: ($) => seq(token(prec(PREC.RAW_BODY, LINE_TAIL)), optional($._raw_body)),

    header_entity: () => /[\w\-]+/,
    identifier: () => /[A-Za-z_.$\d\u00A1-\uFFFF-]+(\[[^\]]+\]|\.[A-Za-z_.$\d\u00A1-\uFFFF-]+|\([^)]*\))*/,
    path: ($) => prec.right(repeat1(choice(WORD_CHAR, PUNCTUATION, $.variable, ESCAPED))),
    value: ($) => repeat1(choice(WORD_CHAR, PUNCTUATION, $.variable, WS)),
    _blank_line: () => seq(OPTIONAL_WS, token(prec(-1, NL))),
  },
});
