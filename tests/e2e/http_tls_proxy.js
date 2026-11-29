// A TLS terminator for the HTTP end-to-end specs. It takes HTTPS from curl on 127.0.0.1 with the certificate it is given
// and copies the decrypted bytes to the plain HTTP server on the port it is given, so that server records every request.
// Arguments: certFile keyFile backendPort [clientCaFile|-] [h2]. With a client CA file the proxy asks each client for a
// certificate; it does not check it, so a test sees what curl presented. The first stdout line is the port; each later
// line is "conn <server name the client asked for> <common name of the client certificate, or ->".
// With h2 the terminator offers ALPN h2 and http/1.1 and answers each request itself: it sends the request on to the
// plain HTTP server as HTTP/1.1 and copies the reply back. Each request it gets also writes a line "http <version>",
// the HTTP version the client used, so a test can see that the request really arrived over HTTP/2.
'use strict';
const fs = require('node:fs');
const http = require('node:http');
const http2 = require('node:http2');
const net = require('node:net');
const tls = require('node:tls');

const [certFile, keyFile, backendPort, clientCaFile, mode] = process.argv.slice(2);
const options = { cert: fs.readFileSync(certFile), key: fs.readFileSync(keyFile) };
if (clientCaFile && clientCaFile !== '-') {
  options.requestCert = true;
  options.rejectUnauthorized = false;
}

// The headers that belong to one connection, which a proxy does not pass on.
const HOP_BY_HOP = new Set([
  'connection', 'keep-alive', 'proxy-connection', 'te', 'trailer', 'transfer-encoding', 'upgrade', 'http2-settings',
]);

function passOnHeaders(headers) {
  const passed = {};
  for (const [name, value] of Object.entries(headers)) {
    if (!name.startsWith(':') && !HOP_BY_HOP.has(name)) passed[name] = value;
  }
  return passed;
}

function forward(req, res) {
  process.stdout.write('http ' + req.httpVersion + '\n');
  const headers = passOnHeaders(req.headers);
  if (!headers.host) headers.host = req.authority;
  const upstream = http.request(
    { host: '127.0.0.1', port: Number(backendPort), method: req.method, path: req.url, headers },
    (reply) => {
      res.writeHead(reply.statusCode, passOnHeaders(reply.headers));
      reply.pipe(res);
    }
  );
  upstream.on('error', () => {
    if (!res.headersSent) res.writeHead(502);
    res.end();
  });
  req.pipe(upstream);
}

let server;
if (mode === 'h2') {
  server = http2.createSecureServer({ ...options, allowHTTP1: true, ALPNProtocols: ['h2', 'http/1.1'] }, forward);
  server.on('sessionError', () => {});
  server.on('tlsClientError', () => {});
} else {
  server = tls.createServer(options, (client) => {
    const peer = client.getPeerCertificate();
    const name = peer && peer.subject && peer.subject.CN ? peer.subject.CN : '-';
    process.stdout.write('conn ' + (client.servername || '-') + ' ' + name + '\n');
    const upstream = net.connect(Number(backendPort), '127.0.0.1');
    client.on('error', () => upstream.destroy());
    upstream.on('error', () => client.destroy());
    client.pipe(upstream);
    upstream.pipe(client);
  });
}
server.listen(0, '127.0.0.1', () => {
  process.stdout.write(String(server.address().port) + '\n');
});
