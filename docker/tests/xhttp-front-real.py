#!/usr/bin/env python3
"""在隔离 Docker daemon 中验证受管 XHTTP TLS 前置和站点、订阅共存。"""
from contextlib import contextmanager, suppress
import json
import os
from pathlib import Path
import runpy
import shutil
import signal
import socket
import socketserver
import ssl
import subprocess
import sys
import tempfile
import threading
from urllib.parse import parse_qsl, urlsplit

from h2.connection import H2Connection
from h2.events import DataReceived, ResponseReceived, StreamEnded, StreamReset


SCRIPT = Path(__file__).resolve()
PROJECT = SCRIPT.parents[2]
helpers = runpy.run_path(str(SCRIPT.with_name("http-relay-published-real.py")))
command, stop, wait_ready = (helpers[name] for name in ("command", "stop", "wait_ready"))
transfer = runpy.run_path(str(SCRIPT.with_name("stream-integrity-real.py")))
xray_test = runpy.run_path(str(SCRIPT.with_name("xhttp-headers-real.py")))
DOMAIN = "ws.example.com"
ROUTE = "/padm-xhttp-front"
PORT = 35468
DOWNLOAD_PORT = 35469
ECHO_PORT, HTTP_PORT = 35580, 35581
TOKEN = "fixture_main_0123456789abcdef"
DOWNLOAD_TOKEN = "fixture_download_0123456789abcdef"
IDENTITY = "11111111-1111-4111-8111-111111111111"
SITE = b"<!doctype html><title>PADM XHTTP TLS test</title>\n"


def cli_links(runtime, benchmark):
    # 只隔离 CLI 的宿主操作。用真实编辑和链接命令生成原文，后续经独立 Nginx 部署提供订阅。
    command(["bash", "-seu", "--", str(SCRIPT.with_name("reality.sh")), str(runtime),
             "benchmark" if benchmark else "compatibility"], timeout=180, content=b"""
export PADM_DOCKER_TEST_FIXTURE_ONLY=1
source "$1"
root=$2
jq --arg identity "$CONFIGURE_IDENTITY" --arg manifest "$CONFIGURE_MANIFEST_SHA" \
    --slurpfile release "$CONFIGURE_MANIFEST" '
  .release = {version:"3.1.8",manifest_sha256:$manifest,signature_identity:$identity} |
  .images = ($release[0].images | with_entries(.value = .value.reference)) |
  .site = {mode:"default"}
' "$root/spec.json" >"$TEST_ROOT/cli.json"
chmod 600 "$TEST_ROOT/cli.json"
newState cli "$TEST_ROOT/cli.json"
: >"$FAKE_REALITY_FAIL_MARKER"
edit() {
    bash -u "$CLI" edit "$@" --manifest "$CONFIGURE_MANIFEST" --bundle "$CONFIGURE_BUNDLE" \
        --control-bundle "$CONFIGURE_CONTROL" --confirm PADM-DOCKER-EDIT </dev/null >/dev/null
}
links() {
    bash -u "$CLI" protocol links entry-xhttp-front </dev/null >"$root/cli-$1"
    cmp "$root/cli-$1" "$PADM_DOCKER_INSTALL_DIR/data/subscription/$(jq -r .subscription.token "$root/spec.json")"
}
links kernel
if [[ "$3" == benchmark ]]; then
    for preset in daily compatible stream single; do
        edit --xhttp-preset entry-xhttp-front "$preset"
        links "$preset"
    done
else
    edit --xhttp-download entry-xhttp-front "$(jq -r .port_aliases[0].public_port "$root/spec.json")"
    links download
fi
""")
    for name, token in (("kernel", TOKEN), ("download", DOWNLOAD_TOKEN)):
        if name == "download" and benchmark:
            continue
        assert (runtime / f"cli-{name}").read_bytes() == (runtime / "data/subscription" / token).read_bytes()


