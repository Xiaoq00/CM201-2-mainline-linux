#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Hi3798 盒子控制台 —— 局域网状态面板（零依赖，只用标准库）"""
import json
import os
import re
import subprocess
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

BASE = os.path.dirname(os.path.abspath(__file__))
PORT = 80
START = time.time()

_prev = {"total": 0, "idle": 0, "t": 0.0}


def rd(path):
    try:
        with open(path) as f:
            return f.read().strip()
    except Exception:
        return ""


def sh(cmd, timeout=2.0):
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return p.stdout.strip()
    except Exception:
        return ""


def cpu_percent():
    try:
        line = rd("/proc/stat").splitlines()[0]
        vals = list(map(int, line.split()[1:]))
        idle = vals[3] + vals[4]
        total = sum(vals)
        now = time.time()
        pct = _prev.get("last", 0.0)
        dt = now - _prev["t"]
        if _prev["t"] and dt > 0.2 and total > _prev["total"]:
            d_total = total - _prev["total"]
            d_idle = idle - _prev["idle"]
            pct = max(0.0, min(100.0, (1.0 - d_idle / d_total) * 100.0))
        _prev.update(total=total, idle=idle, t=now, last=pct)
        return round(pct, 1)
    except Exception:
        return 0.0


def mem_info():
    out = {}
    try:
        for line in rd("/proc/meminfo").splitlines():
            k, v = line.split(":", 1)
            out[k] = int(v.strip().split()[0])
        total = out.get("MemTotal", 0)
        avail = out.get("MemAvailable", out.get("MemFree", 0))
        used = total - avail
        return {
            "total_mb": round(total / 1024),
            "used_mb": round(used / 1024),
            "avail_mb": round(avail / 1024),
            "percent": round(used * 100.0 / total, 1) if total else 0.0,
        }
    except Exception:
        return {"total_mb": 0, "used_mb": 0, "avail_mb": 0, "percent": 0.0}


def disk_info():
    try:
        st = os.statvfs("/")
        total = st.f_blocks * st.f_frsize
        free = st.f_bavail * st.f_frsize
        used = total - free
        return {
            "total_gb": round(total / 1024 ** 3, 2),
            "used_gb": round(used / 1024 ** 3, 2),
            "free_gb": round(free / 1024 ** 3, 2),
            "percent": round(used * 100.0 / total, 1) if total else 0.0,
        }
    except Exception:
        return {"total_gb": 0, "used_gb": 0, "free_gb": 0, "percent": 0.0}


def temp_c():
    for p in ("/sys/class/thermal/thermal_zone0/temp",):
        v = rd(p)
        if v:
            try:
                return round(int(v) / 1000.0, 1)
            except Exception:
                pass
    return None


def net_info():
    ips = {}
    out = sh(["ip", "-o", "-4", "addr", "show"])
    for line in out.splitlines():
        m = re.match(r"\d+:\s+(\S+)\s+inet\s+([\d.]+)/", line)
        if m and m.group(1) not in ips:
            ips[m.group(1)] = m.group(2)
    res = []
    for name, label in (("end0", "有线"), ("wlan0", "无线")):
        if name not in ips and not os.path.exists("/sys/class/net/" + name):
            continue
        state = rd("/sys/class/net/%s/operstate" % name) or "unknown"
        speed = rd("/sys/class/net/%s/speed" % name)
        mac = rd("/sys/class/net/%s/address" % name)
        item = {
            "name": name,
            "label": label,
            "ip": ips.get(name, "—"),
            "state": state,
            "speed": (speed + " Mbps") if speed and speed.isdigit() else "",
            "mac": mac,
            "ssid": "",
        }
        if name == "wlan0":
            link = sh(["iw", "dev", "wlan0", "link"])
            m = re.search(r"SSID:\s*(.+)", link)
            if m:
                item["ssid"] = m.group(1).strip()
            else:
                item["ssid"] = "未连接" if state != "up" else ""
        res.append(item)
    return res


def services():
    names = [
        ("ssh", "SSH 远程"),
        ("wifi-rebind", "WiFi 固件重绑"),
        ("wpa_supplicant@wlan0", "WiFi 连接"),
        ("systemd-networkd", "网络管理"),
        ("boxdash", "控制台面板"),
    ]
    out = []
    for n, label in names:
        st = sh(["systemctl", "is-active", n]) or "unknown"
        out.append({"name": n, "label": label, "state": st})
    return out


def stats():
    up = 0.0
    try:
        up = float(rd("/proc/uptime").split()[0])
    except Exception:
        pass
    load = rd("/proc/loadavg").split()[:3]
    freq = rd("/sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq")
    try:
        freq_mhz = round(int(freq) / 1000)
    except Exception:
        freq_mhz = None
    cores = os.cpu_count() or 0
    osname = "Linux"
    try:
        for line in rd("/etc/os-release").splitlines():
            if line.startswith("PRETTY_NAME="):
                osname = line.split("=", 1)[1].strip().strip('"')
                break
    except Exception:
        pass
    return {
        "ok": True,
        "ts": int(time.time()),
        "hostname": rd("/proc/sys/kernel/hostname") or "hi3798",
        "kernel": os.uname().release,
        "os": osname,
        "uptime": round(up),
        "cpu": {
            "percent": cpu_percent(),
            "cores": cores,
            "freq_mhz": freq_mhz,
            "model": "Cortex-A53",
            "load": load,
        },
        "mem": mem_info(),
        "disk": disk_info(),
        "temp_c": temp_c(),
        "net": net_info(),
        "services": services(),
    }


class Handler(BaseHTTPRequestHandler):
    server_version = "BoxDash/1.0"

    def log_message(self, fmt, *args):
        pass

    def _send(self, code, body, ctype="application/json; charset=utf-8"):
        if isinstance(body, str):
            body = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        try:
            self.wfile.write(body)
        except Exception:
            pass

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path in ("/", "/index.html"):
            try:
                with open(os.path.join(BASE, "index.html"), "rb") as f:
                    self._send(200, f.read(), "text/html; charset=utf-8")
            except Exception:
                self._send(500, "index missing", "text/plain; charset=utf-8")
        elif path == "/api/stats":
            self._send(200, json.dumps(stats(), ensure_ascii=False))
        elif path == "/favicon.ico":
            self._send(204, b"", "image/x-icon")
        else:
            self._send(404, json.dumps({"ok": False, "error": "not found"}))


if __name__ == "__main__":
    srv = ThreadingHTTPServer(("0.0.0.0", PORT), Handler)
    srv.serve_forever()