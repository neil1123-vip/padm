#!/usr/bin/env python3
"""只在仓库离线特权回归容器中执行，不操作宿主 systemd。"""
from contextlib import contextmanager, ExitStack, redirect_stderr
from io import StringIO
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time
from unittest import TestCase
from unittest.mock import patch

import run


def controls():
    check = TestCase()
    state = {"id": "0" * 16, "phase": "ready", "before": run.boot(), "deadline": time.time() + 60}
    for stale, reason in ((state, "新启动"), (state | {"before": "other", "deadline": 0}, "重启窗口")):
        with check.assertRaisesRegex(RuntimeError, reason):
            run.run(stale)
    unit = Path(run.UNIT.name)
    unit.write_text(run.service(state))
    run.call("systemd-analyze", "verify", "--man=no", str(unit.resolve()))
    link = Path("enabled.service")
    loaded = {"DropInPaths": "", "FragmentPath": str(unit.resolve()), "NeedDaemonReload": "no"}
    with patch.object(run, "UNIT", unit.resolve()), patch.object(run, "LINK", link), \
            patch.object(run, "call") as enabled, patch.object(run, "prop", side_effect=lambda _, key: loaded[key]):
        enabled.return_value.returncode = 0
        link.symlink_to(run.UNIT)
        assert run.armed(state)
        enabled.return_value.returncode = 1
        assert not run.armed(state)
        enabled.return_value.returncode = 0
        link.unlink()
        assert not run.armed(state)
        link.symlink_to("other.service")
        assert not run.armed(state)
        link.unlink()
    with patch.object(run, "call") as command, patch.object(run, "disarm") as disarm, \
            patch.object(run, "timer") as timer, patch.object(run, "verify_kit", return_value="kit"), \
            patch.object(run, "wait_native"), patch.object(run, "host_network", return_value="network"), \
            patch.object(run, "fingerprint", return_value="backup"):
        command.return_value.stdout = "stopping"
        run.finish(state)
        assert not run.REPORT.exists()

        state.update(maintenance_boot=run.boot(), backup="backup", network="network", kit="kit")
        resumed = state | {"before": "old", "maintenance_boot": "old"}
        with patch.object(run, "preflight", side_effect=RuntimeError("独占失败")), \
                patch.object(run, "stop_nodes") as stop:
            with check.assertRaisesRegex(RuntimeError, "独占失败"):
                run.run(resumed)
            run.finish(run.read_state())
            stop.assert_not_called()
            assert not any("stop" in c.args for c in command.call_args_list)

        expired = state | {"phase": "starting"}
        timer.return_value.returncode = 0
        with patch.object(run, "preflight"), patch.object(run, "prop", return_value="inactive"), \
                patch.object(run, "start_node", return_value=123), patch.object(run, "probe") as probe, \
                patch.object(run.time, "monotonic", side_effect=[0, 601]):
            run.run(expired)
        assert run.read_state()["phase"] == "expired"
        assert [c.args for c in probe.call_args_list] == [(n, 123, "before") for n in run.NODES]
        command.reset_mock()
        with patch.object(run, "stop_nodes"):
            run.finish(expired)
        assert run.read_state()["phase"] == "aborted" and run.read_state()["restored"]
        assert [c.args[-1] for c in command.call_args_list if "start" in c.args] == list(run.NATIVE)

        def timeout(*args, **kwargs):
            if "stop" in args and args[-1] == run.node_unit(state, "bridge"):
                raise subprocess.TimeoutExpired(args, kwargs["timeout"])

        def properties(name, key):
            return {"LoadState": "loaded", "Description": name, "Transient": "yes", "DropInPaths": ""}[key]

        command.reset_mock()
        command.side_effect = timeout
        timer.reset_mock()
        disarm.side_effect = RuntimeError("模拟主单元归属变化")
        with patch.object(run, "prop", properties), redirect_stderr(StringIO()) as errors, \
                check.assertRaisesRegex(RuntimeError, "restore"):
            run.finish(expired)
        assert "timed out" in errors.getvalue()
        assert run.read_state()["errors"] == ["docker", "units"]
        assert {c.args[-1] for c in command.call_args_list if "stop" in c.args} == {
            run.node_unit(state, n) for n in run.NODES}
        assert [c.args[-1] for c in command.call_args_list if "start" in c.args] == list(run.NATIVE)
        timer.assert_called_once_with("cleanup")
        command.side_effect = disarm.side_effect = None
        with patch.object(run, "stop_nodes"):
            run.finish(run.read_state())
            assert run.read_state()["restored"] and run.read_state()["phase"] == "aborted"
            for natural, expected in ((False, "partial"), (True, "passed")):
                run.finish(state | {"phase": "checked", "before": "old", "after": run.boot(), "persistent": True,
                                    "bridge": "verified", "tun": "verified", "natural": natural})
                assert run.read_state()["phase"] == expected
    print("reboot-controls-ok", flush=True)


