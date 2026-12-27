#!/usr/bin/env python3
"""Read-only bridge from a Bambu Lab printer's LAN MQTT to the Omarchy bar.

Discovers the printer from Bambu Studio's own configuration and network
connections, verifies the printer's TLS certificate against Bambu's CA, and
writes a small sanitized JSON status file that BarWidget.qml displays.

No credentials are ever written into the status file or the logs.
"""

import fcntl
import json
import os
import re
import signal
import socket
import ssl
import struct
import subprocess
import sys
import time
from pathlib import Path

PLUGIN_DIR = Path(__file__).resolve().parent
CA_CERT = PLUGIN_DIR / "ca_cert.pem"
CONFIG_FILE = PLUGIN_DIR / "config.json"
CACHE_DIR = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache"))
STATUS_FILE = CACHE_DIR / "omarchy-bambu-print.json"

STUDIO_CONFS = [
    Path.home() / ".var/app/com.bambulab.BambuStudio/config/BambuStudio/BambuStudio.conf",
    Path.home() / ".config/BambuStudio/BambuStudio.conf",
]

KEEPALIVE = 30
RECONNECT_MIN = 2
RECONNECT_MAX = 30
MAX_MESSAGE = 256 * 1024

running = True


def log(msg):
    print(f"[bambu-print] {msg}", flush=True)


def handle_signal(signum, frame):
    global running
    running = False


def encode_str(value):
    raw = value.encode("utf-8") if isinstance(value, str) else bytes(value)
    return struct.pack("!H", len(raw)) + raw


def encode_len(length):
    out = bytearray()
    while True:
        byte = length % 128
        length //= 128
        if length:
            byte |= 0x80
        out.append(byte)
        if not length:
            return bytes(out)


def recv_exact(sock, count):
    buf = bytearray()
    while len(buf) < count:
        chunk = sock.recv(count - len(buf))
        if not chunk:
            raise EOFError("connection closed")
        buf.extend(chunk)
    return bytes(buf)


def read_packet(sock):
    header = recv_exact(sock, 1)[0]
    multiplier = 1
    length = 0
    while True:
        byte = recv_exact(sock, 1)[0]
        length += (byte & 0x7F) * multiplier
        if not byte & 0x80:
            break
        multiplier *= 128
        if multiplier > 128 ** 4 or length > MAX_MESSAGE:
            raise ValueError("invalid MQTT packet size")
    body = recv_exact(sock, length) if length else b""
    return header >> 4, body


def read_utf8(body, offset):
    if offset + 2 > len(body):
        raise ValueError("short MQTT string")
    size = struct.unpack("!H", body[offset:offset + 2])[0]
    offset += 2
    if offset + size > len(body):
        raise ValueError("short MQTT string payload")
    return body[offset:offset + size].decode("utf-8", "replace"), offset + size


def mqtt_connect(sock, client_id, username, password):
    # 0xC2 = username flag + password flag + clean session (MQTT 3.1.1).
    payload = b"\x00\x04MQTT\x04\xC2" + struct.pack("!H", KEEPALIVE)
    payload += encode_str(client_id) + encode_str(username) + encode_str(password)
    sock.sendall(b"\x10" + encode_len(len(payload)) + payload)
    ptype, body = read_packet(sock)
    if ptype != 2 or len(body) < 2 or body[0] != 0 or body[1] != 0:
        raise RuntimeError(f"MQTT CONNACK refused (code {body[1] if len(body) > 1 else '?'})")


def mqtt_subscribe(sock, topic):
    payload = struct.pack("!H", 1) + encode_str(topic) + b"\x00"
    sock.sendall(b"\x82" + encode_len(len(payload)) + payload)
    ptype, body = read_packet(sock)
    if ptype != 9 or len(body) < 3 or body[2] != 0:
        raise RuntimeError("MQTT SUBACK failed")


def mqtt_publish(sock, topic, obj):
    data = encode_str(topic) + json.dumps(obj, separators=(",", ":")).encode("utf-8")
    sock.sendall(b"\x30" + encode_len(len(data)) + data)


def mqtt_ping(sock):
    sock.sendall(b"\xC0\x00")
    ptype, _ = read_packet(sock)
    if ptype != 13:
        raise RuntimeError("missing PINGRESP")


def user_config():
    try:
        data = json.loads(CONFIG_FILE.read_text())
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


def studio_codes():
    """Return {serial: lan_access_code} stored by Bambu Studio."""
    codes = {}
    for path in STUDIO_CONFS:
        try:
            data = json.loads(path.read_text(errors="ignore"))
        except Exception:
            continue
        if not isinstance(data, dict):
            continue
        for section in ("access_code", "user_access_code"):
            entries = data.get(section)
            if not isinstance(entries, dict):
                continue
            for serial, code in entries.items():
                if re.fullmatch(r"[0-9A-Za-z]{12,24}", str(serial)) and re.fullmatch(r"[0-9A-Za-z]{6,16}", str(code)):
                    codes[str(serial)] = str(code)
    return codes