def render(runtime, images, benchmark):
    tls = runtime / "secrets/tls"
    key, certificate = (tls / (DOMAIN + ext) for ext in (".key", ".crt"))
    ca = runtime / "ca.crt"
    command(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
             "-subj", "/CN=padm-xhttp-front-fixture",
             "-addext", "basicConstraints=critical,CA:TRUE", "-addext", "keyUsage=critical,keyCertSign",
             "-keyout", str(runtime / "ca.key"), "-out", str(ca)])
    command(["openssl", "req", "-new", "-newkey", "rsa:2048", "-nodes", "-subj", f"/CN={DOMAIN}",
             "-keyout", str(key), "-out", str(runtime / "site.csr")])
    extensions = runtime / "extensions"
    extensions.write_text(f"subjectAltName=DNS:{DOMAIN}\nextendedKeyUsage=serverAuth\n")
    command(["openssl", "x509", "-req", "-in", str(runtime / "site.csr"), "-days", "1", "-set_serial", "1",
             "-CA", str(ca), "-CAkey", str(runtime / "ca.key"), "-extfile", str(extensions),
             "-out", str(certificate)])
    command(["openssl", "verify", "-CAfile", str(ca), "-verify_hostname", DOMAIN, str(certificate)])
    dummy = {name: f"ghcr.io/example/padm-{name}:test@sha256:" + "a" * 64
             for name in ("xray", "sing-box", "nginx", "ops", "net")}
    spec = {"schema_version": 3,
            "release": {"version": "3.9.9", "manifest_sha256": "a" * 64, "signature_identity": "local-test-only"},
            "core": {"type": "xray", "secondary_type": None, "protocols": [{
                "id": 32, "core": "xray", "listener_id": "entry-xhttp-front", "name": "xhttp-front",
                "uuid": IDENTITY, "server": "127.0.0.1", "public_port": PORT, "address_families": ["ipv4"],
                "xhttp_front": {"domain": DOMAIN, "backend_port": 31297, "tls_port": 8443},
                "xhttp": {"path": ROUTE + "/", "host": DOMAIN, "mode": "auto"}}]},
            "port_aliases": [{"listener_id": "entry-xhttp-front", "public_port": DOWNLOAD_PORT}],
            "tls": {"domain": DOMAIN}, "site": {"mode": "static"},
            "subscription": {"enabled": True, "token": TOKEN},
            "cdn_entries": [{"listener_id": "entry-xhttp-front", "addresses": ["127.0.0.1"]}],
            "images": dummy, "host_integrations": []}
    spec_path = runtime / "spec.json"
    spec_path.write_text(json.dumps(spec))
    spec_path.chmod(0o600)
    download_spec_path = runtime / "spec-download.json"
    spec["core"]["protocols"][0]["xhttp"]["download_port"] = DOWNLOAD_PORT
    spec["subscription"]["token"] = DOWNLOAD_TOKEN
    download_spec_path.write_text(json.dumps(spec))
    download_spec_path.chmod(0o600)
    command(["bash", "-seu", "--", str(PROJECT / "install-docker.sh"), str(runtime), TOKEN, DOWNLOAD_TOKEN],
            content=b"""
source "$1"
root=$2
dockerConfigureSpecValidate "${root}/spec.json"
dockerGenerateXrayConfig "${root}/spec.json" "${root}/config/xray/config.json"
dockerGenerateNginxConfig "${root}/spec.json" "${root}/config/nginx/default.conf"
dockerGenerateCompose "${root}/spec.json" "${root}/compose.json"
dockerGenerateSubscription "${root}/spec.json" "${root}/data/subscription/$3"
dockerConfigureSpecValidate "${root}/spec-download.json"
dockerGenerateSubscription "${root}/spec-download.json" "${root}/data/subscription/$4"
""")
    cli_links(runtime, benchmark)
    (runtime / "data/static/index.html").write_bytes(SITE)
    docker_config = json.loads((runtime / "compose.json").read_text())
    assert docker_config["services"]["nginx"]["ports"] == [
        f"0.0.0.0:{PORT}:8443/tcp", f"0.0.0.0:{DOWNLOAD_PORT}:8443/tcp"]
    assert not docker_config["services"]["xray"]["ports"], "Xray 后端不应发布宿主端口"
    env = [f"PADM_DOCKER_ROOT={runtime}", f"PADM_NET_ROOT={runtime}"] + [
        f"PADM_{name.upper()}_IMAGE={image['reference']}" for name, image in images.items()]
    (runtime / "images.env").write_text("\n".join(env) + "\n")
    for path in (runtime / "config", runtime / "data", runtime / "logs", runtime / "secrets"):
        for item in (path, *path.rglob("*")):
            os.chown(item, 10001, 10001)
            item.chmod(0o750 if item.is_dir() else 0o640)
    return ca


