#!/usr/bin/env python3
"""Continuous ^C spam from power-off; stop when factory fastboot prompt appears, then run cmd file."""
import sys, time, serial

PORT = sys.argv[1]
CMDFILE = sys.argv[2]
SPAM_LIMIT = float(sys.argv[3])
CAPTURE = int(sys.argv[4])

cmds = []
with open(CMDFILE, 'r', encoding='utf-8') as f:
    for line in f:
        line = line.strip()
        if not line or line.startswith('#'):
            continue
        if '|' in line:
            c, w = line.rsplit('|', 1)
            cmds.append((c.strip(), float(w)))
        else:
            cmds.append((line, 4.0))

ser = serial.Serial(PORT, 115200, timeout=0.02)
ser.dtr = False
ser.rts = False
time.sleep(0.2)
ser.reset_input_buffer()


def log(m):
    print(m, flush=True)


def read_for(sec):
    out = b''
    end = time.time() + sec
    while time.time() < end:
        n = ser.in_waiting
        if n:
            out += ser.read(n)
        else:
            time.sleep(0.005)
    return out


buf = b''
log('[spamming ctrl-c]')
t0 = time.time()
caught = False
while time.time() - t0 < SPAM_LIMIT:
    try:
        ser.write(b'\x03')
    except Exception as e:
        log('write err ' + str(e))
    time.sleep(0.02)
    n = ser.in_waiting
    if n:
        chunk = ser.read(n)
        buf += chunk
        if b'fastboot#' in buf:
            caught = True
            break
        if b'HC2910#' in buf:
            # mainline u-boot reached -> we missed the window
            log('[MISS] reached mainline u-boot')
            buf = b''
            # keep spamming until power cycle resets the trace
    if len(buf) > 200000:
        buf = buf[-50000:]

log('[caught=%s elapsed=%.1fs]' % (caught, time.time() - t0))
if not caught:
    log('FAIL: never saw factory fastboot prompt')
    ser.close()
    sys.exit(2)

ser.write(b'\r')
log(read_for(1.0).decode('utf-8', 'replace'))

for c, w in cmds:
    log('>>> ' + c)
    ser.write((c + '\r').encode())
    ser.flush()
    log(read_for(w).decode('utf-8', 'replace'))

log('[capture %ds]' % CAPTURE)
end = time.time() + CAPTURE
acc = b''
last = time.time()
while time.time() < end:
    n = ser.in_waiting
    if n:
        acc += ser.read(n)
    if len(acc) > 3000 or (acc and time.time() - last > 2):
        log(acc.decode('utf-8', 'replace'))
        acc = b''
        last = time.time()
    time.sleep(0.01)
if acc:
    log(acc.decode('utf-8', 'replace'))
ser.close()
log('[done]')