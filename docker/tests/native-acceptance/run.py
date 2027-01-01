#!/usr/bin/env python3
"""原生 Linux 重启验收。脚本不发起重启。"""
import argparse
from concurrent.futures import ThreadPoolExecutor
import fcntl
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import secrets
import shutil
import stat
import subprocess
import sys
import time

KIT = Path("/root/padm-native-acceptance")
HERE = Path(__file__).resolve().parent
BASE = Path("/var/lib/padm-native-acceptance")
WORK = BASE / "work"
REPORT = BASE / "report.json"
UNIT = Path("/etc/systemd/system/padm-native-acceptance.service")
LINK = UNIT.parent / "multi-user.target.wants" / UNIT.name
NATIVE = ("nginx.service", "sing-box.service", "padm-subscription-control.service")
NODES = ("bridge", "tun")
PATH = "/usr/sbin:/usr/bin:/sbin:/bin"
BOOT = Path("/proc/sys/kernel/random/boot_id")


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


def private(folder):
    info = folder.lstat()
    require(folder.resolve() == folder and stat.S_ISDIR(info.st_mode) and info.st_uid == 0
            and stat.S_IMODE(info.st_mode) == 0o700, f"须为 root 专有的 0700 目录 {folder}")


def call(*args, check=True, **kwargs):
    return subprocess.run(args, check=check, **kwargs)


def output(*args):
    return subprocess.check_output(args, text=True, timeout=5).strip()


def ctl(*args):
    return output("systemctl", *args)


def prop(name, key):
    return ctl("show", "-p", key, "--value", name)


