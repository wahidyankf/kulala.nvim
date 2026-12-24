/**
 * A TLS terminator for the HTTP end-to-end specs. It takes HTTPS from curl on 127.0.0.1 with the certificate it is given
 * and copies the decrypted bytes to the plain HTTP server on the port it is given, so that server records every request.
 * Arguments: certFile keyFile backendPort [clientCaFile|-] [h2]. With a client CA file the proxy asks each client for a
 * certificate; it does not check it, so a test sees what curl presented. The first stdout line is the port; each later
 * line is "conn <server name the client asked for> <common name of the client certificate, or ->".
 * With h2 the terminator offers ALPN h2 and http/1.1 and answers each request itself: it sends the request on to the
 * plain HTTP server as HTTP/1.1 and copies the reply back. Each request it gets also writes a line "http <version>",
 * the HTTP version the client used, so a test can see that the request really arrived over HTTP/2.
 */
import { readFile } from 'node:fs/promises';
import { request } from 'node:http';
import { createSecureServer } from 'node:http2';
import { connect } from 'node:net';
import { createServer } from 'node:tls';

const ANY_PORT = 0;
const ARG_OFFSET = 2;
const BAD_GATEWAY = 502;
const LOOPBACK = '127.0.0.1';
const [certFile = '', keyFile = '', backendPort = '', clientCaFile = '', mode = ''] = process.argv.slice(ARG_OFFSET);

// The headers that belong to one connection, which a proxy does not pass on.
const HOP_BY_HOP = new Set([
  'connection',
  'keep-alive',
  'proxy-connection',
  'te',
  'trailer',
  'transfer-encoding',
  'upgrade',
  'http2-settings',
]);

/**
 * @param {Readonly<Record<string, string | string[] | undefined>>} headers - the headers of one message
 * @returns {Record<string, string | string[] | undefined>} the headers a proxy forwards
 */
const passOnHeaders = (headers) => {
  /** @type {Record<string, string | string[] | undefined>} */
  const passed = {};
  for (const [name, value] of Object.entries(headers)) {
    if (!name.startsWith(':') && !HOP_BY_HOP.has(name)) {
      passed[name] = value;
    }
  }
  return passed;
};

/**
 * @param {{ subject?: { CN?: string | string[] } } | undefined} peer - the certificate the client presented, empty when it sent none
 * @returns {string} the common name, or "-" when there is none
 */
const commonName = (peer) => {
  if (peer?.subject?.CN) {
    return String(peer.subject.CN);
  }
  return '-';
};

/**
 * @param {import('node:http2').Http2ServerRequest} req - the request the client sent over HTTP/2 or HTTP/1.1
 * @param {import('node:http2').Http2ServerResponse} res - the response this proxy writes
 */
const forward = (req, res) => {
  process.stdout.write(`http ${req.httpVersion}\n`);
  const headers = passOnHeaders(req.headers);
  const { host } = headers;
  if (host === undefined || host === '') {
    headers.host = req.authority;
  }
  const upstream = request(
    { headers, host: LOOPBACK, method: req.method, path: req.url, port: Number(backendPort) },
    (reply) => {
      res.writeHead(reply.statusCode ?? BAD_GATEWAY, passOnHeaders(reply.headers));
      reply.pipe(res);
    },
  );
  upstream.on('error', () => {
    if (!res.headersSent) {
      res.writeHead(BAD_GATEWAY);
    }
    res.end();
  });
  req.pipe(upstream);
};

/**
 * @param {import('node:tls').TLSSocket} client - a TLS connection from curl
 */
const proxyTcp = (client) => {
  const peer = client.getPeerCertificate();
  const serverName = typeof client.servername === 'string' && client.servername !== '' ? client.servername : '-';
  process.stdout.write(`conn ${serverName} ${commonName(peer)}\n`);
  const upstream = connect(Number(backendPort), LOOPBACK);
  client.on('error', () => {
    upstream.destroy();
  });
  upstream.on('error', () => {
    client.destroy();
  });
  client.pipe(upstream);
  upstream.pipe(client);
};

/**
 * @param {import('node:tls').TlsOptions} options - the certificate and key, and the client certificate request
 * @returns {import('node:tls').Server} the server that listens for the mode the arguments name
 */
const makeServer = (options) => {
  if (mode === 'h2') {
    const secure = createSecureServer({ ALPNProtocols: ['h2', 'http/1.1'], allowHTTP1: true, ...options }, forward);
    secure.on('sessionError', () => {
      // A failed HTTP/2 session is closed by the library; the proxy keeps serving other sessions.
    });
    secure.on('tlsClientError', () => {
      // A client that fails the handshake is refused by TLS itself.
    });
    return secure;
  }
  return createServer(options, proxyTcp);
};

/** @type {import('node:tls').TlsOptions} */
const options = { cert: await readFile(certFile), key: await readFile(keyFile) };
if (clientCaFile && clientCaFile !== '-') {
  options.requestCert = true;
  options.rejectUnauthorized = false;
}
const server = makeServer(options);
server.listen(ANY_PORT, LOOPBACK, () => {
  const address = server.address();
  if (address === null || typeof address === 'string') {
    throw new TypeError('the proxy is not listening on a TCP port');
  }
  process.stdout.write(`${address.port}\n`);
});
