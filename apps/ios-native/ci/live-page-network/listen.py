#!/usr/bin/env python3
"""Listens on 127.0.0.1:<port>, TCP and UDP, and writes down everything that
arrives, one JSON line each: a request's first line, a bare connection, a
STUN packet. For the live pages' network test: with Kore's locks on, the file
must stay empty.

    python3 listen.py <port> <file>
"""
import json, socket, sys, threading

port, out = int(sys.argv[1]), open(sys.argv[2], "a", buffering=1)


def saw(kind, what):
    out.write(json.dumps({"kind": kind, "what": what}) + "\n")


def serve(connection):
    with connection:
        connection.settimeout(2)
        try:
            data = connection.recv(4096)
        except OSError:
            data = b""
        saw("tcp", data.split(b"\r\n")[0].decode("latin1") if data else "(connection)")
        try:
            connection.sendall(b"HTTP/1.1 200 OK\r\nAccess-Control-Allow-Origin: *\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
        except OSError:
            pass


def packets(udp):
    while True:
        data, _ = udp.recvfrom(2048)
        saw("udp", f"{len(data)} bytes")


tcp = socket.create_server(("127.0.0.1", port))
udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
udp.bind(("127.0.0.1", port))
threading.Thread(target=packets, args=(udp,), daemon=True).start()
print("listening", flush=True)
while True:
    threading.Thread(target=serve, args=(tcp.accept()[0],), daemon=True).start()
