"""隔离链路上比较 XHTTP 客户端预设，供真实回归夹具调用。"""
from concurrent.futures import ThreadPoolExecutor
import errno
import hashlib
import http.client
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import ipaddress
import math
import os
from pathlib import Path
import random
import runpy
import socket
from statistics import median
import threading
import time


transfer = runpy.run_path(str(Path(__file__).with_name("stream-integrity-real.py")))
connect = transfer["connect"]
BLOCK_BYTES = 64 * 1024
TRANSFER_BYTES = 8 * 1024 * 1024
SAMPLED_DOWNLOAD_BYTES = 32 * 1024 * 1024
DOWNLOAD_ROUNDS = 5
PAGE = b"<!doctype html><title>PADM XHTTP benchmark</title>\n"
PAYLOAD = memoryview(random.Random(0).randbytes(TRANSFER_BYTES))
TRANSFER_SHA256 = hashlib.sha256(PAYLOAD).digest()
IDLE_REQUESTS = 20
UPLOAD_REQUESTS = 16
SAMPLE_INTERVAL = 0.05


class BenchOrigin(BaseHTTPRequestHandler):
    def setup(self):
        self.request.settimeout(10)
        super().setup()

    def log_message(self, *_):
        pass

    def respond(self, body):
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        for offset in range(0, len(body), BLOCK_BYTES):
            self.wfile.write(body[offset:offset + BLOCK_BYTES])

    def do_GET(self):
        if self.path == "/download":
            self.respond(self.server.download_payload)
        elif self.path == "/":
            self.respond(PAGE)
        else:
            self.send_error(404)

    def do_POST(self):
        if self.path != "/upload" or self.headers.get("Content-Length") != str(TRANSFER_BYTES):
            self.send_error(400)
            return
        digest = hashlib.sha256()
        remaining = TRANSFER_BYTES
        while remaining:
            chunk = self.rfile.read(min(remaining, BLOCK_BYTES))
            if not chunk:
                self.send_error(400)
                return
            digest.update(chunk)
            remaining -= len(chunk)
            self.server.upload_started.set()
        self.server.upload_finished.set()
        if digest.digest() == TRANSFER_SHA256:
            self.respond(PAGE)
        else:
            self.send_error(400)


def latency(values):
    ordered = sorted(values)
    return {
        "samples": len(ordered),
        **{f"p{p}": round(ordered[math.ceil(len(ordered) * p / 100) - 1], 3) if ordered else None
           for p in (50, 95)},
    }


def cpu_seconds(process):
    # 进程名可含空格和括号，最后一个右括号之后从 stat 的第 3 列开始。
    fields = (process / "stat").read_text().rsplit(")", 1)[1].split()
    return (int(fields[11]) + int(fields[12])) / os.sysconf("SC_CLK_TCK")


def rss_kib(process):
    for row in (process / "status").read_text().splitlines():
        if row.startswith("VmRSS:"):
            return int(row.split()[1])
    raise ValueError("缺少 VmRSS")


def tcp_connections(process, port):
    sockets = set()
    for fd in (process / "fd").iterdir():
        try:
            link = os.readlink(fd)
        except FileNotFoundError:
            continue
        if link.startswith("socket:["):
            sockets.add(link[8:-1])
    connected = set()
    for table in ("tcp", "tcp6"):
        try:
            rows = (process / "net" / table).read_text().splitlines()[1:]
        except FileNotFoundError:
            if table == "tcp6":
                continue
            raise
        for row in rows:
            fields = row.split()
            if fields[3] == "01" and fields[9] in sockets and int(fields[2].rsplit(":", 1)[1], 16) == port:
                connected.add(fields[9])
    return len(connected)


def continuous(socks, origin):
    # 复用已有回显校验，单连接中途停发 20 秒。单独计数，不掺入 HTTP 请求失败率。
    started = time.monotonic()
    result = {"completed": 0, "error": None, "reset": False}
    try:
        with connect(socks, origin) as connection:
            for index in range(12):
                if index == 6:
                    time.sleep(20)
                transfer["exchange"](connection, 256 * 1024)
                result["completed"] += 1
    except (AssertionError, OSError, EOFError) as error:
        result.update(error=f"{type(error).__name__}: {error}", reset=isinstance(error, ConnectionResetError))
    result["seconds"] = round(time.monotonic() - started, 3)
    return result


