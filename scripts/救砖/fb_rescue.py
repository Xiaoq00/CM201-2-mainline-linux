#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
CM201-2 (Hi3798MV300H) 一键救砖 —— 原厂 fastboot + TFTP 刷回可用系统
带完整性校验：crc32 不符则拒绝写盘 / 拒绝启动，绝不把坏件写进 eMMC。

用法：
    python fb_rescue.py COM4
可选参数（一般不用改）：
    --kernel kernel_snapshot.bin  --dtb dtb_snapshot.bin
    --ip 192.168.1.201  --server 192.168.1.146
    --kcrc 6071b030  --dcrc 4286de76
流程：
    等待断电上电 → 连发 Ctrl+C 停在 fastboot# → 设 IP → ping → tftp 内核
    → crc32 校验 → mmc write → 回读 crc32 再校验 → 同样处理 DTB
    → 三段预加载 → go 0x0203F000 → 抓启动输出判断成功/panic
"""
import argparse
import re
import sys
import time

import serial

BAIL = 0


def log(msg):
    ts = time.strftime('%H:%M:%S')
    print('[%s] %s' % (ts, msg), flush=True)


class Box:
    def __init__(self, port):
        self.ser = serial.Serial(port, 115200, timeout=0.02)
        self.ser.dtr = False
        self.ser.rts = False
        time.sleep(0.2)
        self.ser.reset_input_buffer()

    def close(self):
        try:
            self.ser.close()
        except Exception:
            pass

    def read_for(self, sec):
        out = b''
        end = time.time() + sec
        while time.time() < end:
            n = self.ser.in_waiting
            if n:
                out += self.ser.read(n)
            else:
                time.sleep(0.005)
        return out.decode('utf-8', 'replace')

    def catch_fastboot(self, limit, label=''):
        """从断电期间就开始连发 Ctrl+C，直到看见 fastboot# """
        buf = b''
        t0 = time.time()
        last_note = 0
        log('等待上电并连发 Ctrl+C%s（最多 %d 秒）...' % (label, limit))
        while time.time() - t0 < limit:
            try:
                self.ser.write(b'\x03')
            except Exception:
                pass
            time.sleep(0.02)
            n = self.ser.in_waiting
            if n:
                buf += self.ser.read(n)
            if b'fastboot#' in buf:
                log('已停在原厂 fastboot 提示符（用时 %.0f 秒）' % (time.time() - t0))
                self.read_for(0.6)
                return True
            if time.time() - last_note > 20:
                log('  ...仍在等待上电（%.0f 秒）' % (time.time() - t0))
                last_note = time.time()
            if len(buf) > 100000:
                buf = buf[-20000:]
        log('失败：%d 秒内没抓到 fastboot 提示符' % limit)
        return False

    def send(self, cmd, wait, expect):
        """发命令并等到 expect 里任一正则命中，或超时。返回 (ok, text)"""
        self.ser.reset_input_buffer()
        log('>>> ' + cmd)
        self.ser.write((cmd + '\r').encode())
        self.ser.flush()
        out = ''
        end = time.time() + wait
        while time.time() < end:
            n = self.ser.in_waiting
            if n:
                out += self.ser.read(n).decode('utf-8', 'replace')
                for pat in expect:
                    if re.search(pat, out):
                        return True, out
            else:
                time.sleep(0.01)
        return False, out