def get_h2(ca, path, *, server_name=DOMAIN, authority=DOMAIN):
    context = ssl.create_default_context(cafile=str(ca))
    context.set_alpn_protocols(["h2"])
    with socket.create_connection(("127.0.0.1", PORT), timeout=5) as raw:
        with context.wrap_socket(raw, server_hostname=server_name) as tls:
            assert tls.selected_alpn_protocol() == "h2"
            h2 = H2Connection()
            h2.initiate_connection()
            h2.send_headers(1, [
                (":method", "GET"), (":scheme", "https"),
                (":authority", authority), (":path", path)], end_stream=True)
            tls.sendall(h2.data_to_send())
            status, body = None, bytearray()
            while packet := tls.recv(65536):
                for event in h2.receive_data(packet):
                    if isinstance(event, ResponseReceived):
                        status = int(dict(event.headers)[b":status"])
                    elif isinstance(event, DataReceived):
                        body.extend(event.data)
                        assert len(body) <= 65536
                        h2.acknowledge_received_data(event.flow_controlled_length, event.stream_id)
                    elif isinstance(event, StreamEnded):
                        return status, bytes(body)
                    else:
                        assert not isinstance(event, StreamReset), event
                tls.sendall(h2.data_to_send())
    raise AssertionError("HTTP/2 响应未结束")


def client_config(uri, socks_port):
    # 保留订阅指定的地址、SNI 与 ALPN，测试 CA 从进程的系统证书池读取。
    parsed = urlsplit(uri)
    pairs = parse_qsl(parsed.query, strict_parsing=True)
    query = dict(pairs)
    assert len(query) == len(pairs)
    assert parsed.scheme == "vless" and parsed.username == IDENTITY
    assert parsed.password is None and parsed.hostname == "127.0.0.1" and parsed.port == PORT
    assert not parsed.path and parsed.fragment
    assert set(query) <= {"encryption", "security", "sni", "fp", "type", "alpn", "path", "host", "mode", "extra"}
    assert (query["encryption"], query["security"], query["type"]) == ("none", "tls", "xhttp")
    assert query["alpn"] == "h2" and query["sni"] == query["host"] == DOMAIN
    assert query["path"].rstrip("/") == ROUTE and query["mode"] in ("auto", "packet-up", "stream-up")
    settings = {name: query[name] for name in ("host", "path", "mode")}
    if "extra" in query:
        settings["extra"] = json.loads(query["extra"])
    tls = {"serverName": query["sni"], "alpn": ["h2"], "useSystemCA": True}
    if "fp" in query:
        tls["fingerprint"] = query["fp"]
    return {"log": {"loglevel": "debug"},
            "inbounds": [{"listen": "127.0.0.1", "port": socks_port, "protocol": "socks",
                          "settings": {"auth": "noauth", "udp": False}}],
            "outbounds": [{"protocol": "vless", "settings": {
                "address": parsed.hostname, "port": parsed.port,
                "id": parsed.username, "encryption": query["encryption"]},
                "streamSettings": {"security": "tls", "network": "xhttp", "tlsSettings": tls,
                                   "xhttpSettings": settings}}]}


def gateway_of(docker):
    network = json.loads(command(docker + ["network", "inspect", "padm-docker"]))[0]
    return network["IPAM"]["Config"][0]["Gateway"]


def local_rule(gateway, port):
    return {"action": "allow", "network": "tcp", "ip": [gateway + "/32"], "port": str(port)}


@contextmanager
def echo_on(docker):
    with socketserver.ThreadingTCPServer((gateway_of(docker), ECHO_PORT), transfer["Echo"]) as echo:
        echo.daemon_threads = True
        worker = threading.Thread(target=echo.serve_forever, daemon=True)
        worker.start()
        try:
            yield echo.server_address
        finally:
            echo.shutdown()
            worker.join()


@contextmanager
def client(binary, runtime, ca, config, name):
    socks_port = config["inbounds"][0]["port"]
    prefix = runtime / f"xray-client-{name}"
    path = prefix.with_suffix(".json")
    path.write_text(json.dumps(config))
    env = dict(os.environ, SSL_CERT_FILE=str(ca)) if ca else None
    with prefix.with_suffix(".log").open("wb") as log:
        process = subprocess.Popen([str(binary), "run", "-c", str(path)], env=env, stdout=log, stderr=log)
        try:
            xray_test["ready"](process, socks_port)
            yield ("127.0.0.1", socks_port), process.pid
        finally:
            stop(process)
    mode = config["outbounds"][0]["streamSettings"]["xhttpSettings"]["mode"]
    negotiated = "packet-up" if mode == "auto" else mode
    log = prefix.with_suffix(".log").read_text()
    assert any(f"mode {negotiated}, HTTP version {v}, host {DOMAIN}" in log for v in ("2", "auto"))


