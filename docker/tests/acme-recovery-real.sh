#!/usr/bin/env bash
set -euo pipefail
umask 077

scope=${PADM_ACME_RECOVERY_REAL_SCOPE:-standalone}
case "${scope}" in standalone|webroot|alpn|dns) ;; *) exit 2 ;; esac
[[ "$#" == 0 ]] || exit 2
scriptRoot=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
python3 - "${scriptRoot}" "${scope}" <<'PY'
import base64
from datetime import datetime, timedelta, timezone
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import runpy
import shutil
import signal
import socket
import ssl
import stat
import subprocess
import sys
import tempfile
import threading
import time
from urllib.parse import urlsplit

scripts = Path(sys.argv[1])
scope = sys.argv[2]
natural = os.environ.get("PADM_TEST_ACME_NATURAL") == "1"
assert not natural or scope == "webroot", "自然续期验收仅支持 Webroot"
natural_validity_seconds = 360
root = scripts.parents[1]
helpers = runpy.run_path(str(scripts / "http-relay-published-real.py"))
command, stop, wait_ready = (helpers[name] for name in ("command", "stop", "wait_ready"))
assert os.getuid() == 0 and sys.platform == "linux" and Path("/.dockerenv").is_file()
assert {item["ifname"] for item in json.loads(command(["ip", "-j", "link", "show"]))} == {"lo"}
assert not Path("/var/run/docker.sock").exists(), "不得使用宿主 Docker Socket"
inputs = json.loads(Path("/node-images.json").read_text())
managed_images = {"ops", "net", "pebble", "nginx", "xray", "sing-box"}
assert set(inputs) == (managed_images | {"acmedns"} if scope == "dns" else
                       managed_images if scope in ("webroot", "alpn") else {"ops", "acme", "pebble"})
node = Path(tempfile.mkdtemp(prefix=".tmp-acme-recovery-", dir="/n"))
docker = ["docker", "--host", f"unix://{node}/docker.sock"]
daemon = None
cron = None
logs = []
network = "padm-acme-recovery"
domain, email = "restore.padm.test", "restore@padm.test"
http_port = 8088 if scope == "webroot" else 8080
api = "https://pebble:14000/dir"
client = "padm-acme-recovery-source"
restored = "padm-acme-recovery-restored"
server = "padm-acme-recovery-ca"
dns_server = "padm-acme-recovery-dns"
dns_resolver = "padm-acme-recovery-resolver"
dns_address = "172.29.0.53"
resolver_address = "172.29.0.54"
dns_credentials = {}
legacy_acme = "3.1.6"
current_acme = "3.1.8"
acme_digests = {
    legacy_acme: "c7d68b021cfd6380ea83a82962abde5b484779fee0b97d38681dfa1396bbc8d7",
    current_acme: "b605e8d65db2002d4c54d1f065d67c3317b7758cf1fe2ebb61bbefc5635d2c7b",
}
initial_acme = legacy_acme if scope == "standalone" else current_acme
initial_keylength = "ec-256" if scope == "standalone" else "ec-384"
phase = "daemon"


def terminate(*_):
    raise SystemExit(143)


def run(arguments, *, content=None, timeout=30):
    result = subprocess.run(arguments, input=content, capture_output=True, timeout=timeout)
    logs.append((phase, result.stdout + result.stderr))
    assert result.returncode == 0, f"ACME 实际恢复失败：stage={phase} exit={result.returncode}"
    return result.stdout


def module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    value = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(value)
    return value


def private_tree(directory):
    directory.chmod(0o700)
    for path in directory.rglob("*"):
        assert not path.is_symlink()
        path.chmod(0o700 if path.is_dir() else 0o600)


def volume(name):
    name = "padm-acme-recovery-" + name
    command(docker + ["volume", "create", "--label", "io.padm.test=acme-recovery", name])
    path = Path(json.loads(command(docker + ["volume", "inspect", name]))[0]["Mountpoint"])
    assert path.is_absolute() and path.is_relative_to(node)
    path.chmod(0o700)
    return name, path


def start_client(name, home, tls, ca, *, image):
    webroot = ["--volume", f"{webroot_volume}:/var/lib/padm/acme-webroot"] \
        if scope == "webroot" else []
    command(docker + [
        "run", "--pull=never", "--detach", "--name", name,
        "--label", "io.padm.test=acme-recovery", "--network", network,
        "--network-alias", domain, "--read-only", "--user", "10001:10001",
        "--cap-drop", "ALL", "--security-opt", "no-new-privileges",
        "--tmpfs", "/tmp:rw,noexec,nosuid,nodev,size=16m",
        "--env", "CURL_CA_BUNDLE=/ca/pebble.crt",
        "--volume", f"{ca}:/ca:ro", "--volume", f"{home}:/var/lib/padm/acme",
        "--volume", f"{tls}:/var/lib/padm/tls-output",
        *webroot,
        "--entrypoint", "/bin/sh", inputs[image]["image_id"], "-c", "exec tail -f /dev/null"])
    observed = json.loads(command(docker + ["inspect", name]))[0]
    assert not observed["HostConfig"]["PortBindings"]
    assert observed["Config"]["User"] == "10001:10001"


def production_check(specification, candidate):
    environment = dict(os.environ, DOCKER_HOST=docker[-1], PADM_DOCKER_SKIP_CHOWN="0")
    result = subprocess.run(
        ["bash", "-c", 'source "$1"; dockerRecoveryAcmeValidate "$2" "$3"',
         "acme-recovery-check", str(root / "install-docker.sh"),
         str(specification), str(candidate)],
        env=environment, capture_output=True, timeout=60)
    logs.append((phase, result.stdout + result.stderr))
    assert result.returncode == 0, "生产 ACME 只读材料校验失败"


def key_curve(path):
    public = command(["openssl", "pkey", "-in", str(path), "-text_pub", "-noout"])
    match = re.search(rb"(?m)^NIST CURVE: (P-[0-9]+)$", public)
    assert match is not None, "未识别的 ACME 密钥曲线"
    return match.group(1).decode()


def diagnostic(data):
    text = data.decode(errors="replace")
    text = re.sub(r"-----BEGIN [^-]*PRIVATE KEY-----.*?-----END [^-]*PRIVATE KEY-----",
                  "[已隐藏私钥]", text, flags=re.S)
    text = re.sub(r"https://pebble:[0-9]+/[^\s\"'<>]+", "https://pebble/[已隐藏]", text)
    text = re.sub(r"(/\.well-known/acme-challenge/)[A-Za-z0-9_-]+",
                  r"\1[已隐藏]", text)
    text = re.sub(r"\b(authz|challenge|Order) [A-Za-z0-9_-]{16,}", r"\1 [已隐藏]", text)
    for name, value in dns_credentials.items():
        text = text.replace(value, f"[已隐藏{name}]")
    text = re.sub(r"(?im)^.*(?:ACMEDNS_(?:USERNAME|PASSWORD|SUBDOMAIN)|X-Api-(?:User|Key)|Authorization:).*$",
                  "[已隐藏 DNS 认证行]", text)
    return text.replace(email, "[已隐藏邮箱]")


def start_dns(config_volume, database_volume):
    command(docker + [
        "run", "--pull=never", "--detach", "--name", dns_server,
        "--label", "io.padm.test=acme-recovery", "--network", network, "--ip", dns_address,
        "--network-alias", "acme-dns", "--read-only", "--user", "10001:10001",
        "--cap-drop", "ALL", "--cap-add", "NET_BIND_SERVICE",
        "--security-opt", "no-new-privileges",
        "--volume", f"{config_volume}:/etc/acme-dns:ro",
        "--volume", f"{database_volume}:/var/lib/acme-dns",
        "--volume", f"{ca_volume}:/ca:ro", inputs["acmedns"]["image_id"]])
    def healthy():
        observed = json.loads(command(docker + ["inspect", dns_server]))[0]
        if not observed["State"]["Running"]:
            result = subprocess.run(docker + ["logs", dns_server], capture_output=True, timeout=5)
            logs.append(("acme-dns", result.stdout + result.stderr))
            raise AssertionError("真实 acme-dns 服务启动失败")
        return subprocess.run(docker + [
            "exec", client, "curl", "--fail", "--silent", "--max-time", "2",
            "https://acme-dns:8445/health"], capture_output=True, timeout=4).returncode == 0

    wait_ready(healthy, 10)


