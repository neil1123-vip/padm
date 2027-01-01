#!/usr/bin/env python3
import hashlib
import json
import os
from pathlib import Path
import runpy
import stat
import sys
import time
from types import SimpleNamespace


project = Path(__file__).resolve().parents[3]
base = Path.cwd()
root = base / "bridge"
deployment = root / "deployment"
docker = ["docker", "--host", os.environ["DOCKER_HOST"]]
shared = SimpleNamespace(**runpy.run_path(str(project / "docker/tests/control-two-deployment-real.py")))
command = shared.command
domain = "reboot.padm.test"
port = 35466
origin = "192.0.0.33"
token = "0" * 16
account = shared.identity(20)
account_uuid = shared.identity(30)
certificate = root / "secrets/tls" / f"{domain}.crt"
boot_id = Path("/proc/sys/kernel/random/boot_id").read_text().strip()
node = {"path": root, "enter": [], "docker": docker, "env": os.environ.copy(), "traffic_origin": origin}


def preflight():
    assert base == Path("/var/lib/padm-native-acceptance/work") and os.geteuid() == 0, "工作目录或用户不符"
    endpoint = base / "bridge.sock"
    assert docker[-1] == f"unix://{endpoint}" and endpoint.is_socket() and not endpoint.is_symlink(), "专用 socket 不符"
    assert os.readlink("/proc/self/ns/net") != os.readlink("/proc/1/ns/net"), "拒绝使用 PID 1 的网络命名空间"
    info = json.loads(command(docker + ["info", "--format", "{{json .}}"]))
    assert Path(info["DockerRootDir"]).resolve() == base / "data-bridge", "daemon 数据目录不符"
    assert info["OSType"] == "linux" and "name=rootless" not in info["SecurityOptions"], "须使用 rootful Linux daemon"
    for family in ("-4", "-6"):
        assert not command(["ip", family, "route", "show", "table", "all", "default"]).strip(), "隔离网络仍有默认路由"
    assert "172.31.0.1/24" in command(["ip", "-4", "addr", "show", "dev", "docker0"]).decode(), "docker0 网桥地址不符"
    path = base / "node-images.json"
    assert path.is_file() and not path.is_symlink(), "缺少本地镜像清单"
    images = json.loads(path.read_text(encoding="utf-8-sig"))
    assert set(images) == {"xray", "sing-box", "nginx", "ops", "net"}, "本地镜像清单不完整"
    for name, item in images.items():
        actual, = json.loads(command(docker + ["image", "inspect", item["reference"]]))
        assert actual["Id"] == item["image_id"], f"{name} 镜像 ID 不符"
        assert actual["Descriptor"]["digest"] == item["reference"].split("@", 1)[1], f"{name} 镜像摘要不符"
    return info["ID"], images


def prepare(images):
    assert not command(docker + ["ps", "-aq"]).strip(), "专用 daemon 中有其他容器"
    root.mkdir(mode=0o700)
    for name in ("tmp", "private", "secrets/tls", "secrets/net/wireguard"):
        (root / name).mkdir(parents=True, mode=0o700)
    key = certificate.with_suffix(".key")
    command(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-subj", f"/CN={domain}",
             "-addext", f"subjectAltName=DNS:{domain}", "-keyout", str(key), "-out", str(certificate)])
    for path in (certificate, key):
        path.chmod(0o600)
    specification = {
        "schema_version": 3,
        "release": {"version": "3.15.0", "manifest_sha256": "1" * 64,
                    "signature_identity": "local-test-only-not-release-verified"},
        "core": {"type": "xray", "secondary_type": None, "protocols": [{
            "id": 21, "core": "xray", "listener_id": "entry-ws", "server": domain, "public_port": port,
            "address_families": ["ipv4"], "name": "reboot-vless-ws", "uuid": shared.identity(10),
            "websocket": {"domain": domain, "path": "reboot-test", "backend_port": 31297, "tls_port": 8443}}]},
        "tls": {"domain": domain}, "subscription": {"enabled": True, "token": token},
        "site": {"mode": "default"}, "images": {name: image["reference"] for name, image in images.items()},
        "host_integrations": [], "accounts": [{"id": account, "name": "reboot-account", "enabled": True,
            "uuid": account_uuid, "password": "Local.-~@+=:Secret:Reboot", "shadowsocks_password": None,
            "listeners": ["entry-ws"]}],
    }
    shared.save(root / "spec.json", specification)


def service_state(images):
    expected = {"xray": images["xray"]["image_id"], "nginx": images["nginx"]["image_id"],
                "subscription": images["ops"]["image_id"]}
    deadline = time.monotonic() + 100
    while True:
        identifiers = command(docker + ["ps", "-aq"]).decode().split()
        assert len(identifiers) == len(expected), f"三项受管容器数量不符：{identifiers}"
        result = {}
        for item in json.loads(command(docker + ["inspect", *identifiers])):
            labels = item["Config"]["Labels"]
            name = labels["com.docker.compose.service"]
            assert labels["com.docker.compose.project"] == "padm-docker" and name not in result, "容器归属不符"
            assert labels["com.docker.compose.project.working_dir"] == str(deployment), name
            config = item["HostConfig"]
            assert item["Image"] == expected[name] and config["RestartPolicy"]["Name"] == "unless-stopped", name
            state = item["State"]
            result[name] = {"id": item["Id"], "image_id": item["Image"], "started_at": state["StartedAt"],
                            "running": state["Running"], "health": state.get("Health", {}).get("Status"),
                            "network_mode": config["NetworkMode"], "port_bindings": config["PortBindings"]}
        if all(item["running"] and item["health"] == "healthy" for item in result.values()):
            return result
        assert time.monotonic() < deadline, f"受管容器未全部恢复健康：{result}"
        time.sleep(0.5)


