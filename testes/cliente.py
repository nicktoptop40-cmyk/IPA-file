"""Faz o papel do iPhone: conecta, envia poses e guarda o H.264 recebido.

Uso: python cliente.py HOST PORTA CODIGO SEGUNDOS SAIDA.h264
"""
import hashlib
import hmac
import math
import socket
import struct
import sys
import threading
import time


def receive(link, size):
    data = b""
    while len(data) < size:
        part = link.recv(size - len(data))
        if not part:
            raise ConnectionError("conexão fechada")
        data += part
    return data


def message(link):
    size, kind = struct.unpack("<IB", receive(link, 5))
    return kind, receive(link, size)


def send(link, kind, body=b""):
    link.sendall(struct.pack("<IB", len(body), kind) + body)


def connect(host, port, code):
    link = socket.create_connection((host, port), 5)
    kind, nonce = message(link)
    assert kind == 1 and len(nonce) == 16
    proof = hmac.new(code.encode(), nonce, hashlib.sha256).digest()
    send(link, 16, proof + struct.pack("<3f", 0.75, 0.70, 0.064))
    return link, *message(link)


def main():
    host, port, code, seconds, path = sys.argv[1], int(sys.argv[2]), sys.argv[3], float(sys.argv[4]), sys.argv[5]
    for _ in range(60):
        try:
            link, kind, _ = connect(host, port, "00000000")
            break
        except OSError:
            time.sleep(1)
    assert kind == 3, "o código errado precisa ser recusado"
    link.close()

    link, kind, body = connect(host, port, code)
    assert kind == 2, kind
    width, height, fps, tx, ty = struct.unpack("<2H3f", body)
    print(f"aceito {width}x{height} a {fps:.0f} fps, tangentes {tx:.2f} {ty:.2f}")

    end = time.time() + seconds

    def poses():
        start = time.time()
        while time.time() < end:
            t = time.time() - start
            yaw = 0.35 * math.sin(t)
            head = struct.pack("<7f", 0, math.sin(yaw / 2), 0, math.cos(yaw / 2), 0, 0, 0)
            pinch = 1.0 if int(t) % 3 == 0 else 0.0
            hands = b"".join(
                struct.pack("<B4f3f2f2fB", 1, 0, 0, 0, 1, side * 0.2, -0.2, -0.4, 0, 0, pinch, 0, 0) for side in (-1, 1)
            )
            try:
                send(link, 17, head + hands)
            except OSError:
                return
            time.sleep(1 / 60)

    threading.Thread(target=poses, daemon=True).start()
    frames = keys = size = 0
    link.settimeout(5)
    with open(path, "wb") as output:
        while time.time() < end:
            try:
                kind, body = message(link)
            except TimeoutError:
                print("sem vídeo há 5 segundos")
                break
            if kind == 4:
                if frames == 0:
                    assert body[0] == 1, "o primeiro quadro precisa ser completo"
                    assert b"\x00\x00\x01\x67" in body[25:300], "faltam os parâmetros H.264"
                frames += 1
                keys += body[0]
                size += len(body)
                output.write(body[25:])
    link.close()
    print(f"{frames} quadros, {keys} completos, {size / 1e6 / seconds * 8:.1f} Mbps, {frames / seconds:.0f} fps")
    sys.exit(0 if frames > 10 else 1)


if __name__ == "__main__":
    main()