def dns_fixture():
    global dns_credentials
    config_volume, config_path = volume("dns-config")
    database_volume, database_path = volume("dns-database")
    os.chown(database_path, 10001, 10001)
    config_path.chmod(0o750)
    os.chown(config_path, 0, 10001)
    config = config_path / "config.cfg"
    body = f'''[general]
listen = "0.0.0.0:53"
protocol = "both"
domain = "auth.padm.test"
nsname = "auth.padm.test"
nsadmin = "admin.padm.test"
records = ["auth.padm.test. A {dns_address}"]
debug = false
[database]
engine = "sqlite"
connection = "/var/lib/acme-dns/acme-dns.db"
[api]
ip = "0.0.0.0"
port = "8445"
tls = "cert"
tls_cert_fullchain = "/ca/pebble.crt"
tls_cert_privkey = "/ca/pebble.key"
corsorigins = []
use_header = false
[logconfig]
loglevel = "error"
logtype = "stdout"
logformat = "text"
'''
    config.write_text(body)
    config.chmod(0o640)
    os.chown(config, 0, 10001)
    start_dns(config_volume, database_volume)
    registration = json.loads(command(docker + [
        "exec", client, "curl", "--fail", "--silent", "--show-error", "--max-time", "3",
        "--request", "POST", "https://acme-dns:8445/register"]))
    dns_credentials = dict(zip(
        ("ACMEDNS_BASE_URL", "ACMEDNS_USERNAME", "ACMEDNS_PASSWORD", "ACMEDNS_SUBDOMAIN"),
        ("https://acme-dns:8445", registration["username"],
         registration["password"], registration["subdomain"])))
    assert re.fullmatch(r"[0-9a-f-]{36}", dns_credentials["ACMEDNS_USERNAME"])
    assert re.fullmatch(r"[0-9a-f-]{36}", dns_credentials["ACMEDNS_SUBDOMAIN"])
    assert re.fullmatch(r"[A-Za-z0-9_-]{32,128}", dns_credentials["ACMEDNS_PASSWORD"])
    command(docker + ["rm", "-f", dns_server])
    config.write_text(body.replace(
        f'records = ["auth.padm.test. A {dns_address}"]',
        f'records = ["auth.padm.test. A {dns_address}", '
        f'"_acme-challenge.{domain}. CNAME {registration["fulldomain"]}."]'))
    start_dns(config_volume, database_volume)
    resolver_config = config_path / "unbound.conf"
    resolver_config.write_text(f'''server:
    interface: 0.0.0.0
    username: ""
    chroot: ""
    directory: ""
    pidfile: ""
    use-syslog: no
    do-ip6: no
    module-config: "iterator"
    access-control: 172.29.0.0/24 allow
    local-zone: "test." nodefault
    qname-minimisation: no
    cache-max-ttl: 0
    cache-max-negative-ttl: 0
stub-zone:
    name: "padm.test."
    stub-addr: {dns_address}
    stub-first: no
    stub-prime: no
''')
    resolver_config.chmod(0o640)
    os.chown(resolver_config, 0, 10001)
    command(docker + [
        "run", "--pull=never", "--detach", "--name", dns_resolver,
        "--label", "io.padm.test=acme-recovery", "--network", network, "--ip", resolver_address,
        "--read-only", "--user", "10001:10001", "--cap-drop", "ALL",
        "--cap-add", "NET_BIND_SERVICE", "--security-opt", "no-new-privileges",
        "--volume", f"{config_volume}:/etc/acme-dns:ro", "--entrypoint", "/usr/sbin/unbound",
        inputs["acmedns"]["image_id"], "-d", "-c", "/etc/acme-dns/unbound.conf"])
    wait_ready(lambda: subprocess.run(docker + [
        "exec", client, "nslookup", "-type=NS", "auth.padm.test", resolver_address],
        capture_output=True, timeout=4).returncode == 0, 10)
    # 客户端的 DNS 预检显式跳过公网 DoH，CA 仍通过真实权威 DNS 查询完成挑战。
    return [argument for name, value in dns_credentials.items() for argument in ("--env", f"{name}={value}")]


def dns_txt():
    observed = command(docker + [
        "run", "--rm", "--pull=never", "--network", network, "--read-only",
        "--user", "10001:10001", "--cap-drop", "ALL",
        "--security-opt", "no-new-privileges", "--entrypoint", "nslookup",
        inputs["ops"]["image_id"], "-type=TXT", f"_acme-challenge.{domain}", resolver_address])
    assert re.search(rb'"[A-Za-z0-9_-]{43}"', observed), "真实权威 DNS 没有 ACME TXT"
    return observed