def studio_ips():
    """Find LAN IPs Bambu Studio is currently connected to on the MQTT port."""
    ips = []
    try:
        output = subprocess.check_output(["ss", "-tnp"], text=True, timeout=3)
    except Exception:
        output = ""
    for line in output.splitlines():
        if ":8883" not in line or "bambu" not in line.lower():
            continue
        match = re.search(r"(\d+\.\d+\.\d+\.\d+):8883\b", line)
        ip = match.group(1) if match else ""
        if ip and not ip.startswith("127.") and ip not in ips:
            ips.append(ip)
    return ips


def arp_ips():
    """Fallback: local IPs with Bambu Lab's MAC OUI, or any local printer candidates."""
    oui_ips, other_ips = [], []
    try:
        lines = Path("/proc/net/arp").read_text().splitlines()[1:]
    except Exception:
        return []
    for line in lines:
        fields = line.split()
        if len(fields) < 4:
            continue
        ip, mac = fields[0], fields[3].lower()
        if not re.fullmatch(r"\d+\.\d+\.\d+\.\d+", ip) or ip.startswith("127."):
            continue
        if mac.startswith(("3c:84:27", "00:1e:06")):
            if ip not in oui_ips:
                oui_ips.append(ip)
        elif re.match(r"^192\.168\.|^10\.|^172\.(1[6-9]|2\d|3[01])\.", ip) and fields[2] == "0x2":
            if ip not in other_ips:
                other_ips.append(ip)
    return oui_ips + other_ips


def discover():
    """Yield (serial, ip, access_code) candidates in confidence order."""
    cfg = user_config()
    codes = studio_codes()
    if cfg.get("device_id") and cfg.get("access_code"):
        serial = str(cfg["device_id"])
        codes[serial] = str(cfg["access_code"])
    ips = []
    if cfg.get("printer_ip"):
        ips.append(str(cfg["printer_ip"]))
    ips += studio_ips() + arp_ips()
    seen = set()
    ips = [ip for ip in ips if not (ip in seen or seen.add(ip))]

    if not codes or not ips:
        return
    for ip in ips:
        for serial, code in codes.items():
            yield serial, ip, code


def open_printer_connection(serial, ip, code):
    ctx = ssl.create_default_context()
    if CA_CERT.is_file():
        ctx.load_verify_locations(cafile=str(CA_CERT))
        # Python 3.13+ strict X509 validation rejects Bambu's CA (no keyUsage).
        ctx.verify_flags &= ~ssl.VERIFY_X509_STRICT
    else:
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
    raw = socket.create_connection((ip, 8883), timeout=6)
    sock = ctx.wrap_socket(raw, server_hostname=serial)
    if not CA_CERT.is_file():
        cert = sock.getpeercert(binary_form=True)
        # Without the bundled CA, at least require the certificate to name the serial.
        try:
            text = subprocess.check_output(
                ["openssl", "x509", "-inform", "DER", "-noout", "-subject"],
                input=cert, timeout=2, text=True,
            )
            if serial not in text:
                raise RuntimeError("certificate serial mismatch")
        except Exception as exc:
            sock.close()
            raise RuntimeError(f"certificate check failed: {exc}") from exc
    sock.settimeout(KEEPALIVE)
    mqtt_connect(sock, "omarchy-bar", "bblp", code)
    mqtt_subscribe(sock, f"device/{serial}/report")
    return sock


def as_int(value, default=0, lo=0, hi=100000):
    try:
        return max(lo, min(hi, int(float(value))))
    except (TypeError, ValueError):
        return default


def clean_str(value, limit=120):
    if not isinstance(value, str):
        return ""
    # Strip control characters so the QML PlainText label stays predictable.
    return re.sub(r"[\x00-\x1f\x7f]", "", value).strip()[:limit]


def snapshot(raw, connected):
    def pick(*keys):
        for key in keys:
            if key in raw and raw[key] not in (None, ""):
                return raw[key]
        return None

    state = clean_str(pick("gcode_state"), 24).upper()
    percent = as_int(pick("mc_percent", "percent", "prepare_per"), -1, -1, 100)
    remaining = as_int(pick("mc_remaining_time", "remain_time"), -1, -1, 10080)
    filename = clean_str(pick("subtask_name", "gcode_file", "file"))
    error_code = clean_str(pick("mc_print_error_code", "print_error", "fail_reason"), 32)
    return {
        "connected": connected,
        "updated_at": int(time.time()),
        "state": state,
        "percent": percent if percent >= 0 else 0,
        "remaining_minutes": remaining if remaining >= 0 else 0,
        "filename": filename,
        "layer": as_int(pick("layer_num"), 0, 0, 100000),
        "total_layers": as_int(pick("total_layer_num"), 0, 0, 100000),
        "nozzle_temp": round(float(as_int(pick("nozzle_temper"), 0, 0, 500)), 1),
        "bed_temp": round(float(as_int(pick("bed_temper"), 0, 0, 500)), 1),
        "error_code": error_code,
        "wifi_signal": clean_str(pick("wifi_signal"), 24),
    }