def check_client(binary, runtime, ca, uri, origin, mode, *, invalid_path=False, split=False):
    socks_port = xray_test["unused_port"]()
    config = client_config(uri, socks_port)
    settings = config["outbounds"][0]["streamSettings"]["xhttpSettings"]
    settings["mode"] = mode
    download = settings.get("extra", {}).get("downloadSettings")
    if split:
        assert download == {
            "address": "127.0.0.1", "port": DOWNLOAD_PORT, "network": "xhttp", "security": "tls",
            "tlsSettings": {"serverName": DOMAIN, "alpn": ["h2"], "fingerprint": "chrome"},
            "xhttpSettings": {"host": DOMAIN, "path": settings["path"], "mode": "auto"},
        }
        # 独立下行与上行共用隔离 CA，保留完整的证书及域名校验。
        download["tlsSettings"]["useSystemCA"] = True
    else:
        assert download is None
    if invalid_path:
        settings["path"] = "/wrong-path"
    name = "wrong-path" if invalid_path else f"{mode}-split" if split else mode
    with client(binary, runtime, ca, config, name) as (socks, _):
        with transfer["connect"](socks, origin) as connection:
            if invalid_path:
                connection.settimeout(3)
                received = b""
                with suppress(OSError):
                    connection.sendall(b"wrong-path-must-not-echo")
                    received = connection.recv(1)
                assert not received, "错误路径收到了代理业务数据"
            else:
                sizes = (1 << 20,) if mode == "stream-up" or split else (1 << 20, 8 << 20)
                proofs = [transfer["exchange"](connection, size) for size in sizes]
                print(f"docker-xhttp-front-transfer mode={name} proofs={json.dumps(proofs)}", flush=True)
    if split:
        log = (runtime / f"xray-client-{name}.log").read_text()
        assert any(f"tcp:127.0.0.1:{DOWNLOAD_PORT}, mode stream-down, HTTP version {v}," in log for v in ("2", "auto"))


def check_reality_resume(binary, runtime, origin, bench, rule_key):
    # 复查 REALITY stream-up 的空闲恢复，用隔离环境的 TLS 站点作为握手目标。
    posts = runpy.run_path(str(SCRIPT.with_name("xhttp-posts-real.py")))
    port = xray_test["unused_port"]()
    server_config = {"inbounds": [{
        "listen": "127.0.0.1", "port": port, "protocol": "vless",
        "settings": {"clients": [{"id": IDENTITY}], "decryption": "none"},
        "streamSettings": {"network": "xhttp", "security": "reality",
                           "realitySettings": {"target": f"127.0.0.1:{PORT}", "serverNames": [DOMAIN],
                                               "privateKey": posts["PRIVATE"], "shortIds": [posts["SID"]]},
                           "xhttpSettings": {"path": ROUTE + "/", "host": DOMAIN, "mode": "auto"}}}],
        "outbounds": [{"protocol": "freedom", "settings": {rule_key: [local_rule(*origin)]}}]}
    server, log = posts["launch"](binary, server_config, runtime / "resume-server")
    try:
        xray_test["ready"](server, port)
        config = client_config((runtime / "cli-stream").read_text().strip(), xray_test["unused_port"]())
        outbound = config["outbounds"][0]
        outbound["settings"]["port"] = port
        stream = outbound["streamSettings"]
        del stream["tlsSettings"]
        stream.update(security="reality", realitySettings={"serverName": DOMAIN, "fingerprint": "chrome",
                      "publicKey": posts["PUBLIC"], "shortId": posts["SID"]})
        with client(binary, runtime, None, config, "reality-resume") as (socks, _):
            result = bench["continuous"](socks, origin)
            print("docker-xhttp-reality-stream-up=" + json.dumps(result), flush=True)
            assert result["error"] is None, result
    finally:
        stop(server)
        log.close()