def measure(socks, bind, client_pid, server_pid, port, *, sampled=False):
    address = ipaddress.IPv4Address(bind[0])
    assert socks[0] == "127.0.0.1" and (address.is_loopback or any(
        address in ipaddress.IPv4Network(cidr) for cidr in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")
    ))
    assert all(type(pid) is int and pid > 0 for pid in (client_pid, server_pid)) and 0 < port <= 65535
    with ThreadingHTTPServer(bind, BenchOrigin) as origin:
        origin.download_payload = memoryview(random.Random(0).randbytes(SAMPLED_DOWNLOAD_BYTES)) if sampled else PAYLOAD
        origin.download_sha256 = hashlib.sha256(origin.download_payload).digest() if sampled else TRANSFER_SHA256
        origin.upload_started = threading.Event()
        origin.upload_finished = threading.Event()
        service = threading.Thread(target=origin.serve_forever, kwargs={"poll_interval": SAMPLE_INTERVAL}, daemon=True)
        service.start()
        try:
            return run_workload(socks, origin, Path(f"/proc/{client_pid}"), Path(f"/proc/{server_pid}"), port, sampled)
        finally:
            origin.shutdown()
            service.join()


def run_workload(socks, origin, client, server, port, sampled):
    outcomes = []
    download_bytes = len(origin.download_payload)
    metric_errors = {}
    peaks = {"client_rss": None, "server_rss": None, "client_tcp": None}
    stop_sampling = threading.Event()

    def get_metric(key, read):
        if key in metric_errors:
            return None
        try:
            return read()
        except (OSError, ValueError, IndexError) as error:
            metric_errors[key] = str(error)
            return None

    def sample():
        readers = {"client_rss": lambda: rss_kib(client), "server_rss": lambda: rss_kib(server),
                   "client_tcp": lambda: tcp_connections(client, port)}
        while not stop_sampling.is_set():
            for key, read in readers.items():
                value = get_metric(key, read)
                if value is not None:
                    peaks[key] = value if peaks[key] is None else max(value, peaks[key])
            stop_sampling.wait(SAMPLE_INTERVAL)

    def request(method, path, phase):
        started = time.monotonic()
        try:
            with connect(socks, origin.server_address) as connection:
                def set_deadline():
                    remaining = started + 30 - time.monotonic()
                    if remaining <= 0:
                        raise TimeoutError("HTTP 请求超过 30 秒")
                    connection.settimeout(min(remaining, 10))

                set_deadline()
                length = f"Content-Length: {TRANSFER_BYTES}\r\n" if method == "POST" else ""
                connection.sendall(f"{method} {path} HTTP/1.1\r\nHost: benchmark.padm.test\r\n"
                                   f"Connection: close\r\n{length}\r\n".encode("ascii"))
                if method == "POST":
                    # 限定负载并维持上传窗口，以便小网页请求与上传重叠。
                    for offset in range(0, TRANSFER_BYTES, BLOCK_BYTES):
                        set_deadline()
                        connection.sendall(PAYLOAD[offset:offset + BLOCK_BYTES])
                        time.sleep(0.01)
                set_deadline()
                assert connection.recv(1, socket.MSG_PEEK), "HTTP 响应在首字节前结束"
                first_byte = time.monotonic()
                with http.client.HTTPResponse(connection) as response:
                    response.begin()
                    assert response.status == 200, f"HTTP 状态 {response.status}"
                    if path == "/download":
                        assert response.length == download_bytes, "下载响应长度错误"
                        digest = hashlib.sha256()
                        while response.length:
                            set_deadline()
                            chunk = response.read1(BLOCK_BYTES)
                            assert chunk, "下载响应提前结束"
                            digest.update(chunk)
                        assert digest.digest() == origin.download_sha256, "下载响应内容错误"
                    else:
                        assert response.length == len(PAGE) and response.read() == PAGE, "网页响应内容错误"
            outcomes.append((phase, None, False))
            return (first_byte - started) * 1000
        except (AssertionError, OSError, EOFError, http.client.HTTPException) as error:
            reset = isinstance(error, ConnectionResetError) or getattr(error, "errno", None) == errno.ECONNRESET
            outcomes.append((phase, f"{type(error).__name__}: {error}", reset))
            return None

    def download_rate(pool, streams):
        started = None

        def all_ready():
            nonlocal started
            started = time.monotonic()

        concurrent = threading.Barrier(streams, action=all_ready)

        def download():
            concurrent.wait(timeout=5)
            return request("GET", "/download", f"download_{streams}")

        results = list(pool.map(lambda _: download(), range(streams))) if streams > 1 else [download()]
        seconds = time.monotonic() - started
        return {
            "mbps": None if None in results else round(streams * download_bytes * 8 / seconds / 1e6, 3),
            "seconds": round(seconds, 6),
            "ttfb_ms": results,
        }

    if sampled:
        request("GET", "/download", "warmup")
    initial_cpu = {key: get_metric(key, lambda proc=proc: cpu_seconds(proc))
                   for key, proc in (("client_cpu", client), ("server_cpu", server))}
    started = time.monotonic()
    sampler = threading.Thread(target=sample, daemon=True)
    sampler.start()
    try:
        with ThreadPoolExecutor(max_workers=4) as pool:
            idle = [request("GET", "/", "idle") for _ in range(IDLE_REQUESTS)]
            single, four = [], []
            for _ in range(DOWNLOAD_ROUNDS if sampled else 1):
                single.append(download_rate(pool, 1))
                four.append(download_rate(pool, 4))
            upload = pool.submit(request, "POST", "/upload", "upload")
            loaded = []
            if origin.upload_started.wait(10):
                for _ in range(UPLOAD_REQUESTS):
                    if origin.upload_finished.is_set():
                        break
                    result = request("GET", "/", "upload_page")
                    if result is not None:
                        loaded.append(result)
                    time.sleep(0.02)
            upload_ok = upload.result() is not None
    finally:
        stop_sampling.set()
        sampler.join()
    elapsed = time.monotonic() - started
    process_metrics = {}
    for key, proc in (("client", client), ("server", server)):
        before = initial_cpu[f"{key}_cpu"]
        after = get_metric(f"{key}_cpu", lambda: cpu_seconds(proc))
        cpu = after - before if before is not None and after is not None else None
        process_metrics[key] = {"cpu_seconds": round(cpu, 3) if cpu is not None else None,
                                "cpu_percent_of_one_core": round(cpu * 100 / elapsed, 3) if cpu is not None else None,
                                "rss_peak_kib": None if f"{key}_rss" in metric_errors else peaks[f"{key}_rss"]}
    errors = [{"phase": phase, "error": error, "reset": reset}
              for phase, error, reset in outcomes if error is not None]
    resets = sum(error["reset"] for error in errors)
    idle = [value for value in idle if value is not None]

    def median_rate(downloads):
        rates = [item["mbps"] for item in downloads]
        return None if None in rates else round(median(rates), 3)

    return {
        "idle_ttfb_ms": latency(idle),
        "upload_ttfb_ms": latency(loaded),
        "download_single_mbps": median_rate(single),
        "download_four_mbps": median_rate(four),
        **({"download_samples": {
            "bytes_per_stream": download_bytes, "single": single, "four": four,
        }, "idle_ttfb_samples_ms": idle, "upload_ttfb_samples_ms": loaded} if sampled else {}),
        "upload": {"verified": upload_ok, "bytes": TRANSFER_BYTES if upload_ok else None},
        "failures": {"attempted": len(outcomes), "failed": len(errors), "reset": resets,
                     "failure_rate": round(len(errors) / len(outcomes), 5),
                     "reset_rate": round(resets / len(outcomes), 5), "errors": errors},
        **process_metrics,
        "client_tcp_peak": None if "client_tcp" in metric_errors else peaks["client_tcp"],
        "sample_interval_ms": SAMPLE_INTERVAL * 1000,
        "metric_errors": metric_errors,
    }