@contextmanager
def exercise(node, restart=False):
    docker = ["docker", "--host", f"unix://{run.WORK}/{node}.sock"]
    with open(f"{node}.log", "ab") as log:
        proc = subprocess.Popen(["unshare", "--net", "--mount", "--propagation", "private",
                                 "dockerd", *run.daemon_args(node)],
                                stdout=log, stderr=subprocess.STDOUT)
        try:
            for _ in range(160):
                assert proc.poll() is None, Path(f"{node}.log").read_text()[-2000:]
                if run.call(*docker, "info", capture_output=True, check=False).returncode == 0:
                    break
                time.sleep(0.25)
            else:
                raise RuntimeError("隔离 daemon 启动超时")
            ns = ["nsenter", "-t", str(proc.pid), "-n"]
            run.call(*ns, "ip", "link", "set", "lo", "up")
            if not restart:
                run.call(*docker, "load", "-i", "/node-images.tar")
                run.probe(node, proc.pid, "before")
            try:
                run.probe(node, proc.pid, "after", stderr=subprocess.PIPE, text=True)
            except subprocess.CalledProcessError as error:
                reason = "boot ID 未变化，未发生整机重启" if node == "bridge" else "宿主 boot ID 未改变"
                assert error.returncode == 1 and reason in error.stderr, error.stderr
                assert not Path(node, "after.json").exists() and not Path(node, "after.ok").exists()
            else:
                raise AssertionError("同一次开机误报通过")
            if restart:
                run.probe(node, proc.pid, "daemon")
                assert not Path(node, "after.json").exists() and not Path(node, "after.ok").exists()
            print(f"reboot-fixture-ok {node} restart={restart} same-boot=rejected", flush=True)
            yield proc.pid
        except Exception:
            for path in [Path(node, name) for name in ("seed.log", "build.log", "before.log", "daemon.log")]:
                if path.exists():
                    print(path.read_text()[-1800:], file=sys.stderr)
            raise
        finally:
            proc.terminate()
            proc.wait(timeout=45)


if __name__ == "__main__":
    assert Path("/.dockerenv").exists() and Path("/node-images.tar").is_file()
    assert not Path("/run/docker.sock").exists() and not run.BASE.exists()
    os.umask(0o077)
    run.BASE.mkdir()
    run.call("mount", "--bind", "/n", run.BASE)
    run.WORK.mkdir()
    os.chdir(run.WORK)
    shutil.copyfile("/node-images.json", "node-images.json")
    run.KIT = Path("/usr/local")
    for name in ("timer", "tun", "bridge"):
        run.call("bash", "-n", run.HERE / f"{name}.sh")
    run.call("bash", run.HERE / "timer-cleanup-test.sh")
    controls()
    with ExitStack() as stack:
        with exercise("bridge"), exercise("tun") as pid:
            # 保留旧命名空间的引用，防止内核在同一次开机内复用其编号。
            stack.enter_context(open(f"/proc/{pid}/ns/net", "rb"))
        with exercise("bridge", True), exercise("tun", True):
            pass