def managed_recovery_real():
    global phase, cron
    webroot = scope == "webroot"
    dns = scope == "dns"
    public_port = 35466 if webroot or dns else 443
    control = runpy.run_path(str(scripts / "control-two-deployment-real.py"))
    raw_cli, services, traffic = (control[name] for name in ("cli", "services", "traffic"))

    def cli(*arguments, **keywords):
        try:
            return raw_cli(*arguments, **keywords)
        except AssertionError as error:
            raise AssertionError(diagnostic(str(error).encode())) from None

    path = node
    for relative in ("bin", "home", "tmp", "private", "secrets/tls", "secrets/net/wireguard"):
        (path / relative).mkdir(parents=True, mode=0o700, exist_ok=True)
    deployed = path / "deployment"
    environment = dict(os.environ, DOCKER_HOST=docker[-1], PADM_DOCKER_SKIP_CHOWN="0",
                       PADM_DOCKER_INSTALL_DIR=str(deployed), PADM_DOCKER_BIN_DIR=str(path / "bin"),
                       HOME=str(path / "home"), TMPDIR=str(path / "tmp"), PYTHONDONTWRITEBYTECODE="1")
    command(["crontab", "-"], content=(
        "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin\n"
        f"PADM_DOCKER_BIN_DIR={path}/bin\nHOME={path}/home\nTMPDIR={path}/tmp\n"
        "PYTHONDONTWRITEBYTECODE=1\nMAILTO=\"\"\n"
    ).encode())
    with (path / "cron.log").open("wb") as output:
        cron = subprocess.Popen(["cron", "-f"], stdout=output, stderr=subprocess.STDOUT)
    wait_ready(lambda: cron.poll() is None and subprocess.run(
        ["pgrep", "-x", "cron"], capture_output=True).returncode == 0, 5)
    # 恢复阶段暂停 cron，避免自动采集干扰流量断言。自然续期时单独放行续期任务。
    cron.send_signal(signal.SIGSTOP)
    # 使用断网命名空间的回环原点，兼容拒绝私网目标的正式 Xray。
    traffic_origin = "192.0.0.33"
    command(["ip", "addr", "add", f"{traffic_origin}/32", "dev", "lo"])
    member = {"path": path, "enter": [], "docker": docker, "env": environment,
              "traffic_origin": traffic_origin}
    images = {name: inputs[name]["reference"] for name in ("ops", "nginx", "xray", "sing-box", "net")}
    identity = control["identity"]
    spec = {
        "schema_version": 3,
        "release": {"version": "3.15.0", "manifest_sha256": "1" * 64,
                    "signature_identity": "local-test-only-not-release-verified"},
        "core": {"type": "xray", "secondary_type": None, "protocols": [{
            "id": 21, "core": "xray", "listener_id": "entry-ws", "server": domain,
            "public_port": public_port, "address_families": ["ipv4"], "name": f"{scope}-recovery-ws",
            "uuid": identity(810), "websocket": {
                "domain": domain, "path": f"recovery-{scope}", "backend_port": 31297, "tls_port": 8443},
        }]},
        "tls": dict(domain=domain, **({"http01": True} if webroot else {})),
        "subscription": {"enabled": False, "token": "0" * 16}, "images": images,
        "host_integrations": [], "accounts": [{
            "id": identity(820), "name": "preserved-local", "enabled": True,
            "uuid": identity(830), "password": "Webroot.-~@+=:Local",
            "shadowsocks_password": None, "listeners": ["entry-ws"],
        }],
    }
    for suffix in (".crt", ".key"):
        shutil.copyfile(source_tls / (domain + suffix), path / "secrets/tls" / (domain + suffix))
    control["save"](path / "spec.json", spec)
    phase = f"{scope}-seed"
    result = subprocess.run(["bash", str(scripts / "control-deployment-node.sh"), str(path)],
                            env=environment, capture_output=True, timeout=180)
    logs.append((phase, result.stdout + result.stderr))
    seed_log = path / "seed-private.log"
    assert result.returncode == 0, f"{scope} 初装夹具失败：" + (
        seed_log.read_text() if seed_log.is_file() else (result.stdout + result.stderr).decode())[-3000:]
    phase = f"{scope}-release"
    release = control["wireguard_recovery_release"]([member], images)
    environment = member["env"]
    acme = module("padm_real_webroot_acme", root / "docker/lib/acme_recovery.py")
    # 只注入本地 CA 和一次性消费故障；挑战、证书提交及服务恢复仍走生产调用。
    wrapped_docker = Path(environment["PATH"].split(":")[0]) / "docker"
    previous_wrapper = wrapped_docker.with_name("docker-release-check")
    wrapped_docker.rename(previous_wrapper)
    wrapped_docker.write_text(r'''#!/usr/bin/env python3
import hashlib, json, os, subprocess, sys
from pathlib import Path
arguments = sys.argv[1:]
if arguments and arguments[0] == "run" and any('os.execvpe("/opt/acme/acme.sh"' in item for item in arguments):
    arguments[1:1] = ["--network", os.environ["PADM_REAL_ACME_NETWORK"],
                     "--env", "CURL_CA_BUNDLE=/ca/pebble.crt",
                     "--env", "SSL_CERT_FILE=/ca/pebble.crt",
                     "--volume", os.environ["PADM_REAL_ACME_CA"] + ":/ca:ro",
                     "--volume", os.environ["PADM_REAL_ACME_CA_FILE"]
                     + ":/etc/ssl/certs/ca-certificates.crt:ro"]
    if os.environ.get("PADM_REAL_ACME_ARI") != "1":
        # 故障恢复夹具使用固定到期输入，避免 CA 窗口掩盖消费或挑战故障。
        arguments[1:1] = ["--env", "NO_ARI=1"]
    alias = os.environ.get("PADM_REAL_ACME_ALIAS")
    if alias:
        arguments[1:1] = ["--network-alias", alias]
fault = os.environ.get("PADM_REAL_ACME_CONSUMER_FAILURE")
if (fault and Path(fault).is_file() and arguments[0] == "compose" and
        arguments[-7:] == ["exec", "-T", "nginx", "nginx", "-e", "/dev/stderr", "-t"]):
    marker = Path(fault)
    request = json.loads(marker.read_text())
    deployed = Path(os.environ["PADM_DOCKER_INSTALL_DIR"])
    domain = request["domain"]
    serial = subprocess.check_output([
        "openssl", "x509", "-in", str(deployed / f"secrets/tls/{domain}.crt"), "-noout", "-serial"])
    material = (deployed / f"data/acme/{domain}_ecc/{domain}.cer").read_bytes()
    assert serial.decode() != request["previous_serial"], "消费故障前未提交新证书"
    assert hashlib.sha256(material).hexdigest() != request["previous_acme"], "消费故障前未切换 ACME 树"
    marker.unlink()
    marker.with_suffix(".proof").write_text(json.dumps({"serial": serial.decode(), "acme_committed": True}))
    # 候选已通过真实校验；只在首次 Nginx 消费前换错私钥，让 Nginx 自己拒绝并触发生产回滚。
    (deployed / f"secrets/tls/{domain}.key").write_bytes(Path(request["wrong_key"]).read_bytes())
release_check = os.path.join(os.path.dirname(sys.argv[0]), "docker-release-check")
os.execv(release_check, [release_check, *arguments])
''')
    wrapped_docker.chmod(0o755)
    environment.update(PADM_REAL_ACME_NETWORK=network, PADM_REAL_ACME_CA=ca_volume,
                       PADM_REAL_ACME_CA_FILE=str(ca_path / "pebble.crt"),
                       PADM_REAL_ACME_ALIAS=domain if scope == "alpn" else "",
                       PADM_REAL_ACME_ARI="1" if natural else "0")
    shutil.copytree(source_home, deployed / "data/acme", dirs_exist_ok=True)
    if scope == "alpn":
        # 使用本地账户重新走生产初签，归档前移除夹具专用 CA 选择。
        shutil.rmtree(deployed / f"data/acme/{domain}_ecc")
        (deployed / "data/acme/account.conf").write_bytes(acme.encoded({
            "USER_PATH": acme.TRUSTED_PATH, "CA_BUNDLE": "", "DEFAULT_ACME_SERVER": api}))
        private_tree(deployed / "data/acme")
        phase = "alpn-production-issue"
        cli(member, "acme", "issue", "--domain", domain, "--email", email, "--alpn")
        issued_serial = command(["openssl", "x509", "-in",
                                 str(deployed / "secrets/tls" / (domain + ".crt")), "-noout", "-serial"])
        assert issued_serial != before_serial, "生产 ALPN 初签未安装新证书"
    (deployed / "data/acme/account.conf").write_bytes(acme.encoded({
        "USER_PATH": acme.TRUSTED_PATH, "CA_BUNDLE": ""}))
    private_tree(deployed / "data/acme")
    challenge_arguments = [f"--{scope}"]
    if dns:
        credentials = path / "private/credentials.env"
        credentials.write_text("".join(f"{name}={value}\n" for name, value in dns_credentials.items()))
        credentials.chmod(0o600)
        challenge_arguments = ["--dns", "dns_acmedns", "--credentials", str(credentials)]
    cli(member, "acme", "schedule", "enable", "--domain", domain, "--email", email, *challenge_arguments)
    # 客户端信任本地 CA；部署与后续证书仍来自真实签发。
    shutil.copyfile(source_tls / "root.crt", path / "secrets/tls" / (domain + ".crt"))
    client_path = path / "client"
    client_path.mkdir(mode=0o755)
    client_path.chmod(0o755)
    (client_path / "ca.crt").touch(mode=0o644)
    (client_path / "ca.crt").chmod(0o644)
    phase = f"{scope}-business-before"
    traffic(member, images["sing-box"])
    before = control["state"](member)
    before_home = deployed / "data/acme"
    before_key = (before_home / "ca/pebble/dir/account.key").read_bytes()
    before_ca = acme.assignments((before_home / "ca/pebble/dir/ca.conf").read_bytes(),
                                 {"CA_EMAIL", "ACCOUNT_URL", "CA_KEY_HASH"})
    before_domain_key = (before_home / f"{domain}_ecc/{domain}.key").read_bytes()
    assert key_curve(before_home / "ca/pebble/dir/account.key") == "P-384"
    assert key_curve(before_home / f"{domain}_ecc/{domain}.key") == "P-384"
    ledger_path = deployed / "data/traffic/state.json"
    archive = path / f"private/{scope}.tar"
    phase = f"{scope}-export"
    cli(member, "backup", "export", str(archive))
    cli(member, "backup", "verify", str(archive))
    before_totals = json.loads(ledger_path.read_text())
    cli(member, "down")
    deployed.rename(path / "deployment-before-recovery")
    command(["bash", "-ec", r'''
source "$1"
dockerAcquireDeploymentLock
trap dockerReleaseDeploymentLock EXIT
dockerInitializeStateRoot
dockerInstallBundle "$2"
dockerInstallCli
''', "--", str(root / "install-docker.sh"), str(root)], env=environment, timeout=60)
    phase = f"{scope}-empty-target-restore"
    helper_stat = (deployed / "bundle/docker/lib/acme_recovery.py").stat()
    assert helper_stat.st_uid == 0 and stat.S_IMODE(helper_stat.st_mode) == 0o640, \
        "真实恢复必须覆盖 root 私有安装脚本的非特权容器调用"
    cli(member, "restore", "apply", str(archive), *release, "--confirm", "PADM-DOCKER-RESTORE")
    assert control["state"](member) == before, f"{scope} 恢复改变入口、账号或发布身份"
    restored_home = deployed / "data/acme"
    assert (restored_home / "ca/pebble/dir/account.key").read_bytes() == before_key
    assert acme.assignments((restored_home / "ca/pebble/dir/ca.conf").read_bytes(),
                            {"CA_EMAIL", "ACCOUNT_URL", "CA_KEY_HASH"}) == before_ca
    assert (restored_home / f"{domain}_ecc/{domain}.key").read_bytes() == before_domain_key
    assert json.loads(ledger_path.read_text()) == dict(
        before_totals, accounts={key: dict(value, baseline={})
                                for key, value in before_totals["accounts"].items()})
    challenge = deployed / "data/acme-webroot"
    if webroot:
        assert challenge.is_dir() and not list(challenge.iterdir()), "恢复后挑战根未清空"
    else:
        assert not challenge.exists(), "ALPN 恢复创建了 HTTP-01 挑战根"
    phase = f"{scope}-business-restored"
    traffic(member, images["sing-box"])
    before_nginx = services(member, wireguard=False)["nginx"]
    # 本地 CA 直接访问 Nginx 的容器内 HTTP-01 端口，避免 internal 网桥的宿主端口回流。
    if webroot:
        command(docker + ["network", "connect", "--alias", domain, network, before_nginx["id"]])
    before_renewal_totals = json.loads(ledger_path.read_text())["accounts"]
    before_registration = (deployed / "secrets/renewal" / domain / "request.json").read_bytes()
    if dns:
        registered_credentials = deployed / "secrets/renewal" / domain / "credentials.env"
        before_credentials = registered_credentials.read_bytes()
        assert before_credentials == credentials.read_bytes(), "恢复改写 DNS 私密凭据"
        metadata = registered_credentials.stat()
        assert (metadata.st_uid, metadata.st_mode & 0o777, metadata.st_nlink) == (0, 0o600, 1)
    certificate = deployed / "secrets/tls" / (domain + ".crt")
    serial = command(["openssl", "x509", "-in", str(certificate), "-noout", "-serial"])
    # 先核实际 ops 的 curl 及 nonce 响应头，避免 HTTP 客户端缺陷拖到续期超时。
    ca_client = docker + [
        "run", "--rm", "--pull=never", "--network", network, "--read-only",
        "--user", "10001:10001", "--cap-drop", "ALL",
        "--security-opt", "no-new-privileges", "--env", "CURL_CA_BUNDLE=/ca/pebble.crt",
        "--volume", f"{ca_volume}:/ca:ro",
        "--entrypoint", "curl", inputs["ops"]["image_id"],
        "--fail", "--silent", "--show-error", "--max-time", "3", "--noproxy", "*"]
    directory = json.loads(command(ca_client + [api], timeout=10))
    assert directory["newOrder"], "实际 ops 未读取到本地 CA 目录"
    nonce_headers = command(ca_client + [
        "--head", "--dump-header", "-", "--output", "/dev/null", directory["newNonce"]], timeout=10)
    assert re.search(rb"(?im)^Replay-Nonce:\s*\S+", nonce_headers), "实际 ops 未读取到 CA nonce"
    config = restored_home / f"{domain}_ecc/{domain}.conf"
    content = config.read_bytes()
    renewal_time = re.search(rb"(?m)^Le_NextRenewTime='([0-9]+)'$", content)
    assert renewal_time
    if not natural:
        config.write_bytes(re.sub(rb"(?m)^Le_NextRenewTime='[0-9]+'$", b"Le_NextRenewTime='1'", content))
    https_check = [
        "curl", "--silent", "--show-error", "--max-time", "2", "--noproxy", "*",
        "--cacert", str(source_tls / "root.crt"), "--resolve", f"{domain}:{public_port}:127.0.0.1",
        "--output", "/dev/null", "--write-out", "%{http_code}", f"https://{domain}:{public_port}/"]
    if scope == "alpn":
        assert b"Le_Webroot='alpn'" in content and b"Le_TLSPort='8443'" in content
        assert b"Le_HTTPPort=" not in content
        before_https = command(https_check)
        assert re.fullmatch(rb"[1-5][0-9]{2}", before_https)
        phase = "alpn-production-challenge-failure"
        before_failure = services(member, wireguard=False)
        previous_acme = {path.relative_to(restored_home): path.read_bytes()
                         for path in restored_home.rglob("*") if path.is_file()}
        previous_tls = {path.name: path.read_bytes()
                        for path in certificate.parent.iterdir() if path.is_file()}
        previous_ledger = ledger_path.read_bytes()
        ca_result = subprocess.run(docker + ["logs", server], capture_output=True, timeout=10)
        assert ca_result.returncode == 0
        previous_validations = (ca_result.stdout + ca_result.stderr).count(b"Starting 3 validations.")
        # CA 目录和信任保持正常，只取消本轮域名别名，让真实 ALPN 挑战失败。
        environment["PADM_REAL_ACME_ALIAS"] = "unreachable.padm.test"
        try:
            cli(member, "acme", "auto-renew", accepted=False)
        finally:
            environment["PADM_REAL_ACME_ALIAS"] = domain
        wait_ready(lambda: json.loads(command(docker + ["inspect", before_nginx["id"]]))[0][
            "State"]["Health"]["Status"] == "healthy", 35)
        recovered = services(member, wireguard=False)
        assert recovered["nginx"]["id"] == before_failure["nginx"]["id"]
        assert recovered["nginx"]["started_at"] != before_failure["nginx"]["started_at"], \
            "失败验收未实际暂停并恢复 Nginx"
        assert recovered["xray"] == before_failure["xray"], "ALPN 挑战失败重启了无关核心"
        assert {path.relative_to(restored_home): path.read_bytes()
                for path in restored_home.rglob("*") if path.is_file()} == previous_acme
        assert {path.name: path.read_bytes()
                for path in certificate.parent.iterdir() if path.is_file()} == previous_tls
        assert ledger_path.read_bytes() == previous_ledger
        assert (deployed / "secrets/renewal" / domain / "request.json").read_bytes() == before_registration
        assert control["state"](member) == before
        assert not list(deployed.glob(".tls.*"))
        assert not (deployed / "locks/deployment.lock").exists()
        assert not command(docker + ["ps", "-aq", "--filter", "label=io.padm.challenge"]).strip()
        ca_result = subprocess.run(docker + ["logs", server], capture_output=True, timeout=10)
        assert ca_result.returncode == 0
        assert (ca_result.stdout + ca_result.stderr).count(b"Starting 3 validations.") > previous_validations, \
            "失败验收未进入真实 CA 挑战"
        assert command(https_check) == before_https, "ALPN 挑战失败后 HTTPS 响应改变"
        phase = "alpn-business-after-failure"
        traffic(member, images["sing-box"])
        before_nginx = recovered["nginx"]
        before_renewal_totals = json.loads(ledger_path.read_text())["accounts"]
    if webroot or scope == "alpn":
        def protected_tree(directory):
            result = {}
            for item in [directory, *sorted(directory.rglob("*"))]:
                metadata = item.lstat()
                assert not item.is_symlink() and (item.is_dir() or item.is_file())
                result[str(item.relative_to(directory))] = (
                    item.read_bytes() if item.is_file() else None,
                    stat.S_IMODE(metadata.st_mode), metadata.st_uid, metadata.st_gid, metadata.st_nlink)
            return result

        def online_serial():
            context = ssl.create_default_context(cafile=str(source_tls / "root.crt"))
            with socket.create_connection(("127.0.0.1", public_port), timeout=3) as stream:
                with context.wrap_socket(stream, server_hostname=domain) as secured:
                    certificate = secured.getpeercert(binary_form=True)
            return command(["openssl", "x509", "-inform", "DER", "-noout", "-serial"], content=certificate)

    if (webroot or scope == "alpn") and not natural:
        wrong_key = path / "private/consumer-wrong.key"
        command(["openssl", "genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256",
                 "-out", str(wrong_key)])
        wrong_key.chmod(0o600)
        account_config = restored_home / "account.conf"
        previous_account = account_config.read_bytes()
        account_config.write_bytes(acme.encoded({
            "USER_PATH": acme.TRUSTED_PATH, "CA_BUNDLE": "", "DEFAULT_ACME_SERVER": api}))
        for action in ("issue", "auto-renew"):
            phase = f"{scope}-production-{action}-consumer-failure"
            previous_services = services(member, wireguard=False)
            previous_online = online_serial()
            previous_acme = protected_tree(restored_home)
            previous_tls = protected_tree(certificate.parent)
            previous_ledger = ledger_path.read_bytes()
            marker = path / "private" / f"consumer-{action}.json"
            marker.write_text(json.dumps({
                "domain": domain, "previous_serial": serial.decode(), "wrong_key": str(wrong_key),
                "previous_acme": hashlib.sha256(
                    (restored_home / f"{domain}_ecc/{domain}.cer").read_bytes()).hexdigest()}))
            environment["PADM_REAL_ACME_CONSUMER_FAILURE"] = str(marker)
            try:
                arguments = ("--domain", domain, "--email", email, f"--{scope}") if action == "issue" else ()
                rejected = cli(member, "acme", action, *arguments, accepted=False)
            finally:
                environment.pop("PADM_REAL_ACME_CONSUMER_FAILURE", None)
            assert not marker.exists(), "失败链未到达真实消费者"
            proof = json.loads(marker.with_suffix(".proof").read_text())
            assert proof["acme_committed"] and proof["serial"] != serial.decode()
            assert b"key values mismatch" in rejected.stdout + rejected.stderr, "未触发真实 Nginx 私钥拒绝"
            wait_ready(lambda: json.loads(command(docker + ["inspect", before_nginx["id"]]))[0][
                "State"]["Health"]["Status"] == "healthy", 35)
            recovered = services(member, wireguard=False)
            assert recovered["nginx"]["id"] == previous_services["nginx"]["id"]
            assert recovered["xray"] == previous_services["xray"]
            assert protected_tree(restored_home) == previous_acme, "消费失败未完整恢复 ACME 字节和权限"
            assert protected_tree(certificate.parent) == previous_tls, "消费失败未完整恢复 TLS 字节和权限"
            assert ledger_path.read_bytes() == previous_ledger
            assert (deployed / "secrets/renewal" / domain / "request.json").read_bytes() == before_registration
            assert control["state"](member) == before
            assert online_serial() == previous_online == serial, "消费失败未恢复旧在线证书"
            assert not list(deployed.glob(".tls.*")) and not (deployed / "locks/deployment.lock").exists()
            assert not command(docker + ["ps", "-aq", "--filter", "label=io.padm.challenge"]).strip()
            if webroot:
                assert not list(challenge.iterdir())
            traffic(member, images["sing-box"])
            print(f"docker-acme-{scope}-{action}-consumer-failure-recovered", flush=True)
        account_config.write_bytes(previous_account)
        before_nginx = recovered["nginx"]
        before_renewal_totals = json.loads(ledger_path.read_text())["accounts"]
    if webroot:
        if not natural:
            # 消费故障场景结束后恢复签发生成的到期时间。
            config.write_bytes(content)
        now = datetime.now(timezone.utc)
        scheduled_at = datetime.fromtimestamp(int(renewal_time[1]), timezone.utc)
        if not natural:
            assert scheduled_at > now, "初签续期时间须仍在未来"
        assert directory["renewalInfo"], "隔离 CA 未向客户端提供 ARI"
        environment["PADM_REAL_ACME_ARI"] = "1"
        leaf = (restored_home / f"{domain}_ecc/{domain}.cer").read_text()

        def ari_window(start, end):
            window = {name: date.strftime("%Y-%m-%dT%H:%M:%SZ")
                      for name, date in (("start", start), ("end", end))}
            request = json.dumps({"Certificate": leaf, "ARIResponse": json.dumps({"suggestedWindow": window})})
            run(ca_client + ["--header", "Content-Type: application/json", "--data-binary", request,
                             "https://pebble:15000/set-renewal-info/"], timeout=10)
            return window

        phase = "webroot-ari-future-window"
        if natural:
            dates = dict(line.split("=", 1) for line in command(
                ["openssl", "x509", "-in", str(certificate), "-noout", "-startdate", "-enddate",
                 "-dateopt", "iso_8601"]).decode().splitlines())
            not_before, not_after = (datetime.fromisoformat(dates[name]) for name in ("notBefore", "notAfter"))
            assert (not_after - not_before).total_seconds() == natural_validity_seconds - 1
            # Pebble 默认窗口覆盖几分钟证书的整个有效期，不能稳定验证先跳过再续期。
            window_start = now.replace(microsecond=0) + timedelta(seconds=30)
            window_end = window_start + timedelta(seconds=1)
            assert not_before <= now and window_end + timedelta(seconds=30) < not_after, "原证书剩余时间不足"
            window = ari_window(window_start, window_end)
        else:
            ari_window(now + timedelta(hours=1), now + timedelta(hours=2))
        ari_path = urlsplit(directory["renewalInfo"]).path.rstrip("/") + "/"
        ari_get = f"GET {ari_path} -> calling handler()".encode()
        ari_replacement = b" is a replacement of "
        ca_result = subprocess.run(docker + ["logs", server], capture_output=True, check=True, timeout=10)
        before_skip_ca_log = ca_result.stdout + ca_result.stderr
        before_skip = (protected_tree(restored_home), protected_tree(certificate.parent), ledger_path.read_bytes())
        cli(member, "acme", "auto-renew")
        ca_result = subprocess.run(docker + ["logs", server], capture_output=True, check=True, timeout=10)
        after_skip_ca_log = ca_result.stdout + ca_result.stderr
        assert after_skip_ca_log.count(ari_get) > before_skip_ca_log.count(ari_get), "续期预检未请求 CA 的 ARI"
        assert after_skip_ca_log.count(ari_replacement) == before_skip_ca_log.count(ari_replacement)
        assert (protected_tree(restored_home), protected_tree(certificate.parent), ledger_path.read_bytes()) == before_skip
        assert services(member, wireguard=False)["nginx"] == before_nginx and online_serial() == serial
        assert (deployed / "secrets/renewal" / domain / "request.json").read_bytes() == before_registration
        assert not list(challenge.iterdir()) and not list(deployed.glob(".tls.*"))
        print("docker-acme-webroot-ari-future-window-skipped", flush=True)

        phase = "webroot-ari-elapsed-window"
        if natural:
            skipped_at = datetime.now(timezone.utc)
            assert skipped_at < window_start, "第一次续期检查未在未来窗口前完成"
            print("docker-acme-natural-window=" + json.dumps({
                "pebble_image": inputs["pebble"]["reference"], "window": window,
                "window_source": "one-time-future-pebble-ari",
                "certificate_not_before": not_before.isoformat(), "certificate_not_after": not_after.isoformat(),
                "certificate_validity_seconds": natural_validity_seconds,
                "original_serial": serial.decode().strip(), "scheduled_at": scheduled_at.isoformat(),
                "skipped_at": skipped_at.isoformat(),
            }), flush=True)
            # 单次等待同一窗口经过，不轮询或修改续期时间。
            wait_started = time.monotonic()
            time.sleep((window_end - skipped_at).total_seconds() + 1)
            assert window_end < datetime.now(timezone.utc) < not_after and config.read_bytes() == content
            assert online_serial() == serial
            before_https = command(https_check)
            assert re.fullmatch(rb"[2-4][0-9]{2}", before_https), before_https
        else:
            ari_window(now - timedelta(hours=2), now - timedelta(hours=1))
    polling, failures = threading.Event(), []
    observed_requests = []

    def probe():
        while not polling.is_set():
            try:
                result = subprocess.run(https_check, capture_output=True, timeout=4)
                observed_requests.append(result.returncode)
                if result.returncode:
                    failures.append(result.stderr.decode(errors="replace"))
                elif natural and result.stdout != before_https:
                    failures.append(f"HTTPS 状态码改变：{result.stdout!r}")
            except subprocess.TimeoutExpired:
                failures.append("HTTPS 业务观测超时")
            polling.wait(1 if natural else 0.1)

    thread = threading.Thread(target=probe, daemon=True)
    phase = f"{scope}-production-renewal-run"
    thread.start()
    try:
        if natural:
            # 先验收灾备生成的原始时间表。只在隔离 crontab 加速到下一个可用分钟，保留原命令。
            saved = command(["crontab", "-l"])
            job, = (line for line in saved.decode().splitlines() if " acme auto-renew " in line)
            cadence = "17 3,9,15,21 * * * "
            assert job.startswith(cadence) and job.endswith(f"# padm-docker TLS 自动续期 root={deployed}")
            invocation = job[len(cadence):].split(" #", 1)[0]
            target = (datetime.now().astimezone() + timedelta(seconds=70)).replace(second=0, microsecond=0)
            started, status = path / "private/cron-start", path / "private/cron-status"
            names = ("PATH", "HOME", "TMPDIR", "DOCKER_HOST", "PADM_DOCKER_BIN_DIR", "PADM_DOCKER_SKIP_CHOWN",
                     "PYTHONDONTWRITEBYTECODE", "PADM_TEST_REAL_DOCKER", "PADM_TEST_RECOVERY_IMAGES",
                     "PADM_REAL_ACME_NETWORK", "PADM_REAL_ACME_CA", "PADM_REAL_ACME_CA_FILE", "PADM_REAL_ACME_ARI")
            settings = "".join(f"{key}={environment[key]}\n" for key in names)
            line = (f"{target.minute} {target.hour} * * * date -u -Iseconds >{started}; "
                    f"{invocation} >>{path}/cli.log 2>&1; echo $? >{status}\n")
            command(["crontab", "-"], content=(settings + line).encode())
            cron.send_signal(signal.SIGCONT)
            try:
                wait_ready(lambda: started.stat().st_size > 0, 80)
                renew_at = datetime.fromisoformat(started.read_text().strip())
                wall_wait_seconds = time.monotonic() - wait_started
                assert window_end < renew_at < not_after and 0 <= (renew_at - target).total_seconds() < 60
                wait_ready(lambda: status.stat().st_size > 0, 100)
                assert status.read_text().strip() == "0", "cron 调用生产续期失败"
            finally:
                cron.send_signal(signal.SIGSTOP)
                command(["crontab", "-"], content=saved)
            assert command(["crontab", "-l"]) == saved
        else:
            cli(member, "acme", "auto-renew")
    finally:
        polling.set()
        thread.join(timeout=5)
    if scope == "alpn":
        wait_ready(lambda: json.loads(command(docker + ["inspect", before_nginx["id"]]))[0][
            "State"]["Health"]["Status"] == "healthy", 35)
    after_services = services(member, wireguard=False)
    if webroot or dns:
        assert observed_requests and not failures, f"{scope} 续期期间 HTTPS 入口中断：" + str(failures)
        assert after_services["nginx"] == before_nginx, f"{scope} 续期重启了 Nginx"
    else:
        assert observed_requests and failures, "ALPN 验收未观测到挑战期间的 HTTPS 暂停"
        assert after_services["nginx"]["id"] == before_nginx["id"]
        assert after_services["nginx"]["started_at"] != before_nginx["started_at"]
        assert after_services["xray"] == before_failure["xray"]
        assert command(https_check) == before_https, "ALPN 续期后 HTTPS 响应改变"
    after_serial = command(["openssl", "x509", "-in", str(certificate), "-noout", "-serial"])
    assert after_serial != serial and after_serial.strip(), "生产续期未更换真实证书"
    if webroot:
        assert online_serial() == after_serial, "消费者未切换到 ARI 续期后的证书"
    if natural:
        replaced_at = datetime.now(timezone.utc)
        assert renew_at < replaced_at < not_after, "原证书到期后才完成换证"
    assert control["state"](member) == before
    actual = json.loads(ledger_path.read_text())["accounts"]
    assert all(actual[key][field] >= value[field] for key, value in before_renewal_totals.items()
               for field in ("upload", "download")), "生产续期回退累计流量"
    assert (deployed / "secrets/renewal" / domain / "request.json").read_bytes() == before_registration
    if dns:
        assert registered_credentials.read_bytes() == before_credentials
        assert dns_txt() != initial_dns_txt, "生产续期未改变真实权威 DNS TXT"
    assert (restored_home / "ca/pebble/dir/account.key").read_bytes() == before_key
    assert acme.assignments((restored_home / "ca/pebble/dir/ca.conf").read_bytes(),
                            {"CA_EMAIL", "ACCOUNT_URL", "CA_KEY_HASH"}) == before_ca
    assert (restored_home / f"{domain}_ecc/{domain}.key").read_bytes() == before_domain_key
    if webroot:
        assert not list(challenge.iterdir()), "生产续期结束后遗留挑战"
    else:
        assert not challenge.exists(), f"{scope} 续期遗留 HTTP-01 挑战根"
        assert not command(docker + ["ps", "-aq", "--filter", "label=io.padm.challenge"]).strip()
    command(["openssl", "verify", "-CAfile", str(source_tls / "root.crt"),
             "-untrusted", str(restored_home / f"{domain}_ecc/ca.cer"),
             str(restored_home / f"{domain}_ecc/{domain}.cer")])
    phase = f"{scope}-business-renewed"
    traffic(member, images["sing-box"])
    actual = json.loads(ledger_path.read_text())["accounts"]
    assert all(actual[key][field] >= value[field] for key, value in before_totals["accounts"].items()
               for field in ("upload", "download")), f"{scope} 恢复或续期回退累计流量"
    assert not (deployed / "locks/deployment.lock").exists()
    assert not (deployed / ".restore-pending").exists()
    assert not list(deployed.glob(".tls.*"))
    result = subprocess.run(docker + ["logs", server], capture_output=True, timeout=10)
    assert result.returncode == 0
    ca_log = result.stdout + result.stderr
    assert ca_log.count(b"set VALID by completed challenge") >= (3 if scope == "alpn" else 2)
    if webroot:
        assert ca_log.count(f"http://{domain}:{http_port}/.well-known/acme-challenge/".encode()) >= 6
        assert ca_log.count(ari_get) > after_skip_ca_log.count(ari_get), "到期续期未请求 CA 的 ARI"
        assert ca_log.count(ari_replacement) > after_skip_ca_log.count(ari_replacement), "CA 未接受 ARI 替换订单"
        challenge_proof = {"webroot": acme.WEBROOT, "nginx_uninterrupted": True, "ari": {
            "future_window_skipped": True, "elapsed_window_renewed": True, "replacement_order": True,
            "new_online_serial": True}}
        if natural:
            challenge_proof["ari"].update(natural_wait_seconds=round(wall_wait_seconds, 3),
                                          trigger="cron-accelerated", http_status=before_https.decode(),
                                          renew_at=renew_at.isoformat(), replaced_at=replaced_at.isoformat(),
                                          new_serial=after_serial.decode().strip(), replaced_before_expiry=True)
    elif scope == "alpn":
        assert ca_log.count(b"Starting 3 validations.") >= 4
        assert b"set INVALID by completed challenge" in ca_log
        assert b"Attempting to validate w/ HTTP:" not in ca_log
        challenge_proof = {"validation": "tls-alpn01", "tls_port": 8443, "production_issue": True,
                           "challenge_failure_recovered": True, "nginx_same_container_restored": True,
                           "xray_uninterrupted": True, "https_pause_observed": True,
                           "https_response_preserved": True}
    else:
        assert b"DNS" in ca_log and b"Attempting to validate w/ HTTP:" not in ca_log
        ordinary = (path / "cli.log").read_bytes() + (path / "cron.log").read_bytes()
        ordinary += b"".join(output for _, output in logs)
        dns_log = command(docker + ["logs", dns_server])
        ordinary += dns_log
        assert all(value.encode() not in ordinary for name, value in dns_credentials.items()
                   if name != "ACMEDNS_BASE_URL"), "普通日志泄露 DNS 注册凭据"
        challenge_proof = {"validation": "dns-01", "provider": "dns_acmedns",
                           "authoritative_dns": True, "txt_changed": True,
                           "credentials_bound_preserved_private": True, "nginx_uninterrupted": True}
    print(f"docker-acme-{scope}-recovery-real=" + json.dumps({
        "acme_version": current_acme, "release_trust": "fixture", **challenge_proof,
        "empty_target_restore": True, "production_renewal_run": True,
        **({} if webroot else {"forced_due": {"Le_NextRenewTime": 1, "NO_ARI": "1"}}),
        "serial_changed": True, "https_requests": len(observed_requests),
        "new_certificate_consumer_failure_rollback": ["issue", "auto-renew"]
        if (webroot or scope == "alpn") and not natural else [],
        "account_domain_key_identity_preserved": True, "traffic_preserved": True,
        "challenge_cleaned": True, "network": "internal",
    }), flush=True)


