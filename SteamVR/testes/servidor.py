"""Faz o papel do PC: aceita o app e repete um quadro H.264 gravado do driver.

Uso: python servidor.py CODIGO QUADRO.h264
"""
import hashlib
import hmac
import os
import socket
import struct
import sys
import threading
import time

from cliente import message, send


def serve(link, code, picture):
    try:
        nonce = os.urandom(16)
        send(link, 1, nonce)
        kind, body = message(link)
        if kind != 16 or not hmac.compare_digest(body[:32], hmac.new(code.encode(), nonce, hashlib.sha256).digest()):
            send(link, 3)
            return
        print("app conectado, abertura %.2f %.2f, lentes %.3f" % struct.unpack("<3f", body[32:]), flush=True)
        send(link, 2, struct.pack("<2H3f", 1280, 640, 30, 0.85, 0.8))
        state = {"poses": 0}

        def read():
            try:
                while True:
                    kind, _ = message(link)
                    state["poses"] += kind == 17
            except OSError:
                pass

        threading.Thread(target=read, daemon=True).start()
        while True:
            send(link, 4, struct.pack("<B6f", 1, 0.85, 0.8, 0, 0, 0, 1) + picture)
            time.sleep(1 / 30)
            if state["poses"] and not state.get("seen"):
                state["seen"] = print("recebendo a cabeça e as mãos", flush=True) or True
    except OSError as error:
        print("app saiu:", error, flush=True)


if __name__ == "__main__":
    with open(sys.argv[2], "rb") as file:
        picture = file.read()
    with socket.create_server(("127.0.0.1", 9460)) as server:
        while True:
            client, _ = server.accept()
            threading.Thread(target=serve, args=(client, sys.argv[1], picture), daemon=True).start()
