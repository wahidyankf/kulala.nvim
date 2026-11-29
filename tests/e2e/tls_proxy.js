// A TLS terminator for the end-to-end level. It accepts HTTPS on 127.0.0.1 with the certificate it is given and copies
// the decrypted bytes to the plain HTTP server on the port it is given, so that server records every request.
'use strict';
const fs = require('node:fs');
const net = require('node:net');
const tls = require('node:tls');

const [certFile, keyFile, backendPort] = process.argv.slice(2);
const server = tls.createServer({ cert: fs.readFileSync(certFile), key: fs.readFileSync(keyFile) }, (client) => {
  const upstream = net.connect(Number(backendPort), '127.0.0.1');
  client.on('error', () => upstream.destroy());
  upstream.on('error', () => client.destroy());
  client.pipe(upstream);
  upstream.pipe(client);
});
server.listen(0, '127.0.0.1', () => {
  process.stdout.write(String(server.address().port) + '\n');
});
