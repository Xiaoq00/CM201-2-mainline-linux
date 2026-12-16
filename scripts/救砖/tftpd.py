#!/usr/bin/env python3
"""Minimal read-only TFTP server (RFC 1350 + blksize/tsize options)."""
import os, socket, struct, sys, threading, time

ROOT = sys.argv[1] if len(sys.argv) > 1 else r'D:\temp_hi\tftp'
BIND = ('0.0.0.0', 69)

LOG = os.path.join(ROOT, 'tftp_server.log')


def log(m):
    line = f'[{time.strftime("%H:%M:%S")}] {m}'
    print(line, flush=True)
    with open(LOG, 'a', encoding='utf-8') as f:
        f.write(line + '\n')


OP_RRQ, OP_WRQ, OP_DATA, OP_ACK, OP_ERROR, OP_OACK = 1, 2, 3, 4, 5, 6


def handle(req, addr, sock):
    try:
        opcode = struct.unpack('>H', req[:2])[0]
        if opcode != OP_RRQ:
            sock.sendto(struct.pack('>HH', OP_ERROR, 4) + b'only read\x00', addr)
            log(f'{addr} unsupported opcode {opcode}')
            return
        parts = req[2:].split(b'\x00')
        fname = parts[0].decode('utf-8', 'replace')
        opts = {}
        rest = [p for p in parts[1:] if p]
        for i in range(0, len(rest) - 1, 2):
            opts[rest[i].decode().lower()] = rest[i + 1].decode()
        path = os.path.join(ROOT, os.path.basename(fname))
        if not os.path.exists(path):
            sock.sendto(struct.pack('>HH', OP_ERROR, 1) + b'not found\x00', addr)
            log(f'{addr} RRQ {fname} -> NOT FOUND')
            return
        data = open(path, 'rb').read()
        log(f'{addr} RRQ {fname} ({len(data)} B) opts={opts}')

        blksize = 512
        oack = b''
        if 'blksize' in opts:
            try:
                blksize = max(8, min(int(opts['blksize']), 65464))
            except ValueError:
                blksize = 512
            oack += b'blksize\x00' + str(blksize).encode() + b'\x00'
        if 'tsize' in opts:
            oack += b'tsize\x00' + str(len(data)).encode() + b'\x00'
        if oack:
            sock.sendto(struct.pack('>H', OP_OACK) + oack, addr)
            pkt, _ = sock.recvfrom(2048)
            if struct.unpack('>H', pkt[:2])[0] != OP_ACK:
                log('no ACK for OACK')
                return
        timeout = 3.0
        total = len(data)
        nblocks = (total + blksize - 1) // blksize
        blk = 1
        sent = 0
        while sent <= total:
            chunk = data[sent:sent + blksize]
            pkt = struct.pack('>HH', OP_DATA, blk & 0xFFFF) + chunk
            acked = False
            for attempt in range(8):
                sock.sendto(pkt, addr)
                try:
                    r, _ = sock.recvfrom(1024)
                except socket.timeout:
                    continue
                if struct.unpack('>H', r[:2])[0] != OP_ACK:
                    continue
                if struct.unpack('>H', r[2:4])[0] == (blk & 0xFFFF):
                    acked = True
                    break
            if not acked:
                log(f'block {blk} failed')
                return
            sent += len(chunk)
            blk += 1
            if len(chunk) < blksize:
                break
        log(f'{addr} done {fname} sent={sent}')
    except Exception as e:
        log(f'error {addr}: {e}')
    finally:
        sock.close()


def main():
    srv = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(BIND)
    log(f'tftp server listening on {BIND} root={ROOT}')
    while True:
        req, addr = srv.recvfrom(2048)
        t = threading.Thread(target=handle, args=(req, addr, socket.socket(socket.AF_INET, socket.SOCK_DGRAM)), daemon=True)
        t.start()


if __name__ == '__main__':
    main()