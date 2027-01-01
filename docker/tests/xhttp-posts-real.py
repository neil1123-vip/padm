"""固定 Xray/Mihomo 的实际回显与离线 POST 观察自检。"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import runpy
import signal
import socket
import socketserver
import ssl
import subprocess
import sys
import threading
import time
import uuid
import urllib.parse
import xml.etree.ElementTree as ET


USER = "11111111-1111-4111-8111-111111111111"
PRIVATE = "dwdtCnMYpX08FsFyUbJmRd9ML4frwJkqsXf7pR25LCo"
PUBLIC = "hSDwCYkwp1R0i33ctD73Wg2_Og0mOBr066SpjqqbTmo"
SID = "6ba85179e30d4fc2"
observer = runpy.run_path(str(Path(__file__).with_name("xhttp-post-observe.py")))
transfer = runpy.run_path(str(Path(__file__).with_name("stream-integrity-real.py")))


def port():
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        return probe.getsockname()[1]


def stop(process):
    if process.poll() is None:
        process.terminate()
        try:
            process.wait(timeout=4)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait(timeout=4)


def launch(binary, config, prefix):
    prefix.with_suffix(".json").write_text(json.dumps(config, indent=2))
    log = prefix.with_suffix(".log").open("wb")
    process = subprocess.Popen([binary, "run", "-c", str(prefix.with_suffix(".json"))],
                               stdout=log, stderr=log,
                               env=dict(os.environ, XRAY_BUF_SPLICE="disable"))
    return process, log


def launch_mihomo(binary, config, prefix):
    stream = config["outbounds"][0]["streamSettings"]
    target = config["outbounds"][0]["settings"]
    security, xhttp = stream["realitySettings"], stream["xhttpSettings"]
    query = dict(encryption="none", security="reality", sni=security["serverName"],
                 fp=security["fingerprint"], pbk=security["publicKey"], sid=security["shortId"],
                 type="xhttp", path=xhttp["path"], host=xhttp["host"], mode=xhttp["mode"],
                 extra=json.dumps(xhttp["extra"], separators=(",", ":")))
    query["support-x25519mlkem768"] = "true"
    uri = ("vless://" + target["id"] + "@127.0.0.1:" + str(target["port"])
           + "?" + urllib.parse.urlencode(query) + "#observe")
    source = prefix.parent / "uri.txt"
    source.write_text(uri + "\n")
    return launch_mihomo_provider(binary, source, config["inbounds"][0]["port"], prefix)


def launch_mihomo_provider(binary, source, socks_port, prefix, *, env=None):
    projected = {
        "mode": "rule", "log-level": "debug", "ipv6": False,
        "proxy-providers": {"source": {"type": "file", "path": str(source),
            "health-check": {"enable": False}, "override": {"ip-version": "ipv4"}}},
        "proxy-groups": [{"name": "entry", "type": "select", "use": ["source"]}],
        "listeners": [{"name": "entry", "type": "socks", "listen": "127.0.0.1",
                       "port": socks_port, "proxy": "entry"}],
        "rules": ["MATCH,REJECT"]}
    prefix.with_suffix(".json").write_text(json.dumps(projected, indent=2))
    log = prefix.with_suffix(".log").open("wb")
    process = subprocess.Popen([binary, "-d", str(prefix.parent), "-f", str(prefix.with_suffix(".json"))],
                               stdout=log, stderr=log, env=env)
    return process, log


def ready(process, listen):
    deadline = time.monotonic() + 5
    while time.monotonic() < deadline:
        assert process.poll() is None, "Xray 启动失败"
        try:
            socket.create_connection(("127.0.0.1", listen), timeout=.1).close()
            return
        except OSError:
            time.sleep(.05)
    raise AssertionError("监听没有就绪")


def ready_mihomo(process, listen):
    ready(process, listen)
    # SOCKS 端口先于本地订阅加载就绪，等待节点进入代理组。
    time.sleep(.5)


def negative_checks(case, client_cancel=False, terminal_required=True):
    original = case / "decoded/tshark.pdml"
    report = json.loads((case / "case.json").read_text())
    lifecycle = json.loads((case / "lifecycle.json").read_text()) if client_cancel else None
    rejected = []

    def expect(name, mutate, cancel=client_cancel, strict=terminal_required):
        tree = ET.parse(original)
        mutate(tree)
        path = case / ("negative-" + name + ".pdml")
        tree.write(path)
        try:
            decoded = observer["parse"](path, report["mode"], report["path"], report["port"],
                                        client_cancel=cancel, terminal_required=strict, lifecycle=lifecycle)
            verify_business(decoded, report, report["destination"])
        except (AssertionError, ValueError):
            rejected.append(name)
        else:
            raise AssertionError("负控未拒绝：" + name)
        finally:
            path.unlink()

    def truncate(tree):
        item = observer["fields"](tree.getroot(), "frame.cap_len")[0]
        item.set("show", "1")

    def missing_end(tree):
        for item in observer["fields"](tree.getroot(), "http2.flags.end_stream"):
            item.set("show", "0")

    def response(tree):
        for item in observer["fields"](tree.getroot(), "http2.header"):
            if observer["one"](item, "http2.header.name") == ":status":
                observer["fields"](item, "http2.header.value")[0].set("show", "403")

    expect("truncated", truncate)
    if client_cancel:
        def must_reject(label, check, *args):
            try:
                check(*args)
            except AssertionError:
                rejected.append(label)
            else:
                raise AssertionError("负控未拒绝：" + label)

        # 即使本次抓包没有 FIN，也独立验证同一结束帧在两个方向的不同约束。
        tail = dict(frame_number=11, tcp_stream=0, http2_stream=1, direction="response",
                    type=0, end_stream=True, data_bytes=0)
        observer["check_client_fin"]([tail, dict(tail, type=8, end_stream=False)], 10, {(0, 1)})
        for label, change in (("foreign-connection-after-fin", dict(tcp_stream=1)),
                              ("foreign-stream-after-fin", dict(http2_stream=3)),
                              ("request-after-fin", dict(direction="request")),
                              ("body-after-fin", dict(data_bytes=1)),
                              ("unfinished-data-after-fin", dict(end_stream=False))):
            must_reject(label, observer["check_client_fin"], [dict(tail, **change)], 10, {(0, 1)})

        # 同一包内仍须先结束响应，随后才允许 POST 的 NO_ERROR。
        cancel = dict(frame_number=9, direction="request", http2_stream=3, time_epoch="3")
        no_error = dict(tail, type=3, end_stream=False, reset_error="0")
        check_post = observer["check_post_close"]
        check_post(no_error, tail, [cancel, tail, no_error], cancel)
        must_reject("early-no-error", check_post, no_error, tail, [cancel, no_error, tail], cancel)
        bad = dict(no_error, reset_error="2")
        must_reject("server-error", check_post, bad, tail, [cancel, tail, bad], cancel)

        times = dict(business_complete_epoch=1, socks_shutdown_epoch=2, client_exited_epoch=5,
                     server_stop_epoch=6, capture_stop_epoch=7)
        rst = dict(direction="request", frame_number=12, time_epoch="4", data_bytes=0)
        check_resets = observer["check_cancel_resets"]
        check_resets([rst], [rst], [cancel, tail], cancel, times)
        for label, change in (("early-reset", dict(time_epoch="1")),
                              ("reset-before-cancel", dict(frame_number=8)),
                              ("server-tcp-reset", dict(direction="response")),
                              ("reset-with-data", dict(data_bytes=1))):
            event = dict(rst, **change)
            must_reject(label, check_resets, [event], [event], [cancel, tail], cancel, times)

        def terminal(tree, change):
            matched = False
            for packet in tree.getroot().findall("packet"):
                if observer["one"](packet, "tcp.flags.fin") in ("1", "True"):
                    change(packet)
                    matched = True
            assert matched

        def remove_fin(packet):
            observer["fields"](packet, "tcp.flags.fin")[0].set("show", "False")

        def wrong_connection(packet):
            observer["fields"](packet, "tcp.stream")[0].set("show", "999")

        def wrong_direction(packet):
            left = observer["fields"](packet, "tcp.srcport")[0]
            right = observer["fields"](packet, "tcp.dstport")[0]
            left.set("show", str(report["port"]))
            right.set("show", "1")

        def server_fin(tree, position):
            root = tree.getroot()
            request = next(packet for packet in root.findall("packet")
                           if observer["one"](packet, "tcp.dstport") == str(report["port"]))
            early = ET.fromstring(ET.tostring(request))
            for protocol in list(early.findall("proto")):
                if protocol.get("name") == "http2":
                    early.remove(protocol)
            wrong_direction(early)
            for name, value in (("tcp.flags.syn", "False"), ("tcp.flags.fin", "True"),
                                ("tcp.flags.reset", "False"), ("tcp.flags.ack", "True"),
                                ("tcp.len", "0"), ("frame.cap_len", "54"), ("frame.len", "54")):
                observer["fields"](early, name)[0].set("show", value)
            if position in ("before-cancel", "after-cancel"):
                anchor = next(packet for packet in root.findall("packet")
                              if observer["fields"](packet, "http2.rst_stream.error"))
                root.insert(list(root).index(anchor) + int(position == "after-cancel"), early)
            else:
                anchor = next(packet for packet in root.findall("packet")
                              if packet.find("proto[@name='http2']") is not None)
                root.insert(list(root).index(anchor), early)
            for index, packet in enumerate(root.findall("packet"), 1):
                observer["fields"](packet, "frame.number")[0].set("show", str(index))

        def missing_syn(tree):
            for item in observer["fields"](tree.getroot(), "tcp.flags.syn"):
                item.set("show", "False")

        def conflicting_close(tree):
            for packet in tree.getroot().findall("packet"):
                if observer["one"](packet, "tcp.dstport") != str(report["port"]):
                    continue
                flags = [observer["fields"](packet, name)[0] for name in ("tcp.flags.fin", "tcp.flags.reset")]
                if any(flag.get("show") in ("1", "True") for flag in flags):
                    for flag in flags:
                        flag.set("show", "True")
                    return
            raise AssertionError("缺少可变异的客户端关闭报文")

        def missing_cancel(tree):
            for item in observer["fields"](tree.getroot(), "http2.rst_stream.error"):
                item.set("show", "0")

        def body(tree):
            item = observer["fields"](tree.getroot(), "http2.data.data")[0]
            raw = bytes.fromhex(item.get("value"))
            item.set("value", bytes([raw[0] ^ 1]).hex() + raw[1:].hex())

        if terminal_required:
            expect("missing-client-fin", lambda tree: terminal(tree, remove_fin))
            expect("foreign-connection-fin", lambda tree: terminal(tree, wrong_connection))
            expect("server-fin", lambda tree: terminal(tree, wrong_direction))
        expect("missing-client-syn", missing_syn)
        expect("conflicting-fin-reset", conflicting_close)
        expect("missing-client-cancel", missing_cancel)
        expect("business-corrupt", body)
        expect("server-first-fin", lambda tree: server_fin(tree, "before-http2"))
        expect("server-fin-before-cancel", lambda tree: server_fin(tree, "before-cancel"))
        # 合成正控仅验证取消后的响应关闭顺序，不作为线上 FIN 证据。
        tree = ET.parse(original)
        server_fin(tree, "after-cancel")
        path = case / "positive-server-fin-after-cancel.pdml"
        tree.write(path)
        try:
            decoded = observer["parse"](path, report["mode"], report["path"], report["port"],
                                        client_cancel=True, terminal_required=terminal_required, lifecycle=lifecycle)
            verify_business(decoded, report, report["destination"])
            if not decoded["termination"]["client_fin"]:
                expect("reset-is-not-fin", lambda tree: None, strict=True)

                def change_reset(tree, change):
                    packet = next(item for item in tree.getroot().findall("packet")
                                  if observer["one"](item, "tcp.flags.reset") in ("1", "True"))
                    change(packet)

                def early_reset(packet):
                    observer["fields"](packet, "frame.time_epoch")[0].set(
                        "show", str(lifecycle["business_complete_epoch"]))

                expect("server-reset", lambda tree: change_reset(tree, wrong_direction))
                expect("reset-before-shutdown", lambda tree: change_reset(tree, early_reset))
        finally:
            path.unlink()
        expect("strict-end-stream", lambda tree: None, cancel=False)
    elif not client_cancel:
        expect("missing-end-stream", missing_end)
    expect("non-200", response)
    if report["mode"] == "packet-up":
        def sequence(tree):
            changed = 0
            for item in observer["fields"](tree.getroot(), "http2.header"):
                if observer["one"](item, "http2.header.name") == ":path":
                    value = observer["fields"](item, "http2.header.value")[0]
                    if value.get("show", "").rstrip("/").endswith("/1"):
                        value.set("show", value.get("show")[:-1] + "0")
                        changed += 1
            assert changed
        expect("duplicate-sequence", sequence)
    elif not client_cancel:
        def corrupt_body(tree):
            # tshark 可逐帧交付正文，也可在结束帧挂载重组正文。优先破坏后者。
            frames = observer["fields"](tree.getroot(), "http2.stream")
            merged = [frame for frame in frames if observer["fields"](frame, "http2.body.reassembled.length")]
            value = next(data for frame in (merged or frames)
                         for data in observer["fields"](frame, "http2.data.data") if data.get("value"))
            raw = bytearray.fromhex(value.get("value"))
            raw[-1] ^= 1
            value.set("value", raw.hex())
        expect("http2-body-corrupt", corrupt_body)
    return rejected


def verify_business(observed, proof, destination):
    posts = [row for row in observed["requests"] if row["method"] == "POST"]
    if observed["mode"] == "packet-up":
        posts.sort(key=lambda row: row["seq"])
    upstream = b"".join(bytes.fromhex(frame["data_hex"])
                        for row in posts for frame in row["request_data"])
    expected = (b"\x00" + uuid.UUID(USER).bytes + b"\x00\x01"
                + destination[1].to_bytes(2, "big") + b"\x01" + socket.inet_aton(destination[0]))
    assert upstream[:len(expected)] == expected, "真实 POST 的 VLESS 身份或目标不匹配"
    upload = upstream[len(expected):]
    assert len(upload) == proof["upload_bytes"], "真实 POST 的业务长度不匹配"
    assert hashlib.sha256(upload).hexdigest() == proof["sha256"], "真实 POST 的业务摘要不匹配"
    downloads = [row for row in observed["requests"] if row["method"] == "GET"]
    assert len(downloads) == 1
    downstream = b"".join(bytes.fromhex(frame["data_hex"])
                          for frame in downloads[0]["response_data"])
    assert downstream[:2] == b"\x00\x00", "VLESS 下行响应头不匹配"
    assert downstream[2:] == upload, "真实 HTTP/2 下行与上传字节不一致"


def negative_inputs(case, port):
    rejected = []
    pcap, keylog = case / "capture.pcap", case / "master.keys"
    for name in ("empty-pcap", "truncated-pcap", "missing-keylog"):
        artifact = case / ("negative-" + name)
        artifact.write_bytes(pcap.read_bytes()[:-1] if name == "truncated-pcap" else b"")
        try:
            observer["observe"](artifact if name != "missing-keylog" else pcap,
                                artifact if name == "missing-keylog" else keylog,
                                port, "packet-up", "/observe/", case / name)
        except AssertionError:
            rejected.append(name)
        else:
            raise AssertionError("真实输入负控未拒绝：" + name)
        finally:
            artifact.unlink()
    return rejected


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--xray", required=True)
    parser.add_argument("--mihomo")
    parser.add_argument("--out", type=Path, required=True)
    arguments = parser.parse_args()
    output = arguments.out
    output.mkdir(parents=True, exist_ok=True)
    output.chmod(0o700)
    os.umask(0o077)
    started = time.monotonic()
    version = subprocess.check_output([arguments.xray, "version"]).decode()
    rule_key = "finalRules" if version.startswith("Xray 26.11.9 ") else "firewall"
    mihomo_version = None
    if arguments.mihomo:
        mihomo_version = subprocess.check_output([arguments.mihomo, "-v"]).decode()
        assert mihomo_version.startswith("Mihomo Meta v1.19.31 ")
    cert, key = output / "target.crt", output / "target.key"
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
                    "-days", "1", "-subj", "/CN=observe.padm.test",
                    "-addext", "subjectAltName=DNS:observe.padm.test",
                    "-keyout", str(key), "-out", str(cert)], check=True,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_3
    context.set_alpn_protocols(["h2"])
    context.load_cert_chain(cert, key)

    class Target(socketserver.BaseRequestHandler):
        def handle(self):
            try:
                with context.wrap_socket(self.request, server_side=True) as connection:
                    connection.settimeout(2)
                    connection.recv(1)
            except (OSError, ssl.SSLError):
                pass

    echo = socketserver.ThreadingTCPServer(("127.0.0.1", 0), transfer["Echo"])
    target = socketserver.ThreadingTCPServer(("127.0.0.1", 0), Target)
    for server in (echo, target):
        server.daemon_threads = True
        threading.Thread(target=server.serve_forever, daemon=True).start()
    proofs = []
    try:
        for client_kind, security in ([("xray", "reality"), ("xray", "tls")] +
                                      ([("mihomo", "reality")] if arguments.mihomo else [])):
            for mode in ("packet-up", "stream-up"):
                case = output / (("" if client_kind == "xray" else "mihomo-") + security + "-" + mode)
                case.mkdir(mode=0o700)
                public, socks = port(), port()
                path = "/observe/"
                keylog, pcap = case / "master.keys", case / "capture.pcap"
                client_cancel = client_kind == "mihomo" and mode == "stream-up"
                settings = {"alpn": ["h2"], "certificates": [{
                    "certificateFile": str(cert), "keyFile": str(key)}]} if security == "tls" else {
                    "dest": "127.0.0.1:" + str(target.server_address[1]),
                    "serverNames": ["observe.padm.test"], "privateKey": PRIVATE, "shortIds": [SID]}
                if client_kind == "mihomo":
                    settings["masterKeyLog"] = str(keylog)
                server_config = {"log": {"loglevel": "debug"}, "inbounds": [{
                    "listen": "127.0.0.1", "port": public, "protocol": "vless",
                    "settings": {"clients": [{"id": USER}], "decryption": "none"},
                    "streamSettings": {"network": "xhttp", "security": security,
                        security + "Settings": settings,
                        "xhttpSettings": {"path": path, "mode": "auto",
                                          "scMaxEachPostBytes": 16384, "scStreamUpServerSecs": 1}}}],
                    "outbounds": [{"protocol": "freedom", "settings": {rule_key: [{
                        "action": "allow", "network": "tcp", "ip": ["127.0.0.1/32"],
                        "port": str(echo.server_address[1])}]}}]}
                client_settings = {"serverName": "observe.padm.test", "masterKeyLog": str(keylog)}
                if security == "tls":
                    client_settings.update(alpn=["h2"], pinnedPeerCertSha256=hashlib.sha256(
                        ssl.PEM_cert_to_DER_cert(cert.read_text())).hexdigest())
                else:
                    client_settings.update(fingerprint="chrome", publicKey=PUBLIC, shortId=SID)
                client_config = {"log": {"loglevel": "debug"}, "inbounds": [{
                    "listen": "127.0.0.1", "port": socks, "protocol": "socks",
                    "settings": {"auth": "noauth", "udp": False}}], "outbounds": [{
                    "protocol": "vless", "settings": {"address": "127.0.0.1",
                    "port": public, "id": USER, "encryption": "none"},
                    "streamSettings": {"network": "xhttp", "security": security,
                    security + "Settings": client_settings, "xhttpSettings": {
                        "host": "observe.padm.test", "path": path, "mode": mode,
                        "extra": {"scMaxEachPostBytes": 16384}}}}]}
                processes = []
                lifecycle = {}
                capture = None
                capture_log = (case / "tcpdump.log").open("wb")
                try:
                    server, log = launch(arguments.xray, server_config, case / "server")
                    processes.append((server, log))
                    ready(server, public)
                    capture = subprocess.Popen(["tcpdump", "-i", "lo", "-U", "-B", "16384", "-s", "0",
                        "-w", str(pcap), "tcp", "port", str(public)],
                        stdout=capture_log, stderr=capture_log)
                    time.sleep(2)
                    assert capture.poll() is None
                    client, log = (launch_mihomo(arguments.mihomo, client_config, case / "client")
                                   if client_kind == "mihomo" else
                                   launch(arguments.xray, client_config, case / "client"))
                    processes.append((client, log))
                    (ready_mihomo if client_kind == "mihomo" else ready)(client, socks)
                    with transfer["connect"](("127.0.0.1", socks), echo.server_address) as connection:
                        proof = transfer["exchange"](connection, 1048576)
                        lifecycle["business_complete_epoch"] = time.time()
                        if client_cancel:
                            # 等服务端首次定时写入，确保响应头到达后再验证主动取消。
                            time.sleep(1.2)
                        lifecycle["socks_shutdown_epoch"] = time.time()
                        connection.shutdown(socket.SHUT_WR)
                        connection.settimeout(5)
                        assert connection.recv(1) == b"", "回显结束后有额外字节"
                    lifecycle["socks_eof_epoch"] = time.time()
                    time.sleep(.3)
                finally:
                    for process, log in reversed(processes):
                        if client_cancel and process is server:
                            lifecycle["server_alive"] = server.poll() is None
                            lifecycle["server_stop_epoch"] = time.time()
                        if client_cancel and process is client:
                            lifecycle["client_alive"] = client.poll() is None
                            lifecycle["client_stop_requested_epoch"] = time.time()
                        stop(process)
                        if client_cancel and process is client:
                            lifecycle["client_exited_epoch"] = time.time()
                        log.close()
                    if capture is not None:
                        # 等待末尾 FIN 对应的内核抓包缓冲区交付，避免刚到超时边界就停止。
                        time.sleep(2 if client_cancel else 1)
                        lifecycle["capture_stop_epoch"] = time.time()
                        capture.send_signal(signal.SIGINT)
                        capture.wait(timeout=5)
                    capture_log.close()
                    (case / "lifecycle.json").write_text(json.dumps(lifecycle, indent=2))
                if client_cancel:
                    assert lifecycle["client_alive"], "客户端在请求停止前已退出"
                    assert lifecycle["server_alive"], "客户端关闭期间服务端已退出"
                assert re.search(r"^0 packets dropped by kernel$", (case / "tcpdump.log").read_text(),
                                 re.M), "抓包丢包"
                binding = {"security": security, "mode": mode, "port": public, "path": path,
                           "client_kind": client_kind, "native_uri_import": client_kind == "mihomo",
                           "client_sha256": observer["sha"](arguments.mihomo if client_kind == "mihomo"
                                                            else arguments.xray),
                           "client_version": mihomo_version if client_kind == "mihomo" else version,
                           "keylog_source": "server" if client_kind == "mihomo" else "client",
                           "destination": list(echo.server_address),
                           "xray_sha256": observer["sha"](arguments.xray), "xray_version": version,
                           "client_config_sha256": observer["sha"](case / "client.json"),
                           "server_config_sha256": observer["sha"](case / "server.json"), **proof}
                binding["lifecycle_sha256"] = observer["sha"](case / "lifecycle.json")
                (case / "case.json").write_text(json.dumps(binding, indent=2))
                # 本机取消例按实际 TCP 事件报告，不能将主动取消后的复位当作 FIN。
                observed = observer["observe"](
                    pcap, keylog, public, mode, path, case / "decoded",
                    client_cancel=client_cancel, terminal_required=not client_cancel, lifecycle=lifecycle)
                verify_business(observed, proof, echo.server_address)
                if client_cancel:
                    termination = observed["termination"]
                    fin = termination["client_fin"]
                    print("mihomo-cancel", termination["evidence"], "tcp-reset-frames",
                          [r["frame_number"] for r in termination["tcp_resets"]], "post-no-error",
                          [r["frame_number"] for r in termination["server_resets"]], flush=True)
                    if fin:
                        later = [(row["frame_number"], row["direction"], row["type"], row["data_bytes"])
                                 for row in observed["frames"] if row["frame_number"] > fin["frame_number"]]
                        print(f'client-fin={fin["frame_number"]} subsequent-h2={later}', flush=True)
                    assert lifecycle["socks_shutdown_epoch"] <= lifecycle["socks_eof_epoch"] <= lifecycle[
                        "client_stop_requested_epoch"] <= lifecycle["client_exited_epoch"] < lifecycle["server_stop_epoch"], (
                            "客户端停止不在业务完成与服务端停止之间")
                if mode == "packet-up":
                    assert observed["post_count"] > 1
                else:
                    assert max(row["body_bytes"] for row in observed["requests"]) > 16384
                # 变异测试不得将传输错误或缺失 CANCEL 误判为成功。
                rejected = negative_checks(case, client_cancel, terminal_required=not client_cancel)
                if security == "reality" and mode == "packet-up":
                    rejected.extend(negative_inputs(case, public))
                proofs.append({"case": case.name, "post_count": observed["post_count"],
                               "post_body_bytes": observed["post_body_bytes"],
                               "termination_policy": (observed["termination"]["evidence"] if client_cancel
                                                      else observed["termination_policy"]),
                               "tcp_connections": observed["tcp_connections"], "negative_checks": rejected})
                print(json.dumps(proofs[-1]), flush=True)
        result = {"passed": True, "xray_version": version,
                  "mihomo_version": mihomo_version,
                  "xray_sha256": observer["sha"](arguments.xray), "cases": proofs,
                  "elapsed_seconds": round(time.monotonic() - started, 3)}
        (output / "selfcheck.json").write_text(json.dumps(result, indent=2))
        print(json.dumps(result), flush=True)
    except BaseException:
        for logfile in sorted(case.glob("*.log")):
            print(f"{logfile.name}:\n{logfile.read_text()[-2000:]}", file=sys.stderr)
        raise
    finally:
        for server in (echo, target):
            server.shutdown()
            server.server_close()


if __name__ == "__main__":
    main()