def save(state, **updates):
    state.update(updates, updated=int(time.time()))
    path = REPORT.with_suffix(".tmp")
    with path.open("w") as stream:
        json.dump(state, stream, indent=2, ensure_ascii=False)
        stream.write("\n")
        stream.flush()
        os.fsync(stream.fileno())
    path.replace(REPORT)
    fd = os.open(BASE, os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def boot():
    return BOOT.read_text().strip()


def verify_kit():
    private(KIT)
    require(HERE == KIT / "src/docker/tests/native-acceptance", "离线包须解压到 /root/padm-native-acceptance")
    call("sha256sum", "--check", "--strict", "--quiet", "SHA256SUMS", cwd=KIT)
    revision = (KIT / "REVISION").read_text().strip()
    require(re.fullmatch("[0-9a-f]{40}", revision), "无效的源码提交")
    return hashlib.sha256((KIT / "SHA256SUMS").read_bytes()).hexdigest()


def preflight():
    require(sys.version_info >= (3, 11), "需要 Python 3.11 或以上版本")
    for tool in ("ip", "ss", "nft", "nsenter", "jq", "tar", "gzip", "openssl", "curl", "iptables",
                 "systemctl", "systemd-run", "systemd-analyze", "flock", "pgrep", "nginx", "unshare", "findmnt"):
        require(shutil.which(tool), f"缺少 {tool}")
    require("HTTP2" in output("curl", "--version") and Path("/dev/net/tun").is_char_device(),
            "需要支持 HTTP/2 的 curl 和 /dev/net/tun")
    require(not any(os.path.lexists(p) for p in ("/run/docker.sock", "/etc/docker/daemon.json",
            "/etc/padm-docker", "/run/docker", "/run/containerd")) and
            call("pgrep", "-x", "dockerd|containerd", check=False).returncode == 1,
            "需要独占 Docker 环境，检测到已有部署、运行目录或配置")
    require(shutil.disk_usage(BASE).free > 3 * 1024**3, "可用空间不足 3 GiB")
    for service in NATIVE:
        require(ctl("is-enabled", service) == "enabled" and ctl("is-active", service) == "active",
                f"原生服务必须已启用并在线 {service}")
    call("nginx", "-t")
    call("unshare", "--net", "nft", "list", "tables")


def fingerprint(archive):
    # 合成稳定归档以比对内容、链接及权限，忽略日志时间等元数据。
    paths = ["etc/padm", "etc/nginx", "usr/bin/padm", "etc/systemd/system", "var/spool/cron"]
    if Path("/etc/wireguard").exists():
        paths.append("etc/wireguard")
    call("tar", "--sort=name", "--mtime=@0", "--numeric-owner", "--exclude=etc/systemd/system/padm-native-acceptance*",
         "--exclude=etc/systemd/system/*.wants/padm-native-acceptance*",
         "-cf", archive, "-C", "/", *paths)
    with archive.open("rb") as stream:
        digest = hashlib.file_digest(stream, "sha256").hexdigest()
    call("tar", "-tf", archive, stdout=subprocess.DEVNULL)
    return digest


def host_network():
    # 仅保存摘要，不把业务地址、监听端口和路由写入报告。
    listeners = sorted(row.split()[3] for row in output("ss", "-Hntl").splitlines())
    data = [listeners, output("ip", "rule"), output("ip", "route"), output("nft", "list", "tables"),
            Path("/proc/sys/net/ipv4/ip_forward").read_text()]
    return hashlib.sha256(json.dumps(data).encode()).hexdigest()


def timer(action, check=True):
    return call("bash", HERE / "timer.sh", action, cwd=WORK, check=check,
                timeout=25 if action == "cleanup" else 90, capture_output=not check)


def daemon_args(node):
    extra = (["--bridge=none", "--iptables=false", "--ip6tables=false", "--ip-forward=false",
              "--ip-masq=false"] if node == "tun" else ["--bip=172.31.0.1/24", "--dns=172.31.0.1"])
    return ["--host", f"unix://{WORK}/{node}.sock", "--group", "root",
            "--data-root", str(WORK / f"data-{node}"), "--exec-root", str(WORK / f"run-{node}"),
            "--pidfile", str(WORK / f"{node}.pid"), "--feature", "containerd-snapshotter=true",
            "--storage-driver", "overlayfs", *extra]


def node_unit(state, node):
    return f"padm-native-acceptance-{state['id']}-{node}.service"


def start_node(state, node, first):
    name = node_unit(state, node)
    require(prop(name, "LoadState") == "not-found", f"测试单元已存在 {name}")
    call("systemd-run", "--unit", name, "--description", name, "-p", "PrivateNetwork=yes",
         "-p", "Delegate=yes", "-p", "Type=notify", "-p", "KillMode=mixed", "-p", "TimeoutStartSec=50",
         "-p", "TimeoutStopSec=30",
         "--setenv", f"PATH={KIT}/bin:{PATH}", KIT / "bin/dockerd", *daemon_args(node))
    pid = int(prop(name, "MainPID"))
    require(pid > 1 and os.readlink(f"/proc/{pid}/ns/net") != os.readlink("/proc/1/ns/net"),
            "daemon 未进入独立网络空间")
    call("nsenter", "-t", str(pid), "-n", "ip", "link", "set", "lo", "up")
    if first:
        call(KIT / "bin/docker", "--config", WORK / ".docker", "--host", f"unix://{WORK}/{node}.sock",
             "load", "-i", KIT / "images.tar")
    return pid


def probe(node, pid, phase, **kwargs):
    config = WORK / ".docker"
    if not (config / "cli-plugins").exists():
        config.mkdir(mode=0o700, exist_ok=True)
        (config / "cli-plugins").symlink_to(KIT / "libexec/docker/cli-plugins")
    call("nsenter", "-t", str(pid), "-n", "bash", HERE / f"{node}.sh", phase, cwd=WORK,
         env={"PATH": f"{KIT}/bin:{PATH}", "DOCKER_CONFIG": str(config),
              "DOCKER_HOST": f"unix://{WORK}/{node}.sock", "HOME": str(WORK), "LANG": "C.UTF-8"}, **kwargs)


def service(state):
    # 无人确认时由进程超时退出。若进程崩溃，systemd 仍执行 ExecStopPost。
    return f"""[Unit]
Description=padm reboot acceptance {state['id']}
After=network.target
RequiresMountsFor={KIT} {WORK}
[Service]
Type=exec
ExecStart=/usr/bin/python3 -I {HERE}/run.py run
ExecStopPost=/usr/bin/python3 -I {HERE}/run.py finish
RuntimeMaxSec=20min
TimeoutStopSec=180s
StandardOutput=append:{WORK}/run.log
StandardError=inherit
UMask=0077
[Install]
WantedBy=multi-user.target
"""


def owned(state):
    return (not UNIT.is_symlink() and UNIT.is_file() and UNIT.stat().st_uid == 0
            and UNIT.read_text() == service(state) and not prop(UNIT.name, "DropInPaths")
            and prop(UNIT.name, "FragmentPath") in ("", str(UNIT)))


def armed(state):
    # 运行中的服务也可能已被禁用，此时重启后无法续接。
    return (LINK.is_symlink() and LINK.readlink() == UNIT and owned(state)
            and prop(UNIT.name, "NeedDaemonReload") == "no"
            and call("systemctl", "is-enabled", "--quiet", UNIT.name, check=False, timeout=5).returncode == 0)


def install(state):
    require(prop(UNIT.name, "LoadState") == "not-found" and not prop(UNIT.name, "DropInPaths")
            and not os.path.lexists(LINK), "已有同名 systemd 服务或启用链接")
    save(state, phase="installing", before=boot())
    with UNIT.open("x") as stream:
        stream.write(service(state))
        os.fchmod(stream.fileno(), 0o644)
    call("systemctl", "daemon-reload")
    require(owned(state) and prop(UNIT.name, "FragmentPath") == str(UNIT), "systemd 服务归属不符")
    call("systemctl", "enable", UNIT.name)
    require(armed(state), "启动链接或加载状态不符")
    save(state, phase="starting")
    # Type=exec 只等待启动成功，避免 restore 与尚在排队的启动任务竞争。
    call("systemctl", "start", UNIT.name)


def run(state):
    first = state["phase"] == "starting"
    if first:
        require(state["before"] == boot(), "准备期间提前重启")
        save(state, phase="preparing")
    else:
        require(state["phase"] == "ready" and boot() != state["before"], "没有可续接的新启动")
        require(time.time() <= state["deadline"] + 300, "重启窗口已过")
        save(state, phase="checking", after=boot())
    require(verify_kit() == state["kit"], "验收包已变更")
    if not first:
        # 等原本启用的业务正常启动，再进入第二段维护。
        wait_native()
        timer("after")
        save(state, persistent=True)
    preflight()
    if first:
        timer("arm")
        state["natural"] = timer("natural", False).returncode == 0
        state["network"] = host_network()
        save(state, backup=fingerprint(WORK / "native.tar"))
    else:
        require(fingerprint(WORK / "current.tar") == state["backup"], "原生配置在重启后变化")
    save(state, maintenance_boot=boot())
    call("systemctl", "stop", *NATIVE)
    for name in NATIVE:
        require(prop(name, "ActiveState") == "inactive", f"业务未暂停 {name}")
    for node in NODES:
        pid = start_node(state, node, first)
        probe(node, pid, "before" if first else "after")
        save(state, **{node: "ready" if first else "verified"})
    if first:
        save(state, phase="ready", deadline=int(time.time()) + 600)
        # 只接受管理员在外部发起的重启。墙钟或单调时钟到期均结束窗口。
        end = time.monotonic() + 600
        while time.time() < state["deadline"] and time.monotonic() < end:
            time.sleep(1)
        save(state, phase="expired")
    else:
        save(state, phase="checked", tun_recovery="manual-test-only",
             tun_refusal=(WORK / "tun/refusal").read_text().strip())


def wait_native():
    deadline = time.monotonic() + 45
    while time.monotonic() < deadline:
        if all(prop(name, "ActiveState") == "active" for name in NATIVE):
            return
        time.sleep(1)
    raise RuntimeError("原业务未全部恢复")


def stop_nodes(state):
    def stop(node):
        name = node_unit(state, node)
        if prop(name, "LoadState") == "not-found":
            return
        require(prop(name, "Description") == name and prop(name, "Transient") == "yes"
                and not prop(name, "DropInPaths"), f"保留归属不明的服务 {name}")
        call("systemctl", "stop", name, timeout=40)

    # 两个停止请求相互独立，给 ExecStopPost 留出恢复原业务的时间。
    with ThreadPoolExecutor(max_workers=len(NODES)) as pool:
        jobs = [pool.submit(stop, node) for node in NODES]
        for job in jobs:
            job.result()
    for path in ("/run/docker/plugins", "/run/docker", "/run/containerd/s", "/run/containerd"):
        directory = Path(path)
        if directory.is_dir():
            require(directory.resolve() == directory, f"运行目录归属变化 {path}")
            directory.rmdir()


def disarm(state):
    if os.path.lexists(UNIT):
        require(owned(state), "拒绝删除不属于本轮的服务")
        if os.path.lexists(LINK):
            require(LINK.readlink() == UNIT, "启动链接已变更")
            LINK.unlink()
        UNIT.unlink()
        call("systemctl", "daemon-reload", timeout=10)
    require(not os.path.lexists(LINK), "启动链接仍存在")


def finish(state):
    # 正常关机时 systemd 自行停止两个临时 daemon，下一次启动才消费 ready。
    if state["phase"] == "ready" and state["before"] == boot():
        try:
            result = call("systemctl", "is-system-running", check=False, capture_output=True, text=True, timeout=5)
            if result.stdout.strip() == "stopping":
                return
        except (OSError, subprocess.TimeoutExpired) as exc:
            print(f"无法确认关机状态，继续恢复原业务 {exc}", file=sys.stderr)
    original = state.get("last_phase", state["phase"])
    errors = []

    def attempt(task, fn):
        try:
            fn()
        except Exception as exc:
            print(f"{task} 失败 {exc}", file=sys.stderr)
            errors.append(task)

    # 新开机的 Docker 独占预检通过之前，不触碰新系统中的 /run 目录。
    if state.get("maintenance_boot") == boot():
        attempt("docker", lambda: stop_nodes(state))
    if state.get("maintenance_boot"):
        # 清理失败也必须尝试恢复原业务，绝不把备份直接覆盖到已变化的业务配置上。
        for name in NATIVE:
            attempt(name, lambda: call("systemctl", "start", "--no-block", name, timeout=5))
        attempt("native", wait_native)
        attempt("nginx", lambda: call("nginx", "-t", timeout=10))
    if "before" in state:
        attempt("units", lambda: disarm(state))
    attempt("timers", lambda: timer("cleanup"))
    if state.get("maintenance_boot"):
        attempt("files", lambda: require(fingerprint(WORK / "current.tar") == state["backup"], "配置不一致"))
        attempt("network", lambda: require(host_network() == state["network"], "监听或网络不一致"))
    complete = (original == "checked" and state.get("persistent") and state.get("after")
                and state["after"] != state["before"] and all(state.get(n) == "verified" for n in NODES))
    phase = "passed" if complete and state.get("natural") else "partial" if complete else "aborted"
    save(state, phase="restore-failed" if errors else phase, last_phase=original,
         restored=not errors, errors=errors, finished=int(time.time()))
    require(not errors, "请检查报告和备份，解决冲突后使用 restore 重试")


def read_state():
    state = json.loads(REPORT.read_text())
    require(re.fullmatch("[a-f0-9]{16}", state["id"]), "状态标识无效")
    return state


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["stage", "status", "prepare", "restore", "cleanup", "run", "finish"])
    action = parser.parse_args().action
    require(os.getuid() == 0 and platform.machine() == "x86_64" and not Path("/.dockerenv").exists()
            and Path("/proc/1/comm").read_text().strip() == "systemd", "需要原生 Linux amd64 和 systemd")
    os.umask(0o077)
    internal = action in ("run", "finish")
    invocation = os.environ.get("INVOCATION_ID")
    os.environ.clear()
    os.environ.update(PATH=PATH, LANG="C.UTF-8", HOME="/root")
    if action == "stage":
        BASE.mkdir(mode=0o700, exist_ok=True)
    private(BASE)
    if action == "status":
        state = read_state()
        if state["phase"] == "staged":
            state["natural"] = timer("natural", False).returncode == 0
        if state["phase"] == "ready":
            state["can_reboot"] = (boot() == state["before"] and time.time() < state["deadline"]
                                   and prop(UNIT.name, "ActiveState") == "active" and armed(state))
        print(json.dumps(state, ensure_ascii=False, indent=2))
        return
    if internal:
        private(WORK)
        state = read_state()
        require(invocation and invocation == prop(UNIT.name, "InvocationID"),
                "内部动作只能由本轮 systemd 单元调用")
        if action == "run":
            require(armed(state), "服务归属、启用或加载状态变化")
            run(state)
        else:
            finish(state)
        return
    with (BASE / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if action == "stage":
            kit = verify_kit()
            preflight()
            WORK.mkdir(mode=0o700)
            state = {"id": secrets.token_hex(8), "kit": kit, "revision": (KIT / "REVISION").read_text().strip()}
            save(state, phase="staging")
            try:
                shutil.copyfile(KIT / "node-images.json", WORK / "node-images.json")
                timer("install")
            except Exception:
                finish(state)
                raise
            save(state, phase="staged")
        else:
            private(WORK)
            state = read_state()
            if action == "prepare":
                require(state["phase"] == "staged" and verify_kit() == state["kit"], "需要本轮 stage")
                install(state)
            elif action == "restore":
                if "before" in state and prop(UNIT.name, "ActiveState") not in ("inactive", "failed"):
                    require(owned(state), "无法确认服务归属")
                    call("systemctl", "stop", UNIT.name)
                state = read_state()
                if not state.get("restored"):
                    finish(state)
            elif action == "cleanup":
                require(state.get("restored") and not os.path.lexists(UNIT) and not os.path.lexists(LINK),
                        "须先成功恢复原业务")
                require(not any(p == str(WORK) or p.startswith(str(WORK) + "/")
                                for p in output("findmnt", "-rn", "-o", "TARGET").splitlines()), "仍存在挂载")
                require(shutil.rmtree.avoids_symlink_attacks, "系统不支持安全目录清理")
                shutil.rmtree(WORK)
        print(f"{state['phase']}  {REPORT}")


if __name__ == "__main__":
    main()