def compare(binary, runtime, ca, origin, server_pid, rule_key):
    bench = runpy.run_path(str(SCRIPT.with_name("xhttp-benchmark.py")))
    sampled = os.environ.get("PADM_TEST_XHTTP_SAMPLES") == "1"
    failures = []
    for preset in ("kernel", "daily", "compatible", "stream", "single"):
        uri, = (runtime / f"cli-{preset}").read_text().splitlines()
        config = client_config(uri, xray_test["unused_port"]())
        settings = config["outbounds"][0]["streamSettings"]["xhttpSettings"]
        mode = settings["mode"]
        assert mode == {"compatible": "packet-up", "stream": "stream-up"}.get(preset, "auto")
        xmux = settings.get("extra", {}).get("xmux", {})
        assert xmux.get("maxConcurrency") == {"daily": "16-32", "single": 1}.get(preset)
        with client(binary, runtime, ca, config, preset) as (socks, pid):
            result = bench["measure"](socks, (origin[0], HTTP_PORT), pid, server_pid, PORT, sampled=sampled)
            if not sampled:
                result["continuous"] = bench["continuous"](socks, origin)
        result.update(preset=preset, mode=mode, xmux=xmux or None)
        print("docker-xhttp-benchmark=" + json.dumps(result, ensure_ascii=False), flush=True)
        if (result["failures"]["failed"] or result.get("continuous", {}).get("error") or result["metric_errors"]
                or not result["client_tcp_peak"] or not result["upload_ttfb_ms"]["samples"]):
            failures.append(preset)
    assert not failures, f"传输失败或采样不完整：{failures}"
    if not sampled:
        check_reality_resume(binary, runtime, origin, bench, rule_key)


