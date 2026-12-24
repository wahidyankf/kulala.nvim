/**
 * A TLS terminator for the end-to-end level. It accepts HTTPS on 127.0.0.1 with the certificate it is given and copies
 * the decrypted bytes to the plain HTTP server on the port it is given, so that server records every request.
 */
import { readFile } from 'node:fs/promises';
import { connect } from 'node:net';
import { createServer } from 'node:tls';

const ANY_PORT = 0;
const ARG_OFFSET = 2;
const LOOPBACK = '127.0.0.1';
const [certFile = '', keyFile = '', backendPort = ''] = process.argv.slice(ARG_OFFSET);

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

const cert = await readFile(certFile);
const key = await readFile(keyFile);
const server = createServer({ cert, key }, (client) => {
  const upstream = connect(Number(backendPort), LOOPBACK);
  client.on('error', () => {
    upstream.destroy();
  });
  upstream.on('error', () => {
    client.destroy();
  });
  client.pipe(upstream);
  upstream.pipe(client);
});

server.listen(ANY_PORT, LOOPBACK, () => {
  process.stdout.write(`${listeningPort(server)}\n`);
});
