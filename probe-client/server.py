# An HTTPS server with a self-signed certificate that answers status.php like a Nextcloud server.
import http.server, json, socketserver, ssl, sys

class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = json.dumps({"installed": True, "maintenance": False, "needsDbUpgrade": False, "version": "32.0.0.1",
                           "versionstring": "32.0.0", "edition": "", "productname": "Nextcloud", "extendedSupport": False}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

class Server(http.server.ThreadingHTTPServer):
    def server_bind(self):
        # The original looks up the host name, for which macOS asks the user about access to the local network.
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = "localhost", 8443

server = Server(("127.0.0.1", 8443), Handler)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(sys.argv[1], sys.argv[2])
server.socket = context.wrap_socket(server.socket, server_side=True)
server.serve_forever()