signal.signal(signal.SIGTERM, terminate)
with (node / "daemon.log").open("wb") as daemon_log:
    try:
        daemon = subprocess.Popen([
            "dockerd", "--host", docker[-1], "--data-root", str(node / "docker"),
            "--exec-root", str(node / "run"), "--pidfile", str(node / "daemon.pid"),
            "--feature", "containerd-snapshotter=true", "--storage-driver", "overlayfs",
            "--bip", "172.30.0.1/24" if scope == "standalone" else "172.31.0.1/24"],
            stdout=daemon_log, stderr=daemon_log)
        wait_ready(lambda: subprocess.run(docker + ["info"], capture_output=True).returncode == 0, 30)
        command(docker + ["load", "--input", "/node-images.tar"], timeout=120)
        for item in inputs.values():
            assert re.fullmatch(r"sha256:[0-9a-f]{64}", item["image_id"])
            observed = json.loads(command(docker + ["image", "inspect", item["image_id"]]))[0]
            assert observed["Id"] == item["image_id"]
        for name, version in (("ops", current_acme), ("acme", legacy_acme)):
            if name not in inputs:
                continue
            phase = "fixed-client"
            proof = run(docker + [
                "run", "--rm", "--pull=never", "--network", "none", "--read-only",
                "--entrypoint", "python3", inputs[name]["image_id"], "-c",
                'import hashlib, pathlib, subprocess; '
                'p=pathlib.Path("/opt/acme/acme.sh"); '
                f'assert hashlib.sha256(p.read_bytes()).hexdigest()=="{acme_digests[version]}"; '
                f'assert b"v{version}" in subprocess.check_output([str(p),"--version"]); '
                f'print("acme.sh-{version}-fixed")'])
            assert proof.strip() == f"acme.sh-{version}-fixed".encode()

        phase = "local-ca"
        command(docker + ["network", "create", "--internal", "--label",
                          "io.padm.test=acme-recovery",
                          *(["--subnet", "172.29.0.0/24", "--gateway", "172.29.0.1"] if scope == "dns" else []),
                          network])
        inspected_network = json.loads(command(docker + ["network", "inspect", network]))[0]
        assert inspected_network["Internal"]
        ca_volume, ca_path = volume("ca")
        source_volume, source_home = volume("source")
        output_volume, source_tls = volume("output")
        _, candidate = volume("candidate")
        if scope == "webroot":
            webroot_volume, webroot_path = volume("webroot")
            os.chown(webroot_path, 10001, 10001)
        for path in (ca_path, source_home, source_tls):
            os.chown(path, 10001, 10001)
        pebble_config = {"pebble": {
            "listenAddress": "0.0.0.0:14000", "managementListenAddress": "0.0.0.0:15000",
            "certificate": "/ca/pebble.crt", "privateKey": "/ca/pebble.key",
            "httpPort": http_port, "tlsPort": 8443,
            "externalAccountBindingRequired": False}}
        if natural:
            pebble_config["pebble"]["profiles"] = {"default": {
                "description": "Short-lived certificate for natural renewal testing",
                "validityPeriod": natural_validity_seconds,
            }}
        (ca_path / "pebble.json").write_text(json.dumps(pebble_config))
        os.chown(ca_path / "pebble.json", 10001, 10001)
        run(docker + [
            "run", "--rm", "--pull=never", "--network", "none", "--read-only",
            "--user", "10001:10001", "--cap-drop", "ALL",
            "--security-opt", "no-new-privileges", "--volume", f"{ca_volume}:/ca",
            "--entrypoint", "openssl", inputs["ops"]["image_id"], "req",
            "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", "/ca/pebble.key",
            "-out", "/ca/pebble.crt", "-subj", "/CN=pebble",
            "-addext", "subjectAltName=DNS:pebble,DNS:acme-dns", "-days", "1"])
        command(docker + [
            "run", "--pull=never", "--detach", "--name", server,
            "--label", "io.padm.test=acme-recovery", "--network", network,
            "--network-alias", "pebble", "--read-only", "--user", "10001:10001",
            "--cap-drop", "ALL", "--security-opt", "no-new-privileges",
            "--volume", f"{ca_volume}:/ca:ro", "--env", "PEBBLE_VA_NOSLEEP=1",
            "--env", "PEBBLE_WFE_NONCEREJECT=0", "--env", "PEBBLE_AUTHZREUSE=0",
            inputs["pebble"]["image_id"],
            "-config", "/ca/pebble.json", "-strict",
            *(["-dnsserver", resolver_address + ":53"] if scope == "dns" else [])])
        start_client(client, source_volume, output_volume, ca_volume, image="acme" if scope == "standalone" else "ops")
        dns_environment = dns_fixture() if scope == "dns" else []
        readiness = (
            'import ssl, urllib.request; '
            'context=ssl.create_default_context(cafile="/ca/pebble.crt"); '
            'assert urllib.request.urlopen("https://pebble:14000/dir",'
            'context=context,timeout=2).status==200')
        wait_ready(lambda: subprocess.run(
            docker + ["exec", client, "python3", "-c", readiness],
            capture_output=True, timeout=5).returncode == 0, 30)

        phase = "issue"
        if scope == "webroot":
            command(docker + ["exec", "--detach", client, "python3", "-m", "http.server",
                             str(http_port),
                             "--directory", "/var/lib/padm/acme-webroot"])
            wait_ready(lambda: subprocess.run(
                docker + ["exec", client, "curl", "--fail", "--silent", "--max-time", "2",
                          f"http://127.0.0.1:{http_port}/"], capture_output=True, timeout=4).returncode == 0, 10)
        validation = {
            "standalone": ["--standalone", "--httpport", "8080"],
            "webroot": ["--webroot", "/var/lib/padm/acme-webroot"],
            "alpn": ["--alpn", "--tlsport", "8443"],
            "dns": ["--dns", "dns_acmedns", "--dnssleep", "1"],
        }[scope]
        run(docker + [
            "exec", *dns_environment, client, "/opt/acme/acme.sh", "--home", "/var/lib/padm/acme",
            "--issue", *validation, "--keylength", initial_keylength,
            "-d", domain, "--accountemail", email, "--server", api,
            "--ca-bundle", "/ca/pebble.crt"], timeout=120)
        run(docker + [
            "exec", client, "/opt/acme/acme.sh", "--home", "/var/lib/padm/acme",
            "--install-cert", "-d", domain, "--ecc",
            "--fullchain-file", f"/var/lib/padm/tls-output/{domain}.crt",
            "--key-file", f"/var/lib/padm/tls-output/{domain}.key"], timeout=30)
        run(docker + [
            "exec", client, "python3", "-c",
            'import pathlib, ssl, urllib.request; '
            'context=ssl.create_default_context(cafile="/ca/pebble.crt"); '
            'data=urllib.request.urlopen("https://pebble:15000/roots/0",'
            'context=context,timeout=5).read(); '
            'pathlib.Path("/var/lib/padm/tls-output/root.crt").write_bytes(data)'])
        run(docker + [
            "exec", client, "openssl", "verify", "-CAfile", "/var/lib/padm/tls-output/root.crt",
            "-untrusted", f"/var/lib/padm/acme/{domain}_ecc/ca.cer",
            f"/var/lib/padm/acme/{domain}_ecc/{domain}.cer"])
        before_serial = run(docker + [
            "exec", client, "openssl", "x509", "-in", f"/var/lib/padm/tls-output/{domain}.crt",
            "-noout", "-serial"])
        if scope == "dns":
            initial_dns_txt = dns_txt()
            actual_domain = source_home / f"{domain}_ecc/{domain}.conf"
            print("docker-acme-dns-material-shape=" + json.dumps({
                "keys": sorted(re.findall(r"^([A-Za-z_][A-Za-z0-9_]*)=", actual_domain.read_text(), re.M)),
                "credential_fields": sorted(dns_credentials), "dns_sleep": 1,
            }), flush=True)
        command(docker + ["rm", "-f", client])
        if scope in ("webroot", "alpn", "dns"):
            managed_recovery_real()
            raise SystemExit(0)

        phase = "archive-and-normalize"
        acme = module("padm_real_acme", root / "docker/lib/acme_recovery.py")
        recovery = module("padm_real_recovery", root / "docker/lib/recovery.py")
        source = node / "source"
        source.mkdir(mode=0o700)
        for name in recovery.REQUIRED:
            path = source / name
            path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
            path.write_bytes(b"docker\n" if name == "mode" else b"{}\n")
        specification = source / "config/spec.json"
        specification.write_text(json.dumps({
            "tls": {"domain": domain}, "images": {"ops": inputs["ops"]["image_id"]}}))
        source_acme = source / "data/acme"
        source_acme.parent.mkdir(mode=0o700)
        shutil.copytree(source_home, source_acme)
        raw_files = {path.relative_to(source_acme).as_posix(): path.read_bytes()
                     for path in source_acme.rglob("*") if path.is_file()}
        try:
            acme.normalize_acme_home(raw_files, domain, email)
        except ValueError:
            pass
        else:
            raise AssertionError("不应导入测试 CA_BUNDLE 路径")
        account = acme.assignments(raw_files["account.conf"], {"USER_PATH", "CA_BUNDLE"})
        assert account["CA_BUNDLE"] == "/ca/pebble.crt"
        # 仅清理夹具专用信任路径；真实归档依然拒绝非空 CA_BUNDLE。
        (source_acme / "account.conf").write_bytes(acme.encoded({
            "USER_PATH": acme.TRUSTED_PATH, "CA_BUNDLE": ""}))
        tls = source / "secrets/tls"
        tls.mkdir(mode=0o700, parents=True)
        for suffix in (".key", ".crt"):
            shutil.copyfile(source_tls / (domain + suffix), tls / (domain + suffix))
        request_path = source / "secrets/renewal" / domain / "request.json"
        request_path.parent.mkdir(mode=0o700, parents=True)
        request_path.write_text(json.dumps({
            "schema_version": 2, "domain": domain, "email": email,
            "provider": "standalone", "enabled": True}))
        private_tree(source)
        archive, stage = node / "backup.tar", node / "stage"
        recovery.export_archive(str(source), str(archive))
        stage.mkdir(mode=0o700)
        recovery.extract_archive(str(archive), str(stage))
        for name in ("data/acme", "secrets/tls"):
            (candidate / name).mkdir(mode=0o700, parents=True)
        summary = recovery.acme_inputs(str(stage), str(candidate))
        assert summary["acme_files"] == 9 and summary["acme_summary"]["key_type"] == "EC-P256"
        assert recovery.renewal_inputs(str(stage), str(candidate)) == {"renewal_registrations": 1}
        candidate_tls = candidate / "secrets/tls"
        for suffix in (".key", ".crt"):
            path = candidate_tls / (domain + suffix)
            shutil.copyfile(tls / (domain + suffix), path)
            os.chown(path, 10001, 10001)
            path.chmod(0o600)
        os.chown(candidate_tls, 0, 10001)
        candidate_tls.chmod(0o750)
        restored_home = candidate / "data/acme"
        ca_config_path = restored_home / "ca/pebble/dir/ca.conf"
        account_key_path = restored_home / "ca/pebble/dir/account.key"
        before_key = account_key_path.read_bytes()
        domain_key_path = restored_home / f"{domain}_ecc/{domain}.key"
        before_domain_key = domain_key_path.read_bytes()
        assert key_curve(account_key_path) == key_curve(domain_key_path) == "P-256"
        before_ca = acme.assignments(ca_config_path.read_bytes(),
                                     {"CA_EMAIL", "ACCOUNT_URL", "CA_KEY_HASH"})
        assert before_ca["CA_KEY_HASH"] == base64.b64encode(
            hashlib.sha256(before_key).digest()).decode()

        phase = "production-material-check"
        production_check(specification, candidate)
        assert all(path.stat().st_uid == 10001 for path in restored_home.rglob("*"))
        assert stat.S_IMODE(candidate_tls.stat().st_mode) == 0o750
        assert (candidate_tls.stat().st_uid, candidate_tls.stat().st_gid) == (0, 10001)
        assert stat.S_IMODE((candidate_tls / (domain + ".key")).stat().st_mode) == 0o600
        assert acme.assignments((restored_home / "account.conf").read_bytes(),
                                {"USER_PATH", "CA_BUNDLE"})["CA_BUNDLE"] == ""

        phase = "forced-renew"
        start_client(restored, restored_home, candidate_tls, ca_volume, image="ops")
        run(docker + [
            "exec", restored, "curl", "--fail", "--silent", "--show-error",
            "--connect-timeout", "2", "--max-time", "5", api], timeout=10)
        run(docker + [
            "exec", restored, "/opt/acme/acme.sh", "--home", "/var/lib/padm/acme",
            "--renew", "--force", "--ecc", "-d", domain, "--server", api,
            "--ca-bundle", "/ca/pebble.crt"], timeout=120)
        after_serial = run(docker + [
            "exec", restored, "openssl", "x509", "-in", f"/var/lib/padm/tls-output/{domain}.crt",
            "-noout", "-serial"])
        assert before_serial.strip() and after_serial.strip() and before_serial != after_serial
        run(docker + [
            "exec", restored, "/usr/local/bin/padm-entrypoint", "tls-check",
            f"/var/lib/padm/tls-output/{domain}.crt",
            f"/var/lib/padm/tls-output/{domain}.key", domain])
        command(docker + ["rm", "-f", restored])
        run(docker + [
            "run", "--rm", "--pull=never", "--network", "none", "--read-only",
            "--user", "10001:10001", "--cap-drop", "ALL",
            "--security-opt", "no-new-privileges",
            "--volume", f"{source_tls}:/source:ro",
            "--volume", f"{restored_home}:/home:ro",
            "--entrypoint", "openssl", inputs["ops"]["image_id"], "verify",
            "-CAfile", "/source/root.crt", "-untrusted", f"/home/{domain}_ecc/ca.cer",
            f"/home/{domain}_ecc/{domain}.cer"])
        assert account_key_path.read_bytes() == before_key
        assert domain_key_path.read_bytes() != before_domain_key
        assert key_curve(domain_key_path) == "P-384"
        after_ca = acme.assignments(ca_config_path.read_bytes(),
                                    {"CA_EMAIL", "ACCOUNT_URL", "CA_KEY_HASH"})
        assert after_ca == before_ca
        assert json.loads((candidate / "secrets/renewal" / domain / "request.json").read_bytes())[
            "enabled"] is True
        account = acme.assignments((restored_home / "account.conf").read_bytes(),
                                   {"USER_PATH", "CA_BUNDLE"})
        assert account.get("CA_BUNDLE", "") in ("", "/ca/pebble.crt")
        (restored_home / "account.conf").write_bytes(acme.encoded({
            "USER_PATH": acme.TRUSTED_PATH, "CA_BUNDLE": ""}))
        phase = "renewed-production-material-check"
        production_check(specification, candidate)
        phase = "renewed-archive-and-restore"
        # 使用已续期的材料重新导出，检查 P-384 域名密钥与旧账户能一起恢复。
        shutil.copytree(candidate / "data/acme", source_acme, dirs_exist_ok=True)
        for suffix in (".key", ".crt"):
            shutil.copyfile(candidate_tls / (domain + suffix), tls / (domain + suffix))
        private_tree(source)
        renewed_archive, renewed_stage = node / "renewed.tar", node / "renewed-stage"
        recovery.export_archive(str(source), str(renewed_archive))
        renewed_stage.mkdir(mode=0o700)
        recovery.extract_archive(str(renewed_archive), str(renewed_stage))
        renewed_candidate = node / "renewed-candidate"
        renewed_home = renewed_candidate / "data/acme"
        renewed_home.mkdir(mode=0o700, parents=True)
        (renewed_candidate / "secrets").mkdir(mode=0o700)
        renewed_summary = recovery.acme_inputs(str(renewed_stage), str(renewed_candidate))
        assert renewed_summary["acme_files"] == 9 and renewed_summary["acme_summary"]["key_type"] == "EC-P384"
        assert recovery.renewal_inputs(str(renewed_stage), str(renewed_candidate)) == {"renewal_registrations": 1}
        assert (renewed_home / "ca/pebble/dir/account.key").read_bytes() == before_key
        assert acme.assignments((renewed_home / "ca/pebble/dir/ca.conf").read_bytes(),
                                {"CA_EMAIL", "ACCOUNT_URL", "CA_KEY_HASH"}) == before_ca
        assert (renewed_home / f"{domain}_ecc/{domain}.key").read_bytes() == domain_key_path.read_bytes()
        assert (renewed_candidate / request_path.relative_to(source)).read_bytes() == request_path.read_bytes()
        server_result = subprocess.run(docker + ["logs", server], capture_output=True, timeout=10)
        assert server_result.returncode == 0
        server_log = server_result.stdout + server_result.stderr
        assert server_log.count(b"set VALID by completed challenge") >= 2, "未观察到两次实际授权"
        assert server_log.count(b"Attempting to validate w/ HTTP:") >= 6, "未观察到两次 HTTP-01 验证"
        print("docker-acme-recovery-real=" + json.dumps({
            "acme_version": current_acme, "initial_acme_version": initial_acme, "acme_files": 9,
            "production_material_check": True, "forced_renew": True, "serial_changed": True,
            "account_key_hash_url_preserved": True, "renewal_enabled": True,
            "domain_key_migrated": "P-256 -> P-384", "renewed_archive_restored": True,
            "fixture_ca_bundle_cleared": True, "network": "internal"}), flush=True)
    finally:
        active_error = sys.exc_info()[0] is not None and not (
            isinstance(sys.exc_info()[1], SystemExit) and sys.exc_info()[1].code == 0)
        try:
            if daemon is not None:
                if active_error:
                    result = subprocess.run(docker + ["logs", server], capture_output=True, timeout=5)
                    logs.append(("pebble", result.stdout + result.stderr))
                    if scope == "dns":
                        for service in (dns_server, dns_resolver):
                            result = subprocess.run(docker + ["logs", service],
                                                    capture_output=True, timeout=5)
                            logs.append((service, result.stdout + result.stderr))
                    for label, output in logs:
                        if output:
                            print(f"acme-recovery-diagnostic: stage={label}\n"
                                  + diagnostic(output)[-3000:], file=sys.stderr, flush=True)
                    print(diagnostic((node / "daemon.log").read_bytes())[-2000:],
                          file=sys.stderr, flush=True)
                # 此 daemon 只属于本次测试，同时回收超时命令可能留下的临时容器。
                running = command(docker + ["ps", "-aq"]).decode().split()
                if running:
                    command(docker + ["rm", "-f", *running], timeout=30)
                owned_volumes = command(docker + ["volume", "ls", "-q"]).decode().split()
                if owned_volumes:
                    command(docker + ["volume", "rm", *owned_volumes], timeout=30)
                networks = command(docker + ["network", "ls", "--format", "{{.Name}}"]).splitlines()
                if network.encode() in networks:
                    command(docker + ["network", "rm", network], timeout=15)
                assert not command(docker + ["ps", "-aq"]).strip()
                assert not command(docker + ["volume", "ls", "-q"]).strip()
        finally:
            if cron is not None:
                cron.send_signal(signal.SIGCONT)
                stop(cron)
            if daemon is not None:
                stop(daemon)
            # daemon 退出后回收本节点的命名空间挂载，再删除私有运行目录。
            mounts = json.loads(command(["findmnt", "--json", "--list", "--output", "TARGET"]))
            owned_mounts = [Path(row["target"]) for row in mounts["filesystems"]
                            if Path(row["target"]).is_relative_to(node)]
            for mounted in sorted(owned_mounts, key=lambda path: len(path.parts), reverse=True):
                command(["umount", "--lazy", str(mounted)])
            release_fixture = node.parent / "recovery-release"
            if scope in ("webroot", "alpn", "dns") and release_fixture.exists():
                shutil.rmtree(release_fixture)
            assert node.parent == Path("/n") and node.name.startswith(".tmp-acme-recovery-")
            shutil.rmtree(node)
PY
