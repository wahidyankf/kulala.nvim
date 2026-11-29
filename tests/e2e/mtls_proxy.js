// A TLS terminator for the end-to-end level that can ask the client for a certificate. It takes the certificate and key
// it is given. When a CA file is given (or "-" for none), it asks for a client certificate and checks it against that CA.
// For each connection it appends one JSON line to the record file, with the subject and SHA-256 fingerprint of the
// client certificate it received, or null when the client sent none. Then it copies the decrypted bytes to the plain
// HTTP server on the port it is given, so that server records every request.
'use strict';
const fs = require('node:fs');
const net = require('node:net');
const tls = require('node:tls');

const [certFile, keyFile, caFile, backendPort, recordFile] = process.argv.slice(2);
const options = { cert: fs.readFileSync(certFile), key: fs.readFileSync(keyFile) };
if (caFile !== '-') {
  options.ca = fs.readFileSync(caFile);
  options.requestCert = true;
  options.rejectUnauthorized = true;
}

const server = tls.createServer(options, (client) => {
  const peer = client.getPeerCertificate();
  const record = peer && peer.fingerprint256 ? { subject: peer.subject.CN, fingerprint256: peer.fingerprint256 } : null;
  fs.appendFileSync(recordFile, JSON.stringify(record) + '\n');

  const upstream = net.connect(Number(backendPort), '127.0.0.1');
  client.on('error', () => upstream.destroy());
  upstream.on('error', () => client.destroy());
  client.pipe(upstream);
  upstream.pipe(client);
});
server.on('tlsClientError', () => {});
server.listen(0, '127.0.0.1', () => {
  process.stdout.write(String(server.address().port) + '\n');
});