def main():
    assert sys.argv[1:] in ([], ["--benchmark"])
    benchmark = bool(sys.argv[1:])
    assert os.getuid() == 0 and sys.platform == "linux" and Path("/.dockerenv").is_file()
    assert {item["ifname"] for item in json.loads(command(["ip", "-j", "link", "show"]))} == {"lo"}
    assert not Path("/var/run/docker.sock").exists(), "不得使用宿主 Docker Socket"
    os.environ.pop("DOCKER_CONTEXT", None)
    inputs = json.loads(Path("/node-images.json").read_text())
    assert set(inputs) == {"xray", "nginx", "ops"}
    legacy = benchmark and "export_tag" not in inputs["xray"]
    rule_key = "finalRules" if legacy else "firewall"
    if legacy:
        # 仅用摘要导出的归档经 load 后没有仓库名，在隔离 daemon 中按固定 ID 补本地标签。
        inputs["xray"]["reference"] = "padm-local/xray:benchmark"
    node = Path(tempfile.mkdtemp(prefix=".tmp-xhttp-front-", dir="/n"))
    docker = ["docker", "--host", f"unix://{node}/docker.sock"]
    runtime = node / "deployment"
    for folder in ("config/xray", "config/nginx", "config/nginx/stream", "data/xray", "data/acme",
                   "data/static", "data/subscription", "logs/nginx", "secrets/tls"):
        (runtime / folder).mkdir(parents=True, exist_ok=True)
    compose = docker + ["compose", "--project-directory", str(runtime), "--env-file", str(runtime / "images.env"),
                        "--file", str(runtime / "compose.json"),
                        "--profile", "core-xray", "--profile", "nginx", "--profile", "subscription"]
    daemon = None
    ready = False

    def terminate(*_):
        raise SystemExit(143)

    signal.signal(signal.SIGTERM, terminate)
    with (node / "daemon.log").open("wb") as log:
        try:
            ca = render(runtime, inputs, benchmark)
            daemon = subprocess.Popen([
                "dockerd", "--host", docker[-1], "--data-root", str(node / "docker"),
                "--exec-root", str(node / "run"), "--pidfile", str(node / "daemon.pid"),
                "--feature", "containerd-snapshotter=true", "--storage-driver", "overlayfs",
                "--bip", "172.30.0.1/24"], stdout=log, stderr=log)
            wait_ready(lambda: subprocess.run(docker + ["info"], capture_output=True).returncode == 0, 30)
            ready = True
            command(docker + ["load", "--input", "/node-images.tar"], timeout=120)
            if legacy:
                command(docker + ["tag", inputs["xray"]["image_id"], inputs["xray"]["reference"]])
            for item in inputs.values():
                image = json.loads(command(docker + ["image", "inspect", item["reference"]]))[0]
                assert image["Id"] == item["image_id"]
            # 仅在测试副本放行本次的隔离源站，基准保留旧版字段。
            command(compose + ["create", "--pull", "never"])
            gateway = gateway_of(docker)
            config_path = runtime / "config/xray/config.json"
            config = json.loads(config_path.read_text())
            direct, = (item for item in config["outbounds"] if item["tag"] == "direct")
            assert direct["protocol"] == "freedom" and not {"finalRules", "firewall"} & direct.get("settings", {}).keys()
            ports = (ECHO_PORT, HTTP_PORT) if benchmark else (ECHO_PORT,)
            direct.setdefault("settings", {})[rule_key] = [
                local_rule(gateway, port) for port in ports]
            config_path.write_text(json.dumps(config))
            subprocess.run(compose + ["up", "-d", "--pull", "never", "--wait", "--wait-timeout", "35"],
                           check=True, timeout=50)
            assert get_h2(ca, "/") == (200, SITE)
            assert get_h2(ca, "/wrong-path/")[0] == 404
            assert get_h2(ca, ROUTE + "/", authority="wrong.padm.test")[0] == 404
            try:
                get_h2(ca, "/", server_name="wrong.padm.test")
            except ssl.SSLCertVerificationError:
                pass
            else:
                raise AssertionError("错误证书域名通过了验证")
            status, body = get_h2(ca, f"/subscriptions/{TOKEN}")
            assert status == 200 and body == (runtime / "data/subscription" / TOKEN).read_bytes()
            uri, = body.decode().splitlines()
            status, body = get_h2(ca, f"/subscriptions/{DOWNLOAD_TOKEN}")
            assert status == 200 and body == (runtime / "data/subscription" / DOWNLOAD_TOKEN).read_bytes()
            download_uri, = body.decode().splitlines()
            server = command(compose + ["ps", "-q", "xray"]).decode().strip()
            binary = node / "xray"
            command(docker + ["cp", f"{server}:/usr/local/bin/xray", str(binary)])
            binary.chmod(0o755)
            version = b"26.11.9" if legacy else command(
                docker + ["image", "inspect", "--format", '{{index .Config.Labels "io.padm.upstream.version"}}',
                          inputs["xray"]["image_id"]]).strip().removeprefix(b"v")
            assert command([str(binary), "version"]).startswith(b"Xray " + version + b" ")
            with echo_on(docker) as origin:
                if benchmark:
                    check_client(binary, runtime, ca, uri, origin, "auto")
                    # Compose init 为 PID 1，取实际运行的 Xray，排除短时健康探针。
                    init = int(command(docker + ["inspect", "--format", "{{.State.Pid}}", server]))
                    children = Path(f"/proc/{init}/task/{init}/children").read_text().split()
                    server_pid, = (int(pid) for pid in children
                                   if Path(f"/proc/{pid}/comm").read_text().strip() == "xray"
                                   and b"\0run\0" in Path(f"/proc/{pid}/cmdline").read_bytes())
                    print(f"docker-xhttp-benchmark-version={version.decode()}", flush=True)
                    compare(binary, runtime, ca, origin, server_pid, rule_key)
                    return
                for mode in ("auto", "packet-up", "stream-up"):
                    check_client(binary, runtime, ca, uri, origin, mode)
                check_client(binary, runtime, ca, download_uri, origin, "packet-up", split=True)
                # 新版 TLS 客户端记录 auto，实际协商结果以 Nginx 收到的请求为准。
                requests = command(compose + ["logs", "--no-color", "nginx"]).decode().splitlines()
                uploads = [line for line in requests if f'"POST {ROUTE}/' in line]
                assert uploads and all(' HTTP/2.0" ' in line for line in uploads)
                check_client(binary, runtime, ca, uri, origin, "packet-up", invalid_path=True)
                runpy.run_path(str(SCRIPT.with_name("xhttp-mihomo-real.py")))["check_mihomo"](
                    runtime, ca, uri, download_uri, origin)
            print("docker-xhttp-front-real-ok: h2=verified site=static subscription=served "
                  "auto=packet-up stream-up=verified split-download=verified "
                  "wrong-path=refused wrong-sni=refused wrong-authority=refused", flush=True)
        except BaseException:
            print((node / "daemon.log").read_text()[-4000:], file=sys.stderr)
            if ready:
                subprocess.run(compose + ["logs", "--no-color", "--tail", "20"], timeout=10)
            for path in sorted(runtime.glob("xray-client-*.log")):
                print(f"{path.name}:\n{path.read_text()[-4000:]}", file=sys.stderr)
            raise
        finally:
            failed = sys.exc_info()[0] is not None
            try:
                if ready:
                    result = subprocess.run(compose + ["down", "--volumes"], timeout=20)
                    if not failed:
                        result.check_returncode()
                        assert not command(docker + ["ps", "-aq"]).strip(), "测试容器未清理"
            finally:
                if daemon is not None:
                    stop(daemon)
                assert node.parent == Path("/n") and node.name.startswith(".tmp-xhttp-front-")
                shutil.rmtree(node)


if __name__ == "__main__":
    main()
