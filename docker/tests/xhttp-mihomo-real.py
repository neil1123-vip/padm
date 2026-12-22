#!/usr/bin/env python3
"""用固定版本 Mihomo 验证生产 XHTTP TLS 链接及原生 Clash Meta 输出。"""
import hashlib
import json
import os
from pathlib import Path
import re
import runpy
import subprocess


TESTS = Path(__file__).resolve().parent
PROJECT = TESTS.parents[1]
POSTS = runpy.run_path(str(TESTS / "xhttp-posts-real.py"))
TRANSFER = runpy.run_path(str(TESTS / "stream-integrity-real.py"))
BINARY = Path("/uri-client/mihomo")
SIZE = 1 << 20


def native_provider(runtime, home, spec):
    protocol = spec["core"]["protocols"][0]
    server, domain = protocol["server"], protocol["xhttp_front"]["domain"]
    port = protocol["public_port"]
    download_port = protocol["xhttp"].get("download_port")
    config = json.loads((runtime / "config/xray/config.json").read_text())
    inbound, = (item for item in config["inbounds"]
                if item.get("streamSettings", {}).get("network") == "xhttp")
    options = inbound["streamSettings"]["xhttpSettings"]
    if download_port is not None:
        # 构造原生客户端出口设置的输入，YAML 由实际订阅生成器写出。
        options["downloadSettings"] = {
            "address": server, "port": download_port, "network": "xhttp", "security": "tls",
            "tlsSettings": {"serverName": domain, "alpn": ["h2"], "fingerprint": "chrome"},
            "xhttpSettings": {"host": options["host"], "path": options["path"], "mode": "auto"},
        }
    (home / "32_VLESS_XHTTP_TLS_inbounds.json").write_text(json.dumps({"inbounds": [inbound]}))
    rendered = subprocess.run(
        ["bash", "-seu", "--", str(PROJECT), str(home), domain, str(port), protocol["uuid"], server],
        input=b"""
source "$1/shell/core/bootstrap.sh"
configPath=$2
export PADM_SUBSCRIBE_LOCAL_DIR="$2/native"
currentHost=$3
protocolLinkOutputQuiet=true
emitVlessXHTTPTlsSubscribeOutput "$4" fixture "$5" "$6" '' fixture
""", capture_output=True, timeout=15,
    )
    assert rendered.returncode == 0, f"原生 XHTTP 订阅生成失败，退出码 {rendered.returncode}"
    source = home / "provider.yaml"
    source.write_bytes(b"proxies:\n" + (home / "native/clashMeta/fixture").read_bytes())
    return source


def socket_bytes(pid, port):
    rows = subprocess.check_output(
        ["ss", "-HtinpO", "dst", "127.0.0.1", "dport", "=", f":{port}"], timeout=5, text=True)
    counters = {"sent": 0, "received": 0}
    for row in rows.splitlines():
        if f"pid={pid}," in row:
            for name, count in re.findall(r"\bbytes_(sent|received):(\d+)\b", row):
                counters[name] += int(count)
    return counters


def check_source(home, source, ca, origin, port, download_port=None, *, reject_ca=False):
    socks_port = POSTS["port"]()
    prefix = home / ("wrong-ca" if reject_ca else "client")
    env = dict(os.environ, SSL_CERT_FILE="/dev/null" if reject_ca else str(ca))
    process, log = POSTS["launch_mihomo_provider"](str(BINARY), source, socks_port, prefix, env=env)
    error = None
    try:
        POSTS["ready_mihomo"](process, socks_port)
        with TRANSFER["connect"](("127.0.0.1", socks_port), origin) as connection:
            if reject_ca:
                connection.settimeout(4)
                connection.sendall(b"untrusted-ca-must-not-echo")
                assert not connection.recv(1), "Mihomo 在 CA 未受信任时转发了代理业务"
            else:
                proof = TRANSFER["exchange"](connection, SIZE)
                up = socket_bytes(process.pid, port)
                down = socket_bytes(process.pid, download_port) if download_port else up
                assert up["sent"] >= SIZE and down["received"] >= SIZE, (port, up, download_port, down)
    except Exception as failure:
        error = failure
    finally:
        POSTS["stop"](process)
        log.close()
    if reject_ca:
        assert "certificate signed by unknown authority" in prefix.with_suffix(".log").read_text(), (
            f"{home.name} 未记录预期的 CA 拒绝")
        assert error is None or isinstance(error, (EOFError, OSError)) or str(error) == "SOCKS 拒绝", error
        return
    if error is not None:
        # 只输出诊断类别，Mihomo 原始日志可能包含订阅内容。
        raw_log = prefix.with_suffix(".log").read_text().lower()
        hints = [value for value in ("x509", "tls", "timeout", "unsupported", "parser", "provider", "eof")
                 if value in raw_log]
        raise AssertionError(f"{home.name} 传输失败，Mihomo 日志类别 {hints}，错误 {error}") from None
    print(f"docker-xhttp-mihomo-transfer source={home.name} proof={json.dumps(proof)} "
          f"upload_port={port} upload_tcp_bytes={up['sent']} "
          f"download_port={download_port or port} download_tcp_bytes={down['received']}", flush=True)


def check_mihomo(runtime, ca, uri, split_uri, origin):
    version = subprocess.check_output([str(BINARY), "-v"], timeout=5, text=True)
    assert version.startswith("Mihomo Meta v1.19.28 "), version
    image = json.loads(BINARY.with_name("image.json").read_text())
    assert image["binary_sha256"] == hashlib.sha256(BINARY.read_bytes()).hexdigest()
    for spec_name, link in (("spec", uri), ("spec-download", split_uri)):
        spec = json.loads((runtime / f"{spec_name}.json").read_text())
        protocol = spec["core"]["protocols"][0]
        port = protocol["public_port"]
        download_port = protocol["xhttp"].get("download_port")
        suffix = "-split" if download_port else ""
        raw_home = runtime / f"mihomo-uri{suffix}"
        yaml_home = runtime / f"mihomo-native-yaml{suffix}"
        for home in (raw_home, yaml_home):
            home.mkdir(mode=0o700)
        raw = raw_home / "uri.txt"
        # 仅补回订阅行的换行，provider 直接读取 HTTPS 返回的链接。
        raw.write_bytes(link.encode() + b"\n")
        native = native_provider(runtime, yaml_home, spec)
        for home, source in ((raw_home, raw), (yaml_home, native)):
            check_source(home, source, ca, origin, port, download_port)
            if download_port is None:
                check_source(home, source, ca, origin, port, reject_ca=True)
    print("docker-xhttp-mihomo-real-ok: version=1.19.28 raw-uri=verified native-yaml=verified "
          "tls-ca=verified untrusted-ca=refused split-port=verified", flush=True)
