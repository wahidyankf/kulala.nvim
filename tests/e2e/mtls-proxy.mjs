/**
 * A TLS terminator for the end-to-end level that can ask the client for a certificate. It takes the certificate and key
 * it is given. When a CA file is given (or "-" for none), it asks for a client certificate and checks it against that CA.
 * For each connection it appends one JSON line to the record file, with the subject and SHA-256 fingerprint of the
 * client certificate it received, or null when the client sent none. Then it copies the decrypted bytes to the plain
 * HTTP server on the port it is given, so that server records every request.
 */
import { appendFile, readFile } from 'node:fs/promises';
import { on } from 'node:events';
import { connect } from 'node:net';
import { createServer } from 'node:tls';

const ANY_PORT = 0;
const ARG_OFFSET = 2;
const LOOPBACK = '127.0.0.1';
const NO_CERTIFICATE_LINE = 'null';
const [certFile = '', keyFile = '', caFile = '', backendPort = '', recordFile = ''] = process.argv.slice(ARG_OFFSET);

/**
 * @param {import('node:tls').Server} server - a listening TLS server
 * @returns {number} the TCP port it listens on
 */
const listeningPort = (server) => {
  const address = server.address();
  if (address === null || typeof address === 'string') {
    throw new TypeError('the proxy is not listening on a TCP port');
  }
  return address.port;
};

/**
 * @param {{ fingerprint256?: string, subject?: { CN?: string } } | undefined} peer - the certificate the client presented, empty when it sent none
 * @returns {string} the JSON line for the record file
 */
const recordLine = (peer) => {
  if (!peer?.fingerprint256) {
    return NO_CERTIFICATE_LINE;
  }
  return JSON.stringify({ fingerprint256: peer.fingerprint256, subject: peer.subject.CN });
};

/** @type {import('node:tls').TlsOptions} */
const options = { cert: await readFile(certFile), key: await readFile(keyFile) };
if (caFile !== '-') {
  options.ca = await readFile(caFile);
  options.requestCert = true;
  options.rejectUnauthorized = true;
}

const server = createServer(options);
server.on('tlsClientError', () => {
  // A client that fails the handshake is refused by TLS itself, and the record stays as it is.
});
server.listen(ANY_PORT, LOOPBACK, () => {
  process.stdout.write(`${listeningPort(server)}\n`);
});

// Each secure connection is recorded before its bytes are copied, so a test that reads the record after a request sees it.
/** @type {AsyncIterable<[import('node:tls').TLSSocket]>} */
const connections = on(server, 'secureConnection');
for await (const [client] of connections) {
  await appendFile(recordFile, `${recordLine(client.getPeerCertificate())}\n`);
  const upstream = connect(Number(backendPort), LOOPBACK);
  client.on('error', () => {
    upstream.destroy();
  });
  upstream.on('error', () => {
    client.destroy();
  });
  client.pipe(upstream);
  upstream.pipe(client);
}