def write_status(data):
    """Single small write to a fixed path so FileView's inotify watch stays valid."""
    payload = json.dumps(data, separators=(",", ":"), ensure_ascii=True).encode("utf-8")
    try:
        fd = os.open(str(STATUS_FILE), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        try:
            os.write(fd, payload)
        finally:
            os.close(fd)
    except OSError as exc:
        log(f"could not write status: {exc}")


def mark_offline():
    """Keep the last known print fields, only marking the link as down."""
    data = {}
    try:
        data = json.loads(STATUS_FILE.read_text())
        if not isinstance(data, dict):
            data = {}
    except Exception:
        pass
    data["connected"] = False
    data["updated_at"] = int(time.time())
    write_status(data)


def session(serial, ip, code):
    """Run one MQTT session; returns seconds to wait before retrying."""
    sock = None
    try:
        sock = open_printer_connection(serial, ip, code)
        log(f"connected to printer at {ip} (certificate verified)")
        report_topic = f"device/{serial}/report"
        request_topic = f"device/{serial}/request"
        # Bambu A1/P1 send differential updates; "start" triggers a full snapshot.
        mqtt_publish(sock, request_topic, {"pushing": {"sequence_id": "20001", "command": "start"}})

        state = {}
        last_report = 0.0
        last_full = 0.0
        last_write = 0.0
        last_pushall = 0.0
        last_ping = time.monotonic()
        waiting_full = True
        connected_flag = True
        now = time.monotonic()

        while running:
            try:
                ptype, body = read_packet(sock)
                now = time.monotonic()
                last_ping = now
            except socket.timeout:
                now = time.monotonic()
                try:
                    mqtt_ping(sock)
                except Exception as exc:
                    log(f"keepalive lost: {exc}")
                    return RECONNECT_MIN
                last_ping = now
                if now - last_report > 35 and connected_flag:
                    connected_flag = False
                    mark_offline()
                continue

            if ptype == 3:  # PUBLISH
                try:
                    topic, offset = read_utf8(body, 0)
                    if topic != report_topic:
                        continue
                    message = json.loads(body[offset:].decode("utf-8"))
                    report = message.get("print")
                    if not isinstance(report, dict):
                        continue
                    if report.get("msg") == 0:
                        state = dict(report)
                        waiting_full = False
                        last_full = now
                    else:
                        state.update(report)
                    last_report = now
                    if not connected_flag:
                        connected_flag = True
                    if now - last_write >= 1.0 or report.get("mc_percent") is not None or report.get("msg") == 0:
                        write_status(snapshot(state, True))
                        last_write = now
                except (ValueError, UnicodeDecodeError, KeyError) as exc:
                    log(f"ignoring bad report: {exc}")

            if waiting_full and now - last_full > 8 and now - last_pushall > 8:
                # Request a complete snapshot if "start" did not produce one.
                if now - last_pushall > 300:
                    mqtt_publish(sock, request_topic, {
                        "pushing": {"sequence_id": "20002", "command": "pushall", "version": 1, "push_target": 1}
                    })
                    last_pushall = now

            if now - last_ping > KEEPALIVE * 0.7:
                mqtt_ping(sock)
                last_ping = now
        return 0
    except (OSError, ssl.SSLError, EOFError, RuntimeError, ValueError) as exc:
        log(f"session ended: {exc}")
        return RECONNECT_MIN
    finally:
        if sock is not None:
            try:
                sock.close()
            except OSError:
                pass


def main():
    signal.signal(signal.SIGTERM, handle_signal)
    signal.signal(signal.SIGINT, handle_signal)
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    lock_path = CACHE_DIR / "omarchy-bambu-print.lock"
    lock_fd = open(lock_path, "w")
    try:
        fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        log("another monitor is already running")
        return 0

    backoff = RECONNECT_MIN
    while running:
        candidates = list(discover())
        if not candidates:
            log("no Bambu Studio printer found yet; retrying")
            write_status({"connected": False, "updated_at": int(time.time()), "state": "NO_PRINTER"})
        for serial, ip, code in candidates:
            if not running:
                break
            session(serial, ip, code)
            # Only try other IPs briefly; the discovered one is almost always right.
            if len(candidates) > 1 and backoff <= RECONNECT_MIN:
                continue
            break
        if not running:
            break
        if candidates:
            mark_offline()
        time.sleep(backoff)
        backoff = min(RECONNECT_MAX, backoff * 2)
    return 0


if __name__ == "__main__":
    sys.exit(main())