def file_metadata(path):
    metadata = path.lstat()
    result = {"mode": stat.S_IMODE(metadata.st_mode), "uid": metadata.st_uid, "gid": metadata.st_gid}
    if path.is_symlink():
        return result | {"link": str(path.readlink())}
    if path.is_dir():
        return result | {"type": "directory"}
    assert path.is_file(), f"受管配置中出现特殊文件：{path}"
    return result | {"sha256": hashlib.sha256(path.read_bytes()).hexdigest()}


def config_state():
    tracked = ("mode", "deployment.json", "compose.json", "images.env", "config", "secrets/tls", "data/static",
               "data/subscription", ".bundles", "bundle")
    result = {}
    for name in tracked:
        path = deployment / name
        paths = [path, *sorted(path.rglob("*"))] if not path.is_symlink() and path.is_dir() else [path]
        result.update({str(item.relative_to(deployment)): file_metadata(item) for item in paths})
    return result


def assert_services_restarted(previous, current):
    assert previous.keys() == current.keys(), "服务集合变化"
    for name, state in current.items():
        prior = previous[name]
        assert state["started_at"] > prior["started_at"], f"{name} 启动时间未更新"
        assert state == prior | {"started_at": state["started_at"]}, f"{name} 容器身份、镜像或网络变化"


def totals():
    ledger = json.loads((deployment / "data/traffic/state.json").read_text())
    return {name: ledger["accounts"][account][name] for name in ("upload", "download")}


def traffic(images):
    shared.cli(node, "validate")
    options = ["curl", "-fsS", "--noproxy", "*", "--max-time", "8", "--cacert", str(certificate),
               "--resolve", f"{domain}:{port}:127.0.0.1"]
    address = f"https://{domain}:{port}"
    website = command(options + [address + "/"])
    assert b"<h1>Welcome</h1>" in website, "严格 TLS 站点探测未读到预期正文"
    subscription = command(options + [f"{address}/subscriptions/{token}"])
    assert f"vless://{account_uuid}@{domain}:{port}?".encode() in subscription, "订阅缺少验收账号入口"
    assert subscription == (deployment / "data/subscription" / token).read_bytes(), "线上订阅内容与受管文件不符"
    # 只有显式挂载的公开证书和客户端配置需要给客户端容器读取。
    client = root / "client"
    client.mkdir(exist_ok=True)
    client.chmod(0o755)
    ca = client / "ca.crt"
    ca.write_bytes(certificate.read_bytes())
    ca.chmod(0o644)
    # 与 ACME 恢复回归一致，源站地址只在隔离空间生效，避开私网目的地址策略。
    command(["ip", "addr", "add", f"{origin}/32", "dev", "lo"])
    shared.traffic(node, images["sing-box"]["reference"])
    return {"website_sha256": hashlib.sha256(website).hexdigest(),
            "subscription_sha256": hashlib.sha256(subscription).hexdigest(), "ledger": totals()}


def main():
    phase = sys.argv[1]
    assert phase in {"prepare", "before", "after"} or phase == "daemon" and Path("/.dockerenv").exists()
    engine_id, images = preflight()
    if phase == "prepare":
        prepare(images)
        return

    assert root.is_dir() and not root.is_symlink() and root.stat().st_uid == 0, "夹具根归属不明"
    assert deployment.is_dir() and not deployment.is_symlink(), "夹具部署不存在或归属不明"
    before = root / "before.json"
    after = root / "after.json"
    assert not after.exists() and not after.is_symlink(), "重启证据已存在"
    if phase == "before":
        assert not before.exists() and not before.is_symlink(), "重启基线已存在"
        probe = traffic(images)
        state = {"boot_id": boot_id, "engine_id": engine_id, "images": images,
                 "services": service_state(images), "config": config_state(), "probe": probe}
        shared.save(before, state)
    else:
        assert before.is_file() and not before.is_symlink(), "重启前证据缺失"
        prior = json.loads(before.read_text())
        if phase == "after":
            assert boot_id != prior["boot_id"], "boot ID 未变化，未发生整机重启"
        else:
            assert boot_id == prior["boot_id"], "daemon 回归期间发生整机重启"
        assert engine_id == prior["engine_id"] and images == prior["images"], "daemon 数据或镜像发生变化"
        # 先读取现有容器身份，避免后续流量探针产生的临时容器干扰恢复证据。
        services = service_state(images)
        assert_services_restarted(prior["services"], services)
        config = config_state()
        changes = sorted(key for key in config.keys() | prior["config"].keys()
                         if config.get(key) != prior["config"].get(key))
        assert not changes, f"重启修改了受管配置或权限：{changes}"
        assert totals() == prior["probe"]["ledger"], "流量账本内容未保留"
        probe = traffic(images)
        for key in ("website_sha256", "subscription_sha256"):
            assert probe[key] == prior["probe"][key], f"重启前后服务响应变化：{key}"
        assert all(probe["ledger"][key] > prior["probe"]["ledger"][key] for key in probe["ledger"]), "重启后流量未累计"
        if phase == "after":
            shared.save(after, {"boot_id": boot_id, "engine_id": engine_id, "images": images,
                                "services": services, "config": config, "probe": probe})
    print(f"native-reboot-bridge-{phase}-ok", flush=True)


if __name__ == "__main__":
    main()