def need(pattern, text):
    m = re.search(pattern, text)
    return m.group(0) if m else None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('port')
    ap.add_argument('--kernel', default='kernel_snapshot.bin')
    ap.add_argument('--dtb', default='dtb_snapshot.bin')
    ap.add_argument('--ip', default='192.168.1.201')
    ap.add_argument('--server', default='192.168.1.146')
    ap.add_argument('--kcrc', default='6071b030')
    ap.add_argument('--dcrc', default='4286de76')
    ap.add_argument('--kblocks', default='0x1B000')
    ap.add_argument('--kaddr', default='0x82000')
    ap.add_argument('--daddr', default='0xC2000')
    ap.add_argument('--capture', type=int, default=120)
    a = ap.parse_args()

    box = Box(a.port)
    try:
        if not box.catch_fastboot(1200):
            return 2

        ok, out = box.send('setenv ipaddr ' + a.ip, 3, [r'fastboot#'])
        ok, out = box.send('setenv serverip ' + a.server, 3, [r'fastboot#'])

        alive = False
        for i in range(3):
            ok, out = box.send('ping ' + a.server, 8, [r'is alive', r'is not alive', r'ping failed'])
            if 'is alive' in out:
                alive = True
                break
            log('ping 失败，重试 %d/3' % (i + 1))
        if not alive:
            log('失败：盒子 ping 不到 PC（检查网线/PC 防火牆 UDP+ICMP/网段）')
            return 3

        # ---------- 内核 ----------
        ok, out = box.send('tftp 0x10000000 ' + a.kernel, 240,
                           [r'Bytes transferred', r'TFTP error', r'error'])
        if 'Bytes transferred' not in out:
            log('失败：内核 TFTP 下载失败')
            print(out[-1500:])
            return 4

        ok, out = box.send('crc32 0x10000000 0x3600000', 15, [r'CRC32 for'])
        got = need(r'==>\s*([0-9a-fA-F]{8})', out)
        log('内存内核 crc32 = %s' % got)
        if not got or got.lower() != a.kcrc.lower():
            log('中止：内存里的内核 crc32 与预期 %s 不符，可能 TFTP 传坏了，不写盘' % a.kcrc)
            return 5

        ok, out = box.send('mmc write 0 0x10000000 %s %s' % (a.kaddr, a.kblocks), 60,
                           [r'written: OK', r'Error', r'error'])
        if 'written: OK' not in out:
            log('失败：内核写盘失败')
            print(out[-1000:])
            return 6

        ok, out = box.send('mmc read 0 0x20000000 %s %s' % (a.kaddr, a.kblocks), 40,
                           [r'blocks read: OK', r'Error'])
        ok, out = box.send('crc32 0x20000000 0x3600000', 20, [r'CRC32 for'])
        back = need(r'==>\s*([0-9a-fA-F]{8})', out)
        log('回读内核 crc32 = %s' % back)
        if not back or back.lower() != a.kcrc.lower():
            log('中止：回读校验不符，写盘没生效，不启动')
            return 7
        log('✔ 内核已写入并校验通过')

        # ---------- DTB ----------
        ok, out = box.send('tftp 0x0f000000 ' + a.dtb, 30, [r'Bytes transferred', r'TFTP error'])
        if 'Bytes transferred' not in out:
            log('失败：DTB TFTP 下载失败')
            return 8
        ok, out = box.send('crc32 0x0f000000 0x4000', 10, [r'CRC32 for'])
        got = need(r'==>\s*([0-9a-fA-F]{8})', out)
        if not got or got.lower() != a.dcrc.lower():
            log('中止：内存 DTB crc32=%s 与预期 %s 不符' % (got, a.dcrc))
            return 9
        ok, out = box.send('mmc write 0 0x0f000000 %s 0x20' % a.daddr, 20, [r'written: OK', r'Error'])
        if 'written: OK' not in out:
            log('失败：DTB 写盘失败')
            return 10
        ok, out = box.send('mmc read 0 0x20000000 %s 0x20' % a.daddr, 20, [r'blocks read: OK'])
        ok, out = box.send('crc32 0x20000000 0x4000', 10, [r'CRC32 for'])
        back = need(r'==>\s*([0-9a-fA-F]{8})', out)
        if not back or back.lower() != a.dcrc.lower():
            log('中止：DTB 回读校验不符')
            return 11
        log('✔ DTB 已写入并校验通过')

        # ---------- 启动 ----------
        log('加载三段并启动')
        box.send('mmc read 0 0x10000000 %s %s' % (a.kaddr, a.kblocks), 40, [r'blocks read: OK'])
        box.send('mmc read 0 0x0f000000 %s 0x800' % a.daddr, 15, [r'blocks read: OK'])
        box.send('mmc read 0 0x02000000 0xD2000 0x800', 15, [r'blocks read: OK'])

        box.ser.reset_input_buffer()
        box.ser.write(b'go 0x0203F000\r')
        log('已执行 go 0x0203F000，抓启动日志 %d 秒' % a.capture)
        out = ''
        end = time.time() + a.capture
        verdict = None
        while time.time() < end:
            n = box.ser.in_waiting
            if n:
                chunk = box.ser.read(n).decode('utf-8', 'replace')
                out += chunk
                if 'login:' in out or 'Debian GNU/Linux' in out:
                    verdict = 'ok'
                    break
                if 'Kernel panic' in out or 'not syncing' in out:
                    verdict = 'panic'
                    break
            else:
                time.sleep(0.02)
        tail = out[-2500:]
        print(tail)
        if verdict == 'ok':
            log('✔✔ 救砖成功：系统已启动到 Debian')
            log('   网口 http://192.168.1.123/   WiFi 192.168.1.37   SSH root 可登')
            return 0
        if verdict == 'panic':
            log('✘ 内核 panic：说明刷进去的内核本身不可用，换一份再试')
            return 12
        log('未判定：%d 秒内既没看到登录提示也没看到 panic，请人工看串口' % a.capture)
        return 13
    finally:
        box.close()


if __name__ == '__main__':
    sys.exit(main())