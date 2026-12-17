#!/usr/bin/env python3
"""灾备归档的真实字节、边界与失败原子性回归。"""

import base64
import copy
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import signal
import stat
import subprocess
import sys
import tarfile
import tempfile
import unittest
import uuid
from unittest import mock


PROJECT_ROOT = Path(__file__).resolve().parents[2]
HELPER = PROJECT_ROOT / "docker/lib/recovery.py"
SPEC = importlib.util.spec_from_file_location("padm_recovery", HELPER)
recovery = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(recovery)
SECRET = b"private-test-marker-never-print"


class RecoveryTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix="padm-recovery-", dir=os.environ["TMPDIR"])
        self.addCleanup(self.directory.cleanup)
        self.base = Path(self.directory.name)
        self.root = self.base / "state"
        self.root.mkdir(mode=0o750)
        for name in recovery.REQUIRED:
            self.put(name, b"docker\n" if name == "mode" else b"{}\n")
        for name in (
            "config/xray/config.json", "config/xray/geo/state.json",
            "config/xray/geo/geoip.dat", "config/xray/geo/geosite.dat",
            "config/control/state.json", "config/share-groups.json",
            "data/traffic/state.json", "data/reality-targets/results.tsv",
            "data/reality-targets/blocked.tsv", "data/control-log/schedule.json",
            "data/subscription/users.base", "data/subscription/token1",
            "data/static/index.html", "secrets/tls/test.example.key",
            "secrets/renewal/test.example/request.json",
            "secrets/renewal/test.example/credentials.env",
            "secrets/control-sync/request.json", "secrets/control-sync/invite.json",
            "secrets/net/wireguard/identity.json", "secrets/net/wireguard/private.key",
            "secrets/net/wireguard/wg-padm.conf",
            "data/acme/tmp.example.com/tmp.example.com.conf",
            "data/acme/log.example.com/log.example.com.key",
            "data/acme/lock.example.com/lock.example.com.key",
        ):
            self.put(name, SECRET)
        self.archive = self.base / "backup with spaces.tar"
        recovery.export_archive(str(self.root), str(self.archive))

    def put(self, name, data, mode=0o600):
        path = self.root / name
        path.parent.mkdir(mode=0o750, parents=True, exist_ok=True)
        path.write_bytes(data)
        path.chmod(mode)
        return path

    def members(self):
        with tarfile.open(self.archive, "r:") as archive:
            return [(copy.copy(info), archive.extractfile(info).read() if info.isfile() else b"")
                    for info in archive]

    def packed(self, members):
        result = io.BytesIO()
        with tarfile.open(fileobj=result, mode="w", format=tarfile.USTAR_FORMAT) as archive:
            for info, data in members:
                archive.addfile(info, io.BytesIO(data) if info.isfile() else None)
        return result.getvalue()

    def rejected(self, data):
        with self.assertRaises((ValueError, OSError, tarfile.TarError)):
            recovery.verify_stream(io.BytesIO(data))

    def assert_no_staging(self):
        self.assertEqual(list(self.base.glob(".padm-recovery-*")), [])

    def test_round_trip_private_archive_and_exact_inputs(self):
        self.assertEqual(stat.S_IMODE(self.archive.stat().st_mode), 0o600)
        before = {path: path.stat() for path in self.root.rglob("*")}
        counts = recovery.verify_archive(str(self.archive))
        self.assertGreater(counts[0], 20)
        self.assertIn(b"\"scope\":\"managed-inputs\"", self.archive.read_bytes())
        members = self.members()
        payload = {info.name: data for info, data in members if info.isfile()}
        for path in recovery.WIREGUARD_FILES:
            self.assertEqual(payload[path], SECRET)
        self.assertEqual(payload["data/acme/tmp.example.com/tmp.example.com.conf"], SECRET)
        self.assertEqual(payload["data/acme/log.example.com/log.example.com.key"], SECRET)
        self.assertEqual(payload["data/acme/lock.example.com/lock.example.com.key"], SECRET)
        for path, info in before.items():
            self.assertEqual(recovery.signature(path.stat()), recovery.signature(info))

    def test_extract_exact_content_private_modes_and_validated_manifest(self):
        stage = self.base / "private stage"
        stage.mkdir(mode=0o700)
        previous_umask = os.umask(0o777)
        try:
            counts = recovery.extract_archive(str(self.archive), str(stage))
        finally:
            os.umask(previous_umask)
        self.assertEqual(counts, recovery.verify_archive(str(self.archive)))
        members = self.members()
        self.assertEqual({str(path.relative_to(stage)) for path in stage.rglob("*")},
                         {info.name for info, _ in members})
        for info, data in members:
            path = stage / info.name
            self.assertEqual(path.stat().st_uid, os.geteuid())
            self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o700 if info.isdir() else 0o600)
            if info.isfile():
                self.assertEqual(path.read_bytes(), data)
        manifest = recovery.read_json((stage / recovery.MANIFEST).read_bytes())
        recovery.validate_manifest(manifest)
        self.assertEqual(manifest["architecture"], {"x86_64": "amd64", "aarch64": "arm64"}[
            recovery.platform.machine()])

    def test_extract_rejects_nonprivate_nonempty_foreign_or_linked_stage(self):
        for kind in ("public", "nonempty", "foreign", "symlink", "parent-link", "missing"):
            with self.subTest(kind=kind):
                stage = self.base / ("stage-" + kind)
                if kind == "missing":
                    destination = stage
                else:
                    stage.mkdir(mode=0o700)
                    destination = stage
                    if kind == "public":
                        stage.chmod(0o750)
                    elif kind == "nonempty":
                        (stage / "sentinel").write_bytes(b"keep-existing")
                    elif kind == "foreign":
                        os.chown(stage, 65534, 65534)
                    elif kind == "symlink":
                        destination = self.base / "stage-alias"
                        destination.symlink_to(stage, target_is_directory=True)
                    else:
                        alias = self.base / "parent-alias"
                        alias.symlink_to(self.base, target_is_directory=True)
                        destination = alias / stage.name
                with self.assertRaises((ValueError, OSError)):
                    recovery.extract_archive(str(self.archive), str(destination))
                if kind != "missing":
                    self.assertEqual([path.name for path in stage.iterdir()],
                                     ["sentinel"] if kind == "nonempty" else [])
                else:
                    self.assertFalse(stage.exists())

    def test_extract_corruption_and_unsafe_members_cannot_publish_manifest_or_escape(self):
        sentinel = self.base / "escape"
        sentinel.write_bytes(b"keep-outside")
        for kind in ("corrupt", "trailer", "traversal", "symlink"):
            with self.subTest(kind=kind):
                stage = self.base / ("unverified-" + kind)
                stage.mkdir(mode=0o700)
                members = self.members()
                if kind == "corrupt":
                    index = next(i for i, (info, _) in enumerate(members) if info.isfile())
                    info, data = members[index]
                    members[index] = info, bytes([data[0] ^ 1]) + data[1:]
                elif kind == "traversal":
                    members.insert(-1, (recovery.tar_info("../escape", False, 1), b"x"))
                elif kind == "symlink":
                    info = recovery.tar_info("data/static/link", False)
                    info.type, info.linkname = tarfile.SYMTYPE, "../../escape"
                    members.insert(-1, (info, b""))
                damaged = self.packed(members)
                if kind == "trailer":
                    damaged += b"unexpected-trailer"
                archive = self.base / ("damaged-" + kind + ".tar")
                archive.write_bytes(damaged)
                archive.chmod(0o600)
                with self.assertRaises((ValueError, OSError, tarfile.TarError)):
                    recovery.extract_archive(str(archive), str(stage))
                self.assertFalse((stage / recovery.MANIFEST).exists())
                self.assertFalse(any(path.is_symlink() for path in stage.rglob("*")))
                self.assertEqual(sentinel.read_bytes(), b"keep-outside")

    def test_extract_changed_archive_cannot_publish_validated_manifest(self):
        stage = self.base / "changed-stage"
        stage.mkdir(mode=0o700)
        original = recovery.verify_stream

        def verify_and_change(source, directory_fd=None):
            result = original(source, directory_fd)
            info = self.archive.stat()
            os.utime(self.archive, ns=(info.st_atime_ns, info.st_mtime_ns + 1_000_000))
            return result

        with mock.patch.object(recovery, "verify_stream", side_effect=verify_and_change):
            with self.assertRaises(ValueError):
                recovery.extract_archive(str(self.archive), str(stage))
        self.assertTrue((stage / "config/spec.json").is_file())
        self.assertFalse((stage / recovery.MANIFEST).exists())

    def test_extract_cli_does_not_disclose_contents(self):
        stage = self.base / "cli-stage"
        stage.mkdir(mode=0o700)
        result = subprocess.run(
            [sys.executable, "-B", str(HELPER), "extract", "--archive", str(self.archive),
             "--directory", str(stage)],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False,
            env={**os.environ, "TMPDIR": str(self.base / "does-not-exist")},
        )
        self.assertEqual(result.returncode, 0, result.stderr.decode())
        self.assertNotIn(SECRET, result.stdout + result.stderr)
        self.assertEqual((stage / "config/xray/config.json").read_bytes(), SECRET)
        self.assertTrue((stage / recovery.MANIFEST).is_file())
        self.assert_no_staging()

    def test_runtime_owned_private_keys_are_preserved(self):
        key = self.root / "secrets/tls/test.example.key"
        os.chown(key, 10001, 10001)
        target = self.base / "runtime.tar"
        recovery.export_archive(str(self.root), str(target))
        self.assertEqual(recovery.verify_archive(str(target)), recovery.verify_archive(str(self.archive)))

    def test_foreign_owned_source_is_rejected(self):
        os.chown(self.root / "secrets/tls/test.example.key", 65534, 65534)
        with self.assertRaises(ValueError):
            recovery.export_archive(str(self.root), str(self.base / "foreign.tar"))
        self.assert_no_staging()

    def test_runtime_state_and_known_acme_transients_are_excluded(self):
        for name in (
            "locks/deployment.lock/pid", "data/net/wireguard/wireguard.state",
            "data/net/wireguard/wg-padm.conf",
            "data/net/.hopping-supervisor/pid", "data/control-source/token",
            "data/acme-webroot/token", "logs/acme/acme.log", "backups/old/spec.json",
            "data/acme/http.header", "data/acme/acme.log", "data/acme/.lock",
        ):
            self.put(name, b"runtime-only-marker")
        target = self.base / "filtered.tar"
        recovery.export_archive(str(self.root), str(target))
        self.assertNotIn(b"runtime-only-marker", target.read_bytes())
        recovery.verify_archive(str(target))

    def test_no_overwrite_and_failure_leaves_no_temp(self):
        self.archive.write_bytes(b"keep-existing")
        with self.assertRaises(FileExistsError):
            recovery.export_archive(str(self.root), str(self.archive))
        self.assertEqual(self.archive.read_bytes(), b"keep-existing")
        self.assert_no_staging()

    def test_rejects_untrusted_output_directory(self):
        public = self.base / "public"
        public.mkdir(mode=0o777)
        public.chmod(0o777)
        with self.assertRaises(ValueError):
            recovery.export_archive(str(self.root), str(public / "backup.tar"))
        self.assertEqual(list(public.iterdir()), [])

    def test_rejects_source_links_special_files_and_unsafe_modes(self):
        source = self.root / "config/xray/config.json"
        for kind in ("symlink", "hardlink", "fifo", "writable", "special", "public-key"):
            with self.subTest(kind=kind):
                source.unlink()
                if kind == "symlink":
                    source.symlink_to(self.root / "config/spec.json")
                elif kind == "hardlink":
                    os.link(self.root / "config/spec.json", source)
                elif kind == "fifo":
                    os.mkfifo(source, 0o600)
                else:
                    source.write_bytes(SECRET)
                    source.chmod({"writable": 0o620, "special": 0o4600, "public-key": 0o644}[kind])
                with self.assertRaises((ValueError, OSError)):
                    recovery.export_archive(str(self.root), str(self.base / "unsafe.tar"))
                source.unlink()
                self.put("config/xray/config.json", SECRET)
                self.assert_no_staging()

    def test_rejects_private_credentials_with_public_read_mode(self):
        key = self.root / "secrets/tls/test.example.key"
        key.chmod(0o644)
        with self.assertRaises(ValueError):
            recovery.export_archive(str(self.root), str(self.base / "public-secret.tar"))
        self.assert_no_staging()

    def test_rejects_symlinked_source_or_output_parent(self):
        alias = self.base / "alias"
        alias.symlink_to(self.root, target_is_directory=True)
        for root, output in ((alias, self.base / "alias.tar"), (self.root, alias / "out.tar")):
            with self.subTest(root=str(root), output=str(output)), self.assertRaises(OSError):
                recovery.export_archive(str(root), str(output))
        self.assert_no_staging()

    def test_changed_source_during_read_is_rejected(self):
        original = recovery.DigestReader.read
        changed = False

        def read_and_change(reader, size):
            nonlocal changed
            data = original(reader, size)
            if not changed:
                changed = True
                self.put("config/spec.json", b'{"changed":true}\n')
            return data

        target = self.base / "changed.tar"
        with mock.patch.object(recovery.DigestReader, "read", read_and_change):
            with self.assertRaises(ValueError):
                recovery.export_archive(str(self.root), str(target))
        self.assertFalse(target.exists())
        self.assert_no_staging()

    def test_new_selected_file_during_read_is_rejected(self):
        original = recovery.DigestReader.read
        changed = False

        def read_and_add(reader, size):
            nonlocal changed
            data = original(reader, size)
            if not changed:
                changed = True
                self.put("data/static/new.txt", b"new")
            return data

        with mock.patch.object(recovery.DigestReader, "read", read_and_add):
            with self.assertRaises(ValueError):
                recovery.export_archive(str(self.root), str(self.base / "new-file.tar"))
        self.assert_no_staging()

    def test_signal_cleans_partial_archive(self):
        with mock.patch.object(recovery.DigestReader, "read", side_effect=SystemExit(143)):
            with self.assertRaises(SystemExit):
                recovery.export_archive(str(self.root), str(self.base / "interrupted.tar"))
        self.assertFalse((self.base / "interrupted.tar").exists())
        self.assert_no_staging()

    def test_rejects_missing_required_source(self):
        (self.root / "config/spec.json").unlink()
        with self.assertRaises(ValueError):
            recovery.export_archive(str(self.root), str(self.base / "missing.tar"))

    def test_rejects_unsupported_static_paths_without_partial_output(self):
        for name in ("data/static/" + "a" * 101 + ".css", "data/static/中文.html"):
            path = self.put(name, b"content")
            with self.subTest(name=name), self.assertRaises(ValueError):
                recovery.export_archive(str(self.root), str(self.base / "unsupported.tar"))
            path.unlink()
            self.assert_no_staging()

    def test_corruption_missing_extra_duplicate_and_reordered_members(self):
        members = self.members()
        for kind in ("corrupt", "missing", "extra", "duplicate", "reordered", "no-manifest"):
            modified = copy.deepcopy(members)
            if kind == "corrupt":
                index = next(i for i, (info, _) in enumerate(modified) if info.isfile())
                info, data = modified[index]
                modified[index] = (info, bytes([data[0] ^ 1]) + data[1:])
            elif kind == "missing":
                modified.pop(0)
            elif kind == "extra":
                modified.insert(-1, (recovery.tar_info("data/static/extra.txt", False, 1), b"x"))
            elif kind == "duplicate":
                modified.insert(-1, copy.deepcopy(modified[0]))
            elif kind == "reordered":
                modified[0], modified[1] = modified[1], modified[0]
            else:
                modified.pop()
            with self.subTest(kind=kind):
                self.rejected(self.packed(modified))

    def test_rejects_unsafe_names_and_tar_extensions_before_payload(self):
        for name, type_code in (
            ("../escape", tarfile.REGTYPE), ("/etc/passwd", tarfile.REGTYPE),
            ("config//spec.json", tarfile.REGTYPE), ("config/./spec.json", tarfile.REGTYPE),
            ("config\\spec.json", tarfile.REGTYPE), ("C:/escape", tarfile.REGTYPE),
            ("config/xray/link", tarfile.SYMTYPE), ("config/xray/link", tarfile.LNKTYPE),
            ("config/xray/fifo", tarfile.FIFOTYPE), ("config/xray/device", tarfile.CHRTYPE),
            ("config/xray/pax", tarfile.XHDTYPE), ("config/xray/sparse", tarfile.GNUTYPE_SPARSE),
        ):
            info = recovery.tar_info(name, False)
            info.type = type_code
            with self.subTest(name=name, type_code=type_code):
                self.rejected(self.packed([(info, b"")]))

    def test_rejects_oversized_member_before_reading_body(self):
        info = recovery.tar_info("config/xray/oversized", False, recovery.MAX_FILE + 1)
        self.rejected(info.tobuf(tarfile.USTAR_FORMAT) + b"\0" * 1024)

    def test_rejects_malformed_manifest(self):
        for kind in ("version", "duplicate-key", "bool-version", "hash", "extra-key", "mode", "missing"):
            members = self.members()
            info, data = members[-1]
            manifest = json.loads(data)
            if kind == "version":
                manifest["schema_version"] = 99
            elif kind == "bool-version":
                manifest["schema_version"] = True
            elif kind == "hash":
                next(entry for entry in manifest["entries"] if entry["type"] == "file")["sha256"] = "0" * 64
            elif kind == "extra-key":
                manifest["run"] = "ignored-command"
            elif kind == "mode":
                next(entry for entry in manifest["entries"] if entry["type"] == "file")["mode"] = 0o666
            elif kind == "missing":
                manifest["entries"] = [entry for entry in manifest["entries"] if entry["path"] != "config/spec.json"]
            encoded = json.dumps(manifest).encode()
            if kind == "duplicate-key":
                encoded = b'{"format":"duplicate",' + encoded[1:]
            info.size = len(encoded)
            members[-1] = info, encoded
            with self.subTest(kind=kind):
                self.rejected(self.packed(members))

    def test_rejects_truncation_nonzero_padding_and_concatenated_archive(self):
        original = self.archive.read_bytes()
        self.rejected(original[:-10240])
        self.rejected(original + original)
        self.rejected(original + b"unexpected-trailer")
        offset = 0
        while True:
            member = tarfile.TarInfo.frombuf(original[offset:offset + 512], "ascii", "strict")
            if member.isfile() and member.size % 512:
                offset += 512 + member.size
                break
            offset += 512 + (member.size + 511) // 512 * 512
        damaged = bytearray(original)
        damaged[offset] = 1
        self.rejected(bytes(damaged))

    def test_verify_file_safety(self):
        for kind in ("symlink", "hardlink", "public"):
            with self.subTest(kind=kind):
                path = self.base / (kind + ".tar")
                if kind == "symlink":
                    path.symlink_to(self.archive)
                elif kind == "hardlink":
                    os.link(self.archive, path)
                else:
                    path.write_bytes(self.archive.read_bytes())
                    path.chmod(0o644)
                with self.assertRaises((ValueError, OSError)):
                    recovery.verify_archive(str(path))
                stage = self.base / ("unsafe-archive-" + kind)
                stage.mkdir(mode=0o700)
                with self.assertRaises((ValueError, OSError)):
                    recovery.extract_archive(str(path), str(stage))
                self.assertEqual(list(stage.iterdir()), [])
                path.unlink()

    def test_verify_cli_is_read_only_and_does_not_disclose_contents(self):
        before = self.base.stat().st_mtime_ns
        result = subprocess.run(
            ["python3", "-B", str(HELPER), "verify", "--archive", str(self.archive)],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False,
            env={**os.environ, "TMPDIR": str(self.base / "does-not-exist")},
        )
        self.assertEqual(result.returncode, 0, result.stderr.decode())
        self.assertNotIn(SECRET, result.stdout + result.stderr)
        self.assertEqual(self.base.stat().st_mtime_ns, before)
        self.assert_no_staging()

    def test_verify_cli_works_without_root_or_docker(self):
        def unprivileged():
            os.setgroups([])
            os.setgid(65534)
            os.setuid(65534)

        # 工作区和 TMPDIR 的上层可能仅限 root，脚本与夹具一起放到可遍历的 /tmp。
        with tempfile.TemporaryDirectory(prefix="padm-recovery-nonroot-", dir="/tmp") as directory:
            Path(directory).chmod(0o711)
            helper = Path(directory) / "recovery.py"
            helper.write_bytes(HELPER.read_bytes())
            helper.chmod(0o644)
            path = Path(directory) / "nonroot.tar"
            path.write_bytes(self.archive.read_bytes())
            path.chmod(0o600)
            os.chown(path, 65534, 65534)
            result = subprocess.run(
                [sys.executable, "-B", str(helper), "verify", "--archive", str(path)],
                stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False,
                env={"PATH": "", "TMPDIR": str(self.base / "missing")},
                preexec_fn=unprivileged,
            )
        self.assertEqual(result.returncode, 0, result.stderr.decode())
        self.assertNotIn(SECRET, result.stdout + result.stderr)
        self.assert_no_staging()

    def test_signal_handler_keeps_exit_status(self):
        with self.assertRaises(SystemExit) as raised:
            recovery.interrupted(signal.SIGTERM, None)
        self.assertEqual(raised.exception.code, 143)


class RealityInputTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix="padm-reality-recovery-",
                                                     dir=os.environ["TMPDIR"])
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.source = self.root / "source"
        self.library = self.source / "data/reality-targets"
        self.library.mkdir(parents=True, mode=0o700)
        for name in recovery.REQUIRED:
            path = self.source / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"docker\n" if name == "mode" else b"{}\n")
            path.chmod(0o600)
        self.destination = self.root / "candidate"
        (self.destination / "data").mkdir(parents=True)
        self.row = ["Example.COM:00443", "Example.COM", "", "custom", "no", "unknown",
                    "AS12345678901234567890", "", "auto_probe", "A", "unknown",
                    "unknown", "unknown", "0", ""]
        self.seal()

    def seal(self):
        archive = self.root / "source.tar"
        if archive.exists():
            archive.unlink()
        recovery.export_archive(str(self.source), str(archive))
        with tarfile.open(archive, "r:") as source:
            path = self.source / recovery.MANIFEST
            path.write_bytes(source.extractfile(recovery.MANIFEST).read())
            path.chmod(0o600)

    def put(self, name, data):
        path = self.library / name
        path.write_bytes(data)
        path.chmod(0o600)
        self.seal()
        return path

    def test_legacy_empty_columns_duplicates_custom_reason_and_exact_private_copy(self):
        old = "\t".join(self.row)
        with_location = "\t".join(self.row + ["Somewhere, Country"])
        with_metadata = "\t".join(self.row + ["München, Germany", "1800489600", "münchen, bayern, germany"])
        with_unknown = "\t".join(self.row + ["", "unknown", "unknown"])
        with_empty_city = "\t".join(self.row + ["", "unknown", ""])
        rows = (old, with_location, with_metadata, with_unknown, with_empty_city, old)
        payload = {"results.tsv": "\n".join(rows).encode(),
                   "blocked.tsv": "blocked.example||自定义原因|说明\n".encode()}
        for name, data in payload.items():
            self.put(name, data)
        self.assertEqual(recovery.reality_inputs(str(self.source)),
                         {"reality_results": len(rows), "reality_blocked": 1})
        counts = recovery.reality_inputs(str(self.source), str(self.destination))
        self.assertEqual(counts, {"reality_results": len(rows), "reality_blocked": 1})
        target = self.destination / "data/reality-targets"
        self.assertEqual(stat.S_IMODE(target.stat().st_mode), 0o700)
        for name, data in payload.items():
            path = target / name
            self.assertEqual(path.read_bytes(), data)
            self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o600)
            self.assertEqual((path.stat().st_uid, path.stat().st_gid), (0, 0))
        with self.assertRaises(FileExistsError):
            recovery.reality_inputs(str(self.source), str(self.destination))

    def test_empty_missing_and_historical_enum_values(self):
        self.library.rmdir()
        self.library.parent.rmdir()
        self.assertEqual(recovery.reality_inputs(str(self.source)),
                         {"reality_results": 0, "reality_blocked": 0})
        for risk in ("no", "yes", "unknown", "cdn_edge", "cloudflare_relay"):
            row = self.row.copy()
            row[4], row[5], row[9], row[10], row[11], row[12] = risk, "::1", "FAIL", "no", "0", "no"
            self.assertEqual(recovery.reality_records("results.tsv", "\t".join(row).encode()), 1)
        self.library.mkdir(parents=True, mode=0o700)
        self.put("results.tsv", b"")
        recovery.reality_inputs(str(self.source), str(self.destination))
        self.assertEqual((self.destination / "data/reality-targets/results.tsv").read_bytes(), b"")

    def test_invalid_rows_fail_before_any_destination_write(self):
        invalid = [b"\xff", b"\n", b"bad\trow\n", b"bad\rrow\n", b"bad\x00row"]
        for index, value in ((0, "host:0"), (0, "host:65536"), (0, "[::1]:443"),
                             (0, "999.1.1.1:443"), (1, "bad host"), (4, "invalid"),
                             (5, "not-an-ip"), (6, "AS-1"), (8, "invalid"),
                             (9, "D"), (10, "true"), (11, "-1"), (12, "true"), (13, "-1")):
            row = self.row.copy()
            row[index] = value
            invalid.append("\t".join(row).encode())
        invalid.append("\t".join(self.row + ["Somewhere, Country", "unknown"]).encode())
        for expiry in ("", "0", "0001", "-1", "1234567890123"):
            invalid.append("\t".join(self.row + ["Somewhere, Country", expiry, "unknown"]).encode())
        for key in ("undelimited", "somewhere, ", "Somewhere, country", "somewhere, \x1bcountry",
                    "somewhere, " + "a" * 305):
            invalid.append("\t".join(self.row + ["Somewhere, Country", "unknown", key]).encode())
        for data in invalid:
            self.put("results.tsv", data)
            with self.subTest(data=data), self.assertRaises(ValueError):
                recovery.reality_inputs(str(self.source), str(self.destination))
            self.assertFalse((self.destination / "data/reality-targets").exists())
        self.put("results.tsv", "\t".join(self.row).encode())
        for data in (b"a|b|c", b"a|b||d", b"bad host|b|c|d", b"a|b|c|d|e"):
            self.put("blocked.tsv", data)
            with self.subTest(data=data), self.assertRaises(ValueError):
                recovery.reality_inputs(str(self.source), str(self.destination))
            self.assertFalse((self.destination / "data/reality-targets").exists())

    def test_unsafe_files_directories_and_changed_read_are_rejected(self):
        path = self.put("results.tsv", "\t".join(self.row).encode())
        path.chmod(0o640)
        with self.assertRaises(ValueError):
            recovery.reality_inputs(str(self.source))
        path.chmod(0o600)
        self.library.chmod(0o750)
        with self.assertRaises(ValueError):
            recovery.reality_inputs(str(self.source))
        self.library.chmod(0o700)
        outside = self.root / "outside"
        path.rename(outside)
        path.symlink_to(outside)
        with self.assertRaises(OSError):
            recovery.reality_inputs(str(self.source))
        path.unlink()
        os.link(outside, path)
        with self.assertRaises(ValueError):
            recovery.reality_inputs(str(self.source))
        path.unlink()
        self.put("results.tsv", outside.read_bytes())
        target_inode = path.stat().st_ino
        original = os.read
        def changing_read(fd, size):
            data = original(fd, size)
            if data and os.fstat(fd).st_ino == target_inode:
                path.write_bytes(b"changed")
            return data
        with mock.patch.object(recovery.os, "read", side_effect=changing_read):
            with self.assertRaises(ValueError):
                recovery.reality_inputs(str(self.source), str(self.destination))
        self.assertFalse((self.destination / "data/reality-targets").exists())

    def test_observed_library_disappearance_is_not_treated_as_missing(self):
        path = self.put("results.tsv", "\t".join(self.row).encode())
        original = recovery.transaction_read

        def disappearing_read(parent, name, *args, **kwargs):
            if name == "results.tsv":
                path.unlink()
                self.library.rmdir()
            return original(parent, name, *args, **kwargs)

        with mock.patch.object(recovery, "transaction_read", side_effect=disappearing_read):
            with self.assertRaises(FileNotFoundError):
                recovery.reality_inputs(str(self.source), str(self.destination))
        self.assertFalse((self.destination / "data/reality-targets").exists())

    def test_manifest_rejects_missing_extra_or_changed_inputs_between_calls(self):
        data = "\t".join(self.row).encode()
        path = self.put("results.tsv", data)
        recovery.reality_inputs(str(self.source))
        path.unlink()
        self.library.rmdir()
        with self.assertRaises(ValueError):
            recovery.reality_inputs(str(self.source), str(self.destination))
        self.library.mkdir(mode=0o700)
        path.write_bytes(data.replace(b"custom", b"change"))
        path.chmod(0o600)
        with self.assertRaises(ValueError):
            recovery.reality_inputs(str(self.source), str(self.destination))
        path.write_bytes(data)
        extra = self.library / "blocked.tsv"
        extra.write_bytes(b"")
        extra.chmod(0o600)
        with self.assertRaises(ValueError):
            recovery.reality_inputs(str(self.source), str(self.destination))
        self.assertFalse((self.destination / "data/reality-targets").exists())


class RenewalInputTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix="padm-renewal-recovery-",
                                                     dir=os.environ["TMPDIR"])
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.source = self.root / "source"
        self.registry = self.source / "secrets/renewal"
        self.domain = "dns.example.com"
        self.entry = self.registry / self.domain
        self.entry.mkdir(parents=True, mode=0o700)
        self.registry.chmod(0o700)
        for name in recovery.REQUIRED:
            path = self.source / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"docker\n" if name == "mode" else b"{}\n")
            path.chmod(0o600)
        self.destination = self.root / "candidate"
        (self.destination / "secrets").mkdir(parents=True)
        self.credentials = self.entry / "credentials.env"
        self.credentials.write_bytes(b"# DNS provider\r\nDNS_Token=" + SECRET + b"\r\n")
        self.credentials.chmod(0o600)
        self.request = {"schema_version": 1, "domain": self.domain,
                        "email": "admin@example.com", "provider": "dns_cf", "enabled": False}
        self.put_request(self.request)

    def seal(self):
        archive = self.root / "source.tar"
        if archive.exists():
            archive.unlink()
        recovery.export_archive(str(self.source), str(archive))
        with tarfile.open(archive, "r:") as source:
            path = self.source / recovery.MANIFEST
            path.write_bytes(source.extractfile(recovery.MANIFEST).read())
            path.chmod(0o600)

    def put_request(self, request):
        path = self.entry / "request.json"
        path.write_bytes(request if isinstance(request, bytes) else
                         (json.dumps(request, indent=3) + "\n\n").encode())
        path.chmod(0o600)
        self.seal()

    def rejected(self):
        with self.assertRaises((ValueError, OSError)):
            recovery.renewal_inputs(str(self.source), str(self.destination))
        self.assertFalse((self.destination / "secrets/renewal").exists())

    def test_exact_private_copy_all_disabled_providers_and_cli_summary(self):
        for schema, provider in ((2, "standalone"), (3, "webroot"), (4, "alpn")):
            domain = provider + ".example.com"
            entry = self.registry / domain
            entry.mkdir(mode=0o700)
            path = entry / "request.json"
            path.write_bytes((json.dumps(dict(self.request, schema_version=schema,
                                              domain=domain, provider=provider)) + "\n").encode())
            path.chmod(0o600)
        self.seal()
        result = recovery.renewal_inputs(str(self.source), str(self.destination))
        self.assertEqual(result, {"renewal_registrations": 4})
        target = self.destination / "secrets/renewal"
        for path in [self.registry] + list(self.registry.rglob("*")):
            copied = target / path.relative_to(self.registry)
            self.assertEqual(stat.S_IMODE(copied.stat().st_mode), 0o700 if path.is_dir() else 0o600)
            self.assertEqual((copied.stat().st_uid, copied.stat().st_gid), (0, 0))
            if path.is_file():
                self.assertEqual(copied.read_bytes(), path.read_bytes())
        with self.assertRaises(FileExistsError):
            recovery.renewal_inputs(str(self.source), str(self.destination))
        result = subprocess.run([sys.executable, "-B", str(HELPER), "renewal-inputs",
                                 "--directory", str(self.source)], capture_output=True, check=True)
        self.assertEqual(json.loads(result.stdout), {"renewal_registrations": 4})
        self.assertEqual(result.stderr, b"")
        self.assertNotIn(SECRET, result.stdout)

    def test_absent_and_empty_registry_compatibility(self):
        self.credentials.unlink()
        (self.entry / "request.json").unlink()
        self.entry.rmdir()
        self.seal()
        self.assertEqual(recovery.renewal_inputs(str(self.source)), {"renewal_registrations": 0})
        self.registry.rmdir()
        self.seal()
        self.assertEqual(recovery.renewal_inputs(str(self.source), str(self.destination)),
                         {"renewal_registrations": 0})
        self.assertFalse((self.destination / "secrets/renewal").exists())

    def test_request_schema_enabled_and_http01_boundaries(self):
        invalid = [dict(self.request, **{key: value}) for key, value in (
            ("enabled", True), ("enabled", 0), ("enabled", 1), ("enabled", "true"),
            ("enabled", None), ("schema_version", True),
            ("schema_version", 2), ("provider", "dns_CF"), ("provider", "webroot"),
            ("domain", "other.example.com"), ("email", "bad"), ("email", "a@example.com\n"))]
        invalid.extend([dict(self.request, schema_version=3, provider="webroot", enabled=True),
                        dict(self.request, schema_version=4, provider="alpn", enabled=True),
                        dict(self.request, extra="unexpected"), b"[]", b"",
                        b'{"enabled":false,"enabled":false}'])
        for request in invalid:
            with self.subTest(request=request):
                self.put_request(request)
                self.rejected()

    def test_enabled_nondns_requires_acme_home(self):
        self.credentials.unlink()
        for schema, provider in ((2, "standalone"), (3, "webroot"), (4, "alpn")):
            with self.subTest(provider=provider):
                self.put_request(dict(self.request, schema_version=schema,
                                      provider=provider, enabled=True))
                self.rejected()

    def test_credentials_reject_duplicate_dangerous_names_and_invalid_lines(self):
        invalid = [b"", b"# only comments\n", b"invalid\n", b"DNS_Token=a\nDNS_Token=b\n",
                   b"DNS_Token=a\x00b", b"1TOKEN=a", b"export DNS_Token=a", b"\xff"]
        invalid.extend(name.encode() + b"=private\n" for name in (
            "PATH", "HOME", "ENV", "BASH_ENV", "IFS", "SHELLOPTS", "BASHOPTS", "CDPATH",
            "GLOBIGNORE", "PS4", "DEBUG", "TMPDIR", "PYTHONPATH", "LD_PRELOAD",
            "PADM_FLAG", "LE_FLAG", "ACME_FLAG", "Le_Flag"))
        for data in invalid:
            with self.subTest(data=data):
                self.credentials.write_bytes(data)
                self.seal()
                self.rejected()

    def test_missing_extra_or_changed_manifest_inputs_are_rejected(self):
        self.credentials.write_bytes(b"DNS_Token=changed\n")
        self.rejected()
        self.credentials.unlink()
        self.rejected()
        self.seal()
        self.rejected()
        self.credentials.write_bytes(b"DNS_Token=valid\n")
        self.credentials.chmod(0o600)
        self.seal()
        extra = self.entry / "extra"
        extra.write_bytes(b"not allowed")
        extra.chmod(0o600)
        self.rejected()
        self.seal()
        self.rejected()
        extra.unlink()
        self.credentials.unlink()
        for schema, provider in ((2, "standalone"), (3, "webroot"), (4, "alpn")):
            self.put_request(dict(self.request, schema_version=schema, provider=provider))
            self.credentials.write_bytes(b"DNS_Token=unexpected\n")
            self.credentials.chmod(0o600)
            self.seal()
            self.rejected()

    def test_unsafe_permissions_ownership_links_and_size_limits(self):
        for path, mode in ((self.registry, 0o750), (self.entry, 0o750),
                           (self.credentials, 0o640)):
            original = stat.S_IMODE(path.stat().st_mode)
            path.chmod(mode)
            self.rejected()
            path.chmod(original)
        os.chown(self.credentials, 10001, 10001)
        self.rejected()
        os.chown(self.credentials, 0, 0)
        outside = self.root / "outside"
        self.credentials.rename(outside)
        self.credentials.symlink_to(outside)
        self.rejected()
        self.credentials.unlink()
        os.link(outside, self.credentials)
        self.rejected()
        self.credentials.unlink()
        self.credentials.write_bytes(b"DNS_Token=valid\n")
        self.credentials.chmod(0o600)
        for path, limit in ((self.credentials, 1024 * 1024), (self.entry / "request.json", 64 * 1024)):
            data = path.read_bytes()
            os.truncate(path, limit + 1)
            self.rejected()
            path.write_bytes(data)

    def test_read_mutation_and_registry_replacement_fail_before_copy(self):
        inode = self.credentials.stat().st_ino
        original = os.read

        def changed_read(fd, size):
            data = original(fd, size)
            if data and os.fstat(fd).st_ino == inode:
                self.credentials.write_bytes(b"DNS_Token=changed\n")
            return data

        with mock.patch.object(recovery.os, "read", side_effect=changed_read):
            self.rejected()
        self.seal()
        original_read = recovery.transaction_read

        def replaced_read(parent, name, *args, **kwargs):
            result = original_read(parent, name, *args, **kwargs)
            if name == "request.json":
                self.registry.rename(self.source / "secrets/old-renewal")
                self.registry.mkdir(mode=0o700)
            return result

        with mock.patch.object(recovery, "transaction_read", side_effect=replaced_read):
            self.rejected()

    def test_cli_rejection_does_not_expose_private_input(self):
        self.credentials.write_bytes(b"PATH=" + SECRET)
        self.seal()
        result = subprocess.run([sys.executable, "-B", str(HELPER), "renewal-inputs",
                                 "--directory", str(self.source)], capture_output=True)
        self.assertEqual(result.returncode, 15)
        self.assertEqual(result.stdout, b"")
        self.assertNotIn(SECRET, result.stderr)


class AcmeInputTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix="padm-acme-recovery-",
                                                     dir=os.environ["TMPDIR"])
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.source = self.root / "source"
        self.home = self.source / "data/acme"
        self.domain = "restore.example.test"
        self.email = "restore@example.test"
        self.ca = "ca/ca.example.test/dir"
        self.domain_directory = self.domain + "_ecc"
        self.domain_config = self.domain_directory + "/" + self.domain + ".conf"
        self.key = self.domain_directory + "/" + self.domain + ".key"
        module_spec = importlib.util.spec_from_file_location(
            "padm_acme_input_fixture", HELPER.with_name("acme_recovery.py"))
        self.acme = importlib.util.module_from_spec(module_spec)
        module_spec.loader.exec_module(self.acme)
        account_key = SECRET + b"-account\n"
        self.files = {
            "account.conf": self.acme.encoded({"USER_PATH": self.acme.TRUSTED_PATH}),
            self.ca + "/account.key": account_key,
            self.ca + "/account.json": json.dumps({
                "status": "valid", "contact": ["mailto:" + self.email]}).encode(),
            self.ca + "/ca.conf": self.acme.encoded({
                "CA_EMAIL": self.email, "ACCOUNT_URL": "https://ca.example.test/accounts/1",
                "CA_KEY_HASH": base64.b64encode(hashlib.sha256(account_key).digest()).decode()}),
            self.domain_config: self.acme.encoded({
                "Le_Domain": self.domain, "Le_Alt": "no", "Le_Webroot": "no",
                "Le_API": "https://ca.example.test/dir", "Le_HTTPPort": "8080",
                "Le_Keylength": "ec-256"}),
            self.key: SECRET + b"-domain\n",
            self.domain_directory + "/" + self.domain + ".cer": b"leaf\n",
            self.domain_directory + "/ca.cer": b"issuer\n",
            self.domain_directory + "/fullchain.cer": b"fullchain\n",
        }
        for name in recovery.REQUIRED:
            path = self.source / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"docker\n" if name == "mode" else b"{}\n")
            path.chmod(0o600)
        self.home.mkdir(parents=True, mode=0o700)
        for name, data in self.files.items():
            path = self.home / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
            path.chmod(0o600)
        self.spec = {"tls": {"domain": self.domain}}
        self.request = {"schema_version": 2, "domain": self.domain, "email": self.email,
                        "provider": "standalone", "enabled": False}
        self.request_path = self.source / "secrets/renewal" / self.domain / "request.json"
        self.request_path.parent.mkdir(parents=True, mode=0o700)
        self.spec_path = self.source / "config/spec.json"
        self.write_bindings()
        for path in self.source.rglob("*"):
            if path.is_dir():
                path.chmod(0o700)
        self.destination = self.root / "candidate"
        self.target = self.destination / "data/acme"
        self.target.mkdir(parents=True, mode=0o700)
        self.seal()

    def write_bindings(self):
        self.spec_path.write_text(json.dumps(self.spec))
        self.request_path.write_text(json.dumps(self.request))
        self.spec_path.chmod(0o600)
        self.request_path.chmod(0o600)

    def webroot(self):
        self.spec = {"schema_version": 3, "tls": {"domain": self.domain, "http01": True},
                     "core": {"protocols": [{"id": 21}]}}
        self.request.update(schema_version=3, provider="webroot", enabled=True)
        config = self.acme.assignments(self.files[self.domain_config], self.acme.DOMAIN_FIELDS)
        config["Le_Webroot"] = "/var/lib/padm/acme-webroot"
        config.pop("Le_HTTPPort")
        self.files[self.domain_config] = self.acme.encoded(config)
        (self.home / self.domain_config).write_bytes(self.files[self.domain_config])
        self.write_bindings()
        self.seal()

    def alpn(self):
        self.request.update(schema_version=4, provider="alpn", enabled=True)
        config = self.acme.assignments(self.files[self.domain_config], self.acme.DOMAIN_FIELDS)
        config.update(Le_Webroot="alpn", Le_TLSPort="8443")
        config.pop("Le_HTTPPort")
        self.files[self.domain_config] = self.acme.encoded(config)
        (self.home / self.domain_config).write_bytes(self.files[self.domain_config])
        self.write_bindings()
        self.seal()

    def dns(self):
        self.request.update(schema_version=1, provider="dns_acmedns", enabled=True)
        self.dns_values = {
            "ACMEDNS_USERNAME": "restore-user", "ACMEDNS_PASSWORD": "restore-password",
            "ACMEDNS_SUBDOMAIN": "restore-subdomain",
            "ACMEDNS_BASE_URL": "https://dns.example.test",
        }
        self.credentials = self.request_path.with_name("credentials.env")
        self.credentials.write_bytes("".join(
            key + "=" + value + "\n" for key, value in self.dns_values.items()).encode())
        self.credentials.chmod(0o600)
        config = self.acme.assignments(self.files[self.domain_config], self.acme.DOMAIN_FIELDS)
        config.update(self.dns_values, Le_Webroot="dns_acmedns", Le_DNSSleep="1")
        config.pop("Le_HTTPPort", None)
        config.pop("Le_TLSPort", None)
        self.files[self.domain_config] = self.acme.encoded(config)
        (self.home / self.domain_config).write_bytes(self.files[self.domain_config])
        self.write_bindings()
        self.seal()

    def seal(self):
        archive = self.root / "source.tar"
        if archive.exists():
            archive.unlink()
        recovery.export_archive(str(self.source), str(archive))
        with tarfile.open(archive, "r:") as source:
            path = self.source / recovery.MANIFEST
            path.write_bytes(source.extractfile(recovery.MANIFEST).read())
            path.chmod(0o600)

    def rejected(self):
        with self.assertRaises((ValueError, OSError, KeyError)):
            recovery.acme_inputs(str(self.source), str(self.destination))
        self.assertEqual(list(self.target.iterdir()), [])

    def test_normalized_private_copy_and_nonsecret_cli_summary(self):
        for suffix in (".csr", ".csr.conf"):
            path = self.home / self.domain_directory / (self.domain + suffix)
            path.write_bytes(SECRET + b"-transient")
            path.chmod(0o600)
        (self.home / self.domain_directory / "backup").mkdir(mode=0o700)
        self.seal()
        before = {path: (path.read_bytes() if path.is_file() else None,
                         recovery.signature(path.stat())) for path in self.source.rglob("*")}
        result = recovery.acme_inputs(str(self.source), str(self.destination))
        normalized, _ = self.acme.normalize_acme_home(self.files, self.domain, self.email)
        self.assertEqual(result["acme_files"], 9)
        self.assertEqual(result["acme_summary"]["discarded_files"], 3)
        copied = {path.relative_to(self.target).as_posix(): path.read_bytes()
                  for path in self.target.rglob("*") if path.is_file()}
        self.assertEqual(copied, normalized)
        self.assertNotEqual(copied["account.conf"], self.files["account.conf"])
        for path in [self.target] + list(self.target.rglob("*")):
            self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o700 if path.is_dir() else 0o600)
            self.assertEqual((path.stat().st_uid, path.stat().st_gid), (0, 0))
        for path, (data, info) in before.items():
            self.assertEqual(recovery.signature(path.stat()), info)
            if data is not None:
                self.assertEqual(path.read_bytes(), data)
        cli = subprocess.run([sys.executable, "-B", str(HELPER), "acme-inputs",
                              "--directory", str(self.source)], capture_output=True, check=True)
        self.assertEqual(json.loads(cli.stdout), result)
        self.assertEqual(cli.stderr, b"")
        for private in (SECRET, self.domain.encode(), self.email.encode()):
            self.assertNotIn(private, cli.stdout)

    def test_absent_and_empty_home_do_not_require_tls_or_renewal_binding(self):
        for path in sorted(self.home.rglob("*"), reverse=True):
            path.rmdir() if path.is_dir() else path.unlink()
        self.spec_path.write_bytes(b"{}\n")
        self.seal()
        empty = {"acme_files": 0, "acme_summary": None}
        self.assertEqual(recovery.acme_inputs(str(self.source), str(self.destination)), empty)
        self.home.rmdir()
        self.seal()
        self.assertEqual(recovery.acme_inputs(str(self.source)), empty)
        self.assertEqual(list(self.target.iterdir()), [])

    def test_enabled_standalone_preserves_registration_and_matching_acme_home(self):
        self.request["enabled"] = True
        self.write_bindings()
        self.seal()
        (self.destination / "secrets").mkdir(mode=0o700)
        self.assertEqual(recovery.renewal_inputs(str(self.source), str(self.destination)),
                         {"renewal_registrations": 1})
        copied = self.destination / "secrets/renewal" / self.domain / "request.json"
        self.assertEqual(copied.read_bytes(), self.request_path.read_bytes())
        self.assertIs(json.loads(copied.read_bytes())["enabled"], True)
        self.assertEqual(recovery.acme_inputs(str(self.source), str(self.destination))["acme_files"], 9)

    def test_enabled_webroot_preserves_registration_and_binds_validation(self):
        self.webroot()
        (self.destination / "secrets").mkdir(mode=0o700)
        self.assertEqual(recovery.renewal_inputs(str(self.source), str(self.destination)),
                         {"renewal_registrations": 1})
        copied = self.destination / "secrets/renewal" / self.domain / "request.json"
        self.assertEqual(copied.read_bytes(), self.request_path.read_bytes())
        result = recovery.acme_inputs(str(self.source), str(self.destination))
        self.assertEqual(result["acme_files"], 9)
        self.assertEqual(result["acme_summary"]["validation"], "webroot-http01")
        normalized, _ = self.acme.normalize_acme_home(
            self.files, self.domain, self.email, validation="webroot-http01")
        self.assertEqual({path.relative_to(self.target).as_posix(): path.read_bytes()
                          for path in self.target.rglob("*") if path.is_file()}, normalized)
        self.assertFalse((self.destination / "data/acme-webroot").exists())

    def test_enabled_alpn_preserves_registration_and_binds_validation(self):
        self.alpn()
        (self.destination / "secrets").mkdir(mode=0o700)
        self.assertEqual(recovery.renewal_inputs(str(self.source), str(self.destination)),
                         {"renewal_registrations": 1})
        copied = self.destination / "secrets/renewal" / self.domain / "request.json"
        self.assertEqual(copied.read_bytes(), self.request_path.read_bytes())
        self.assertIs(json.loads(copied.read_bytes())["enabled"], True)
        result = recovery.acme_inputs(str(self.source), str(self.destination))
        self.assertEqual(result["acme_files"], 9)
        self.assertEqual(result["acme_summary"]["validation"], "tls-alpn01")
        normalized, _ = self.acme.normalize_acme_home(
            self.files, self.domain, self.email, validation="tls-alpn01")
        self.assertEqual({path.relative_to(self.target).as_posix(): path.read_bytes()
                          for path in self.target.rglob("*") if path.is_file()}, normalized)
        self.assertFalse((self.destination / "data/acme-webroot").exists())

    def test_alpn_accepts_existing_http01_listener(self):
        self.alpn()
        self.spec = {"schema_version": 3, "tls": {"domain": self.domain, "http01": True},
                     "core": {"protocols": [{"id": 21}]}}
        self.write_bindings()
        self.seal()
        self.assertEqual(recovery.renewal_inputs(str(self.source)),
                         {"renewal_registrations": 1})
        result = recovery.acme_inputs(str(self.source), str(self.destination))
        self.assertEqual(result["acme_summary"]["validation"], "tls-alpn01")
        self.assertEqual(result["acme_files"], 9)

    def test_enabled_dns_preserves_private_registration_and_exact_binding(self):
        self.dns()
        (self.destination / "secrets").mkdir(mode=0o700)
        self.assertEqual(recovery.renewal_inputs(str(self.source), str(self.destination)),
                         {"renewal_registrations": 1})
        copied = self.destination / "secrets/renewal" / self.domain
        for filename in ("request.json", "credentials.env"):
            self.assertEqual((copied / filename).read_bytes(),
                             (self.request_path.parent / filename).read_bytes())
            self.assertEqual(stat.S_IMODE((copied / filename).stat().st_mode), 0o600)
        result = recovery.acme_inputs(str(self.source), str(self.destination))
        self.assertEqual(result["acme_files"], 9)
        self.assertEqual(result["acme_summary"]["validation"], "dns-01")
        normalized, _ = self.acme.normalize_acme_home(
            self.files, self.domain, self.email, validation="dns-01",
            credentials=self.credentials.read_bytes())
        self.assertEqual({path.relative_to(self.target).as_posix(): path.read_bytes()
                          for path in self.target.rglob("*") if path.is_file()}, normalized)
        for value in self.dns_values.values():
            self.assertNotIn(value, json.dumps(result))

    def test_dns_allows_existing_http01_listener_and_disabled_registration(self):
        self.dns()
        self.spec = {"schema_version": 3, "tls": {"domain": self.domain, "http01": True},
                     "core": {"protocols": [{"id": 21}]}}
        self.request["enabled"] = False
        self.write_bindings()
        self.seal()
        self.assertEqual(recovery.acme_inputs(str(self.source))["acme_summary"]["validation"],
                         "dns-01")

    def test_dns_rejects_foreign_provider_credentials_and_manifest_changes(self):
        self.dns()
        credentials = self.credentials.read_bytes()
        for changed in (credentials.replace(b"restore-password", b"foreign-password"),
                        credentials + b"OTHER=secret\n",
                        credentials + b"ACMEDNS_PASSWORD=duplicate\n"):
            with self.subTest(credentials=changed):
                self.credentials.write_bytes(changed)
                self.seal()
                self.rejected()
                with self.assertRaises(ValueError):
                    recovery.renewal_inputs(str(self.source))
        self.credentials.write_bytes(credentials)
        self.seal()
        self.credentials.write_bytes(credentials + b"\n")
        self.rejected()
        self.credentials.write_bytes(credentials)
        for changes in ({"provider": "dns_cf"}, {"schema_version": 2},
                        {"provider": "standalone", "schema_version": 2}):
            with self.subTest(request=changes):
                original = dict(self.request)
                self.request.update(changes)
                self.write_bindings()
                self.seal()
                self.rejected()
                self.request = original
        self.write_bindings()
        self.credentials.unlink()
        self.seal()
        self.rejected()

    def test_dns_credentials_permissions_and_read_stability_are_checked(self):
        self.dns()
        self.credentials.chmod(0o640)
        self.rejected()
        self.credentials.chmod(0o600)
        original_read = recovery.transaction_read

        def mutate_read(parent, name, *args, **kwargs):
            result = original_read(parent, name, *args, **kwargs)
            if name == "credentials.env":
                self.credentials.write_bytes(b"ACMEDNS_PASSWORD=changed\n")
            return result

        with mock.patch.object(recovery, "transaction_read", side_effect=mutate_read):
            self.rejected()

    def test_alpn_registration_and_challenge_materials_cannot_be_mixed(self):
        standalone = self.files[self.domain_config]
        config = self.acme.assignments(standalone, self.acme.DOMAIN_FIELDS)
        config["Le_Webroot"] = self.acme.WEBROOT
        del config["Le_HTTPPort"]
        webroot = self.acme.encoded(config)
        self.alpn()
        original_request = dict(self.request)
        for changes in ({"schema_version": 3}, {"provider": "standalone"},
                        {"schema_version": 2, "provider": "standalone"},
                        {"schema_version": 3, "provider": "webroot"},
                        {"domain": "other.example.test"}, {"email": "other@example.test"}):
            with self.subTest(request=changes):
                self.request = dict(original_request, **changes)
                self.write_bindings()
                self.seal()
                self.rejected()
                with self.assertRaises((ValueError, OSError)):
                    recovery.renewal_inputs(str(self.source))
        self.request = original_request
        self.write_bindings()
        for data in (standalone, webroot):
            with self.subTest(material=data):
                (self.home / self.domain_config).write_bytes(data)
                self.seal()
                self.rejected()
                with self.assertRaises((ValueError, OSError)):
                    recovery.renewal_inputs(str(self.source))

    def test_webroot_spec_request_and_materials_cannot_be_mixed(self):
        standalone_files = dict(self.files)
        self.webroot()
        original_spec, original_request = copy.deepcopy(self.spec), dict(self.request)
        invalid_specs = [
            dict(original_spec, schema_version=2),
            dict(original_spec, schema_version=True),
            dict(original_spec, tls={"domain": self.domain}),
            dict(original_spec, tls={"domain": self.domain, "http01": 1}),
            dict(original_spec, core={"protocols": [{"id": 1}]}),
            dict(original_spec, core={"protocols": [{"id": "21"}]}),
            dict(original_spec, core={}),
        ]
        for spec in invalid_specs:
            with self.subTest(spec=spec):
                self.spec = spec
                self.write_bindings()
                self.seal()
                self.rejected()
        self.spec = original_spec
        for changes in ({"schema_version": 2, "provider": "standalone"},
                        {"schema_version": 4, "provider": "alpn"},
                        {"domain": "other.example.test"}, {"email": "other@example.test"}):
            with self.subTest(request=changes):
                self.request = dict(original_request, **changes)
                self.write_bindings()
                self.seal()
                self.rejected()
        self.request = original_request
        self.write_bindings()
        (self.home / self.domain_config).write_bytes(standalone_files[self.domain_config])
        self.seal()
        self.rejected()
        config = self.acme.assignments(self.files[self.domain_config], self.acme.DOMAIN_FIELDS)
        config["Le_Webroot"] = "/tmp/arbitrary-challenge"
        (self.home / self.domain_config).write_bytes(self.acme.encoded(config))
        self.seal()
        self.rejected()

    def test_enabled_webroot_rejects_additional_registration_before_copy(self):
        self.webroot()
        other = self.request_path.parent.with_name("other.example.test")
        other.mkdir(mode=0o700)
        request_path = other / "request.json"
        (self.destination / "secrets").mkdir(mode=0o700)
        for enabled in (False, True):
            with self.subTest(enabled=enabled):
                request_path.write_text(json.dumps(
                    dict(self.request, domain=other.name, enabled=enabled)))
                request_path.chmod(0o600)
                self.seal()
                with self.assertRaises((ValueError, OSError)):
                    recovery.renewal_inputs(str(self.source), str(self.destination))
                self.assertFalse((self.destination / "secrets/renewal").exists())
                self.assertEqual(list(self.target.iterdir()), [])

    def test_enabled_standalone_requires_only_matching_domain_registration(self):
        self.request["enabled"] = True
        self.write_bindings()
        other_domain = "other.example.test"
        other_entry = self.request_path.parent.with_name(other_domain)
        other_entry.mkdir(mode=0o700)
        other_request = other_entry / "request.json"
        other_request.write_text(json.dumps(dict(self.request, domain=other_domain, enabled=False)))
        other_request.chmod(0o600)
        (self.destination / "secrets").mkdir(mode=0o700)
        for registrations in ("multiple", "foreign-domain"):
            with self.subTest(registrations=registrations):
                if registrations == "foreign-domain":
                    self.request_path.unlink()
                    self.request_path.parent.rmdir()
                    other_request.write_text(json.dumps(dict(self.request, domain=other_domain)))
                self.seal()
                with self.assertRaises((ValueError, OSError)):
                    recovery.renewal_inputs(str(self.source), str(self.destination))
                self.assertFalse((self.destination / "secrets/renewal").exists())
                self.assertEqual(list(self.target.iterdir()), [])

    def test_spec_and_standalone_request_must_match(self):
        original_spec, original_request = copy.deepcopy(self.spec), dict(self.request)
        for value in (None, {}, {"tls": {}}, {"tls": {"domain": "other.example.test"}},
                      {"tls": {"domain": self.domain, "http01": True}}):
            with self.subTest(spec=value):
                self.spec = value
                self.write_bindings()
                self.seal()
                self.rejected()
        self.spec = original_spec
        for changes in ({"enabled": 0}, {"enabled": 1}, {"enabled": "true"},
                        {"domain": "other.example.test"},
                        {"schema_version": 3, "provider": "webroot"},
                        {"schema_version": 1, "provider": "dns_cf"},
                        {"email": "other@example.test"}, {"extra": "not-allowed"}):
            with self.subTest(request=changes):
                self.request = dict(original_request, **changes)
                self.write_bindings()
                self.seal()
                self.rejected()

    def test_manifest_digests_tree_set_and_unknown_material_are_rejected(self):
        for path in (self.home / self.key, self.spec_path, self.request_path):
            original = path.read_bytes()
            path.write_bytes(original + b"\n")
            self.rejected()
            path.write_bytes(original)
        path = self.home / self.key
        original = path.read_bytes()
        path.unlink()
        self.rejected()
        path.write_bytes(original)
        path.chmod(0o600)
        for name in ("extra", "other.example.test_ecc", self.domain_directory + "/backup/extra"):
            extra = self.home / name
            extra.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
            extra.write_bytes(SECRET)
            extra.chmod(0o600)
            self.rejected()
            self.seal()
            self.rejected()
            extra.unlink()
            if extra.parent.name == "backup":
                extra.parent.rmdir()
            self.seal()

    def test_no_follow_private_permissions_hardlinks_ownership_and_size(self):
        path = self.home / self.key
        for item, mode in ((self.home, 0o750), (path.parent, 0o750), (path, 0o640)):
            old = stat.S_IMODE(item.stat().st_mode)
            item.chmod(mode)
            self.rejected()
            item.chmod(old)
        os.chown(path, 10001, 10001)
        self.rejected()
        os.chown(path, 0, 0)
        outside = self.root / "outside"
        path.rename(outside)
        path.symlink_to(outside)
        self.rejected()
        path.unlink()
        os.link(outside, path)
        self.rejected()
        path.unlink()
        outside.rename(path)
        original = path.read_bytes()
        os.truncate(path, self.acme.MAX_FILE + 1)
        self.rejected()
        path.write_bytes(original)
        directory = self.home / self.ca
        directory.rename(self.root / "outside-ca")
        directory.symlink_to(self.root / "outside-ca", target_is_directory=True)
        self.rejected()

    def test_read_mutation_tree_replacement_and_copy_mutation_are_detected(self):
        original_read = recovery.transaction_read

        def mutate_read(parent, name, *args, **kwargs):
            result = original_read(parent, name, *args, **kwargs)
            if name == "account.key":
                (self.home / self.ca / "account.key").write_bytes(SECRET + b"-changed")
            return result

        with mock.patch.object(recovery, "transaction_read", side_effect=mutate_read):
            self.rejected()
        (self.home / self.ca / "account.key").write_bytes(self.files[self.ca + "/account.key"])
        self.seal()

        def replace_read(parent, name, *args, **kwargs):
            result = original_read(parent, name, *args, **kwargs)
            if name == "request.json":
                self.home.rename(self.root / "old-acme")
                self.home.mkdir(mode=0o700)
            return result

        with mock.patch.object(recovery, "transaction_read", side_effect=replace_read):
            self.rejected()
        self.home.rmdir()
        (self.root / "old-acme").rename(self.home)
        self.seal()
        original_write = recovery.transaction_write

        def mutate_write(parent, name, data):
            original_write(parent, name, data)
            self.spec_path.write_bytes(b"{}\n")

        with mock.patch.object(recovery, "transaction_write", side_effect=mutate_write):
            with self.assertRaises(ValueError):
                recovery.acme_inputs(str(self.source), str(self.destination))

    def test_preexisting_candidate_or_unsafe_target_and_private_cli_rejection(self):
        marker = self.target / "external"
        marker.write_bytes(SECRET)
        with self.assertRaises(ValueError):
            recovery.acme_inputs(str(self.source), str(self.destination))
        self.assertEqual(marker.read_bytes(), SECRET)
        marker.unlink()
        self.target.rmdir()
        outside = self.root / "outside-target"
        outside.mkdir(mode=0o700)
        self.target.symlink_to(outside, target_is_directory=True)
        with self.assertRaises(OSError):
            recovery.acme_inputs(str(self.source), str(self.destination))
        self.assertEqual(list(outside.iterdir()), [])
        path = self.home / "account.conf"
        path.write_bytes(b"USER_PATH='" + SECRET + b"'\n")
        self.seal()
        cli = subprocess.run([sys.executable, "-B", str(HELPER), "acme-inputs",
                              "--directory", str(self.source)], capture_output=True)
        self.assertEqual(cli.returncode, 15)
        self.assertEqual(cli.stdout, b"")
        self.assertNotIn(SECRET, cli.stderr)


class WireGuardInputTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix="padm-wireguard-recovery-",
                                                     dir=os.environ["TMPDIR"])
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.source = self.root / "source"
        self.wireguard = self.source / recovery.WIREGUARD_PREFIX
        self.wireguard.mkdir(parents=True, mode=0o700)
        for name in recovery.REQUIRED:
            path = self.source / name
            path.parent.mkdir(parents=True, mode=0o700, exist_ok=True)
            path.write_bytes(b"docker\n" if name == "mode" else b"{}\n")
            path.chmod(0o600)
        module_spec = importlib.util.spec_from_file_location(
            "padm_wireguard_input_fixture", HELPER.with_name("wireguard-config.py"))
        self.helper = importlib.util.module_from_spec(module_spec)
        module_spec.loader.exec_module(self.helper)
        self.identity = {"schema_version": 1, "address": "10.77.0.1", "listen_port": 51820,
                         "public_key": base64.b64encode(b"B" * 32).decode()}
        self.private = base64.b64encode(b"A" * 32).decode()
        self.peer_public = base64.b64encode(b"C" * 32).decode()
        self.put("identity.json", json.dumps(self.identity).encode() + b"\n")
        self.put("private.key", (self.private + "\n").encode())
        self.configuration = self.helper.configuration(
            self.identity, self.private, "10.77.0.2", self.peer_public, "198.51.100.2:51820")
        self.put("wg-padm.conf", self.configuration)
        self.spec = {"schema_version": 3, "host_integrations": [{"type": "wireguard"}]}
        self.put_spec()

    def put(self, filename, data):
        path = self.wireguard / filename
        path.write_bytes(data)
        path.chmod(0o600)
        return path

    def put_spec(self):
        path = self.source / "config/spec.json"
        path.write_bytes(json.dumps(self.spec).encode() + b"\n")
        path.chmod(0o600)
        self.seal()

    def seal(self):
        archive = self.root / "source.tar"
        if archive.exists():
            archive.unlink()
        recovery.export_archive(str(self.source), str(archive))
        with tarfile.open(archive, "r:") as source:
            path = self.source / recovery.MANIFEST
            path.write_bytes(source.extractfile(recovery.MANIFEST).read())
            path.chmod(0o600)

    def rejected(self):
        with self.assertRaises((ValueError, OSError)):
            recovery.wireguard_inputs(str(self.source))

    def test_canonical_standalone_and_controlled_are_read_only_and_cli_reports_counts(self):
        for controlled in (False, True):
            with self.subTest(controlled=controlled):
                if controlled:
                    self.spec["control_sync"] = {
                        "role": "controlled", "connection": {
                            "peer_address": "10.77.0.1",
                            "listen": {"address": "10.77.0.2", "interface": "wg-padm", "port": 27881}}}
                    self.put_spec()
                before = {path: (path.read_bytes() if path.is_file() else None,
                                 recovery.signature(path.stat())) for path in self.source.rglob("*")}
                self.assertEqual(recovery.wireguard_inputs(str(self.source)), {"wireguard_files": 3})
                result = subprocess.run(
                    [sys.executable, "-B", str(HELPER), "wireguard-inputs",
                     "--directory", str(self.source)], capture_output=True, check=True)
                self.assertEqual(json.loads(result.stdout), {"wireguard_files": 3})
                self.assertEqual(result.stderr, b"")
                self.assertNotIn(self.private.encode(), result.stdout)
                after = {path: (path.read_bytes() if path.is_file() else None,
                                recovery.signature(path.stat())) for path in self.source.rglob("*")}
                self.assertEqual(before, after)

    def test_canonical_two_peers_without_control_roles_and_cli_reports_counts(self):
        configuration = self.helper.configuration_peers(self.identity, self.private, [
            {"address": "10.77.0.2", "public_key": self.peer_public,
             "endpoint": "198.51.100.2:51820"},
            {"address": "10.77.0.3", "public_key": base64.b64encode(b"D" * 32).decode(),
             "endpoint": "198.51.100.3:51820"},
        ])
        self.put("wg-padm.conf", configuration)
        self.spec.update(control=None, control_sync=None)
        self.put_spec()
        self.assertEqual(recovery.wireguard_inputs(str(self.source)), {"wireguard_files": 3})
        result = subprocess.run(
            [sys.executable, "-B", str(HELPER), "wireguard-inputs",
             "--directory", str(self.source)], capture_output=True, check=True)
        self.assertEqual(json.loads(result.stdout), {"wireguard_files": 3})
        self.assertEqual(result.stderr, b"")
        self.assertNotIn(self.private.encode(), result.stdout)
        self.assertEqual((self.wireguard / "wg-padm.conf").read_bytes(), configuration)
        for field, role in (
            ("control_sync", {"role": "controlled"}),
            ("control", {"schema_version": 1, "role": "main"}),
        ):
            with self.subTest(field=field, role=role):
                self.spec[field] = role
                self.put_spec()
                self.rejected()
                self.spec[field] = None
        self.spec["control"] = {"schema_version": 2, "role": "main"}
        self.put_spec()
        self.assertEqual(recovery.wireguard_inputs(str(self.source)), {"wireguard_files": 3})
        with self.assertRaises((ValueError, OSError, KeyError)):
            recovery.controller_inputs(str(self.source))
        self.spec["control_sync"] = {"role": "controlled"}
        self.put_spec()
        self.rejected()

    def test_absent_wireguard_returns_zero_but_any_secret_without_spec_is_rejected(self):
        self.spec["host_integrations"] = []
        self.put_spec()
        self.rejected()
        for path in self.wireguard.iterdir():
            path.unlink()
        self.wireguard.rmdir()
        self.seal()
        self.assertEqual(recovery.wireguard_inputs(str(self.source)), {"wireguard_files": 0})
        self.wireguard.mkdir(mode=0o700)
        for filename in ("identity.json", "private.key", "wg-padm.conf"):
            with self.subTest(filename=filename):
                path = self.put(filename, b"unrecorded")
                self.rejected()
                path.unlink()
        self.wireguard.rmdir()
        result = subprocess.run(
            [sys.executable, "-B", str(HELPER), "wireguard-inputs",
             "--directory", str(self.source)], capture_output=True, check=True)
        self.assertEqual(json.loads(result.stdout), {"wireguard_files": 0})

    def test_missing_files_and_legacy_configuration_only_are_rejected(self):
        for filename in ("identity.json", "private.key", "wg-padm.conf"):
            with self.subTest(filename=filename):
                path = self.wireguard / filename
                data = path.read_bytes()
                path.unlink()
                self.rejected()
                self.seal()
                self.rejected()
                self.put(filename, data)
                self.seal()
        (self.wireguard / "identity.json").unlink()
        (self.wireguard / "private.key").unlink()
        self.seal()
        self.rejected()

    def test_digest_spec_mismatch_and_extra_files_are_rejected(self):
        path = self.wireguard / "private.key"
        data = path.read_bytes()
        path.write_bytes((base64.b64encode(b"D" * 32).decode() + "\n").encode())
        self.rejected()
        path.write_bytes(data)
        spec = self.source / "config/spec.json"
        original = spec.read_bytes()
        spec.write_bytes(original + b" ")
        self.rejected()
        spec.write_bytes(original)
        extra = self.put("wireguard.state", b"runtime-state")
        self.rejected()
        extra.unlink()
        self.assertEqual(recovery.wireguard_inputs(str(self.source)), {"wireguard_files": 3})

    def test_noncanonical_hooks_multiple_peers_and_identity_disagreement_are_rejected(self):
        path = self.wireguard / "wg-padm.conf"
        for data in (
            self.configuration + b"PostUp = touch /tmp/untrusted\n",
            self.configuration + b"\n[Peer]\nPublicKey = " + self.peer_public.encode() + b"\n",
            self.configuration.replace(b"Address = 10.77.0.1/32", b"Address = 10.77.0.3/32"),
            self.configuration.replace(self.private.encode(), base64.b64encode(b"D" * 32)),
        ):
            with self.subTest(data=data):
                path.write_bytes(data)
                self.seal()
                self.rejected()

    def test_private_modes_ownership_and_manifest_modes_are_required(self):
        for filename in ("identity.json", "private.key", "wg-padm.conf"):
            path = self.wireguard / filename
            for kind in ("public", "foreign-user", "foreign-group"):
                with self.subTest(filename=filename, kind=kind):
                    if kind == "public":
                        path.chmod(0o640)
                        with self.assertRaises(ValueError):
                            recovery.export_archive(str(self.source), str(self.root / "public.tar"))
                    else:
                        os.chown(path, 10001 if kind == "foreign-user" else 0,
                                 10001 if kind == "foreign-group" else 0)
                    self.rejected()
                    path.chmod(0o600)
                    os.chown(path, 0, 0)
        self.wireguard.chmod(0o750)
        self.rejected()
        self.wireguard.chmod(0o700)
        manifest_path = self.source / recovery.MANIFEST
        original = manifest_path.read_bytes()
        for path, mode in ((recovery.WIREGUARD_PREFIX, 0o750),
                           (recovery.WIREGUARD_PREFIX + "/identity.json", 0o400)):
            with self.subTest(path=path):
                manifest = json.loads(original)
                next(entry for entry in manifest["entries"] if entry["path"] == path)["mode"] = mode
                manifest_path.write_bytes(json.dumps(manifest).encode())
                self.rejected()
        manifest_path.write_bytes(original)

    def test_links_special_files_and_oversized_inputs_are_rejected(self):
        path = self.wireguard / "private.key"
        outside = self.root / "private.key"
        path.rename(outside)
        path.symlink_to(outside)
        self.rejected()
        path.unlink()
        os.link(outside, path)
        self.rejected()
        path.unlink()
        os.mkfifo(path, 0o600)
        self.rejected()
        path.unlink()
        outside.rename(path)
        moved = self.root / "wireguard"
        self.wireguard.rename(moved)
        self.wireguard.symlink_to(moved, target_is_directory=True)
        self.rejected()
        self.wireguard.unlink()
        moved.rename(self.wireguard)
        for filename, limit in (("identity.json", 4096), ("private.key", 45), ("wg-padm.conf", 4096)):
            with self.subTest(filename=filename):
                path = self.wireguard / filename
                original = path.read_bytes()
                os.truncate(path, limit + 1)
                self.rejected()
                path.write_bytes(original)

    def test_changed_file_or_parent_during_validation_is_rejected(self):
        original = recovery.transaction_read

        def changed_read(owner, name, **kwargs):
            result = original(owner, name, **kwargs)
            if name == "private.key":
                path = self.wireguard / name
                info = path.stat()
                os.utime(path, ns=(info.st_atime_ns, info.st_mtime_ns + 1_000_000))
            return result

        with mock.patch.object(recovery, "transaction_read", side_effect=changed_read):
            self.rejected()
        self.seal()

        def replaced_parent(owner, name, **kwargs):
            result = original(owner, name, **kwargs)
            if name == "wg-padm.conf":
                moved = self.root / "moved-wireguard"
                self.wireguard.rename(moved)
                self.wireguard.mkdir(mode=0o700)
                for child in moved.iterdir():
                    self.put(child.name, child.read_bytes())
            return result

        with mock.patch.object(recovery, "transaction_read", side_effect=replaced_parent):
            self.rejected()


class ControllerInputTests(unittest.TestCase):
    def setUp(self):
        self.wg = WireGuardInputTests()
        with mock.patch.dict(os.environ, {"TMPDIR": "/root"}):
            self.wg.setUp()
        self.addCleanup(self.wg.doCleanups)
        self.root, self.source = self.wg.root, self.wg.source
        self.spec = copy.deepcopy(self.wg.spec)
        account = {
            "id": "00000003-1111-4111-8111-000000000003",
            "name": SECRET.decode(), "enabled": True,
            "uuid": "00000103-1111-4111-8111-000000000103",
            "password": "ControllerFixturePassword.0123456789",
            "shadowsocks_password": None, "listeners": ["entry-main"],
        }
        self.spec["accounts"] = [account]
        accounts = [{key: value for key, value in account.items() if key != "listeners"}]
        digest = hashlib.sha256(json.dumps(
            accounts, sort_keys=True, ensure_ascii=True, separators=(",", ":")).encode()).hexdigest()
        self.spec["control"] = {
            "schema_version": 1, "role": "main",
            "node_id": "00000001-1111-4111-8111-000000000001",
            "listen": {"interface": "wg-padm", "address": "10.77.0.1", "port": 18080},
            "peer": {"id": "00000002-1111-4111-8111-000000000002", "address": "10.77.0.2",
                     "enabled": True, "expires_at": 2000000000, "token_sha256": "a" * 64},
            "revision": 37, "last_digest": digest,
        }
        self.state = {key: copy.deepcopy(value) for key, value in self.spec["control"].items()
                      if key != "last_digest"}
        self.state["accounts"] = accounts
        self.spec_path = self.source / "config/spec.json"
        self.state_path = self.source / "config/control/state.json"
        self.state_path.parent.mkdir(mode=0o700)
        self.draft = self.root / "draft"
        self.draft.mkdir(mode=0o700)
        self.output = self.draft / "controller-spec.json"
        self.seal()

    def seal(self):
        for path, value in ((self.spec_path, self.spec), (self.state_path, self.state)):
            path.write_text(json.dumps(value))
            path.chmod(0o600)
        self.wg.seal()

    def snapshot(self):
        return {path: (path.read_bytes() if path.is_file() else None,
                       recovery.signature(path.stat())) for path in self.source.rglob("*")}

    def rejected(self):
        with self.assertRaises((ValueError, OSError, KeyError)):
            recovery.controller_inputs(str(self.source), str(self.output))
        self.assertFalse(self.output.exists())

    def prepare_v2(self):
        control = self.spec["control"]
        control["schema_version"] = 2
        control["peers"] = [
            {"id": "00000004-1111-4111-8111-000000000004", "address": "10.77.0.3",
             "enabled": False, "expires_at": 1, "token_sha256": "b" * 64},
            control.pop("peer"),
        ]
        self.state = {key: copy.deepcopy(value) for key, value in control.items()
                      if key != "last_digest"}
        self.state["accounts"] = [
            {key: value for key, value in account.items() if key != "listeners"}
            for account in self.spec["accounts"]]
        self.wg.put("wg-padm.conf", self.wg.helper.configuration_peers(
            self.wg.identity, self.wg.private, [
                {"address": "10.77.0.2", "public_key": self.wg.peer_public,
                 "endpoint": "198.51.100.2:51820"},
                {"address": "10.77.0.3", "public_key": base64.b64encode(b"D" * 32).decode(),
                 "endpoint": None},
                {"address": "10.77.0.4", "public_key": base64.b64encode(b"E" * 32).decode(),
                 "endpoint": "198.51.100.4:51820"},
            ]))
        self.seal()

    def test_v2_rebuild_keeps_peer_order_unregistered_wireguard_and_source(self):
        self.prepare_v2()
        before = self.snapshot()
        expected = {"rebuilt_controller": True, "controller_accounts": 1}
        with mock.patch.object(recovery.secrets, "token_bytes", side_effect=AssertionError):
            self.assertEqual(recovery.controller_inputs(str(self.source)), expected)
        self.assertEqual(recovery.controller_inputs(str(self.source), str(self.output)), expected)
        result = json.loads(self.output.read_bytes())
        control, previous = result["control"], self.spec["control"]
        old_ids = {previous["node_id"]} | {peer["id"] for peer in previous["peers"]}
        old_ids.update(value for account in self.spec["accounts"]
                       for value in (account["id"], account["uuid"]))
        new_ids = [control["node_id"]] + [peer["id"] for peer in control["peers"]]
        self.assertEqual(len(new_ids), len(set(new_ids)))
        self.assertTrue(set(new_ids).isdisjoint(old_ids))
        tokens = [peer["token_sha256"] for peer in control["peers"]]
        self.assertEqual(len(tokens), len(set(tokens)))
        self.assertTrue(set(tokens).isdisjoint(peer["token_sha256"] for peer in previous["peers"]))
        self.assertEqual([peer["address"] for peer in control["peers"]], ["10.77.0.3", "10.77.0.2"])
        self.assertTrue(all(peer["enabled"] is False and peer["expires_at"] == 1
                            for peer in control["peers"]))
        self.assertEqual(control["revision"], 0)
        self.assertIsNone(control["last_digest"])
        restored = copy.deepcopy(result)
        restored["control"].update(
            node_id=previous["node_id"], revision=previous["revision"],
            last_digest=previous["last_digest"])
        for peer, old in zip(restored["control"]["peers"], previous["peers"]):
            for key in ("id", "token_sha256", "enabled", "expires_at"):
                peer[key] = old[key]
        self.assertEqual(restored, self.spec)
        self.assertEqual(stat.S_IMODE(self.output.stat().st_mode), 0o600)
        self.assertEqual(before, self.snapshot())
        cli = subprocess.run(
            [sys.executable, "-B", str(HELPER), "controller-inputs", "--directory", str(self.source)],
            capture_output=True, check=True)
        self.assertEqual(json.loads(cli.stdout), expected)
        self.assertEqual(cli.stderr, b"")
        for private in (SECRET, self.wg.private.encode(), previous["node_id"].encode()):
            self.assertNotIn(private, cli.stdout)

    def test_v2_rebuild_retries_old_business_and_new_identity_and_token_collisions(self):
        self.prepare_v2()
        old_tokens = [b"E" * 32, b"F" * 32]
        for state in (self.spec["control"], self.state):
            for peer, token in zip(state["peers"], old_tokens):
                peer["token_sha256"] = hashlib.sha256(token).hexdigest()
        self.seal()
        old_ids = [self.spec["control"]["node_id"]] + [
            peer["id"] for peer in self.spec["control"]["peers"]] + [
            self.spec["accounts"][0]["id"], self.spec["accounts"][0]["uuid"]]
        new_ids = [f"0000001{index}-1111-4111-8111-00000000001{index}" for index in range(3)]
        identity_inputs = [uuid.UUID(value).bytes for value in old_ids + [
            new_ids[0], new_ids[0], new_ids[1], new_ids[1], new_ids[2]]]
        token_inputs = old_tokens + [b"G" * 32, b"G" * 32, old_tokens[1], b"H" * 32]
        with mock.patch.object(recovery.secrets, "token_bytes",
                               side_effect=identity_inputs + token_inputs):
            recovery.controller_inputs(str(self.source), str(self.output))
        control = json.loads(self.output.read_bytes())["control"]
        self.assertEqual([control["node_id"]] + [peer["id"] for peer in control["peers"]], new_ids)
        self.assertEqual([peer["token_sha256"] for peer in control["peers"]],
                         [hashlib.sha256(token).hexdigest() for token in (b"G" * 32, b"H" * 32)])

    def test_v2_state_order_registered_addresses_and_single_peer_role_boundaries(self):
        self.prepare_v2()
        original_spec, original_state = copy.deepcopy(self.spec), copy.deepcopy(self.state)
        for changes in ("missing-peer", "listen", "state-order", "state-peer",
                        "duplicate-id", "duplicate-token", "empty", "v1"):
            with self.subTest(changes=changes):
                self.spec, self.state = copy.deepcopy(original_spec), copy.deepcopy(original_state)
                if changes == "state-order":
                    self.state["peers"].reverse()
                elif changes == "state-peer":
                    self.state["peers"][0]["address"] = "10.77.0.5"
                else:
                    for control in (self.spec["control"], self.state):
                        if changes == "missing-peer":
                            control["peers"][0]["address"] = "10.77.0.5"
                        elif changes == "listen":
                            control["listen"]["address"] = "10.77.0.5"
                        elif changes in ("duplicate-id", "duplicate-token"):
                            key = "id" if changes == "duplicate-id" else "token_sha256"
                            control["peers"][0][key] = control["peers"][1][key]
                        elif changes == "empty":
                            control["peers"] = []
                        else:
                            control["schema_version"] = 1
                            control["peer"] = control.pop("peers")[0]
                self.seal()
                before = self.snapshot()
                self.rejected()
                self.assertEqual(before, self.snapshot())

    def test_read_only_check_and_fresh_private_spec_change_only_seven_fields(self):
        before = self.snapshot()
        expected = {"rebuilt_controller": True, "controller_accounts": 1}
        with mock.patch.object(recovery.secrets, "token_bytes", side_effect=AssertionError):
            self.assertEqual(recovery.controller_inputs(str(self.source)), expected)
        self.assertEqual(recovery.controller_inputs(str(self.source), str(self.output)), expected)
        self.assertEqual(stat.S_IMODE(self.output.stat().st_mode), 0o600)
        self.assertEqual((self.output.stat().st_uid, self.output.stat().st_gid), (0, 0))
        result = json.loads(self.output.read_bytes())
        control, previous = result["control"], self.spec["control"]
        self.assertNotIn(control["node_id"], (previous["node_id"], previous["peer"]["id"]))
        self.assertNotIn(control["peer"]["id"],
                         (previous["node_id"], previous["peer"]["id"], control["node_id"]))
        self.assertNotEqual(control["peer"]["token_sha256"], previous["peer"]["token_sha256"])
        self.assertIs(control["peer"]["enabled"], False)
        self.assertEqual(control["peer"]["expires_at"], 1)
        self.assertEqual(control["revision"], 0)
        self.assertIsNone(control["last_digest"])
        restored = copy.deepcopy(result)
        restored["control"].update(
            node_id=previous["node_id"], revision=previous["revision"],
            last_digest=previous["last_digest"])
        for key in ("id", "token_sha256", "enabled", "expires_at"):
            restored["control"]["peer"][key] = previous["peer"][key]
        self.assertEqual(restored, self.spec)
        second = self.draft / "second.json"
        recovery.controller_inputs(str(self.source), str(second))
        self.assertNotEqual(json.loads(second.read_bytes())["control"]["node_id"], control["node_id"])
        self.assertEqual(before, self.snapshot())
        bundle = self.root / "bundle"
        for relative in ("lib/recovery.py", "lib/wireguard-config.py",
                         "images/ops/control_state.py", "images/ops/control_api.py",
                         "images/ops/control_sync.py"):
            target = bundle / relative
            target.parent.mkdir(parents=True, mode=0o711, exist_ok=True)
            target.write_bytes((HELPER.parent.parent / relative).read_bytes())
            target.chmod(0o640)
            os.chown(target, 10001, 10001)
        for parent in (bundle, bundle / "lib", bundle / "images", bundle / "images/ops"):
            parent.chmod(0o711)
            os.chown(parent, 10001, 10001)
        cli = subprocess.run(
            [sys.executable, "-B", str(bundle / "lib/recovery.py"),
             "controller-inputs", "--directory", str(self.source)],
            capture_output=True, check=True)
        self.assertEqual(json.loads(cli.stdout), expected)
        self.assertEqual(cli.stderr, b"")
        for private in (SECRET, previous["node_id"].encode(), self.wg.private.encode()):
            self.assertNotIn(private, cli.stdout)

    def test_state_is_required_exact_and_matches_published_accounts(self):
        original_spec, original_state = copy.deepcopy(self.spec), copy.deepcopy(self.state)
        for changes in ("extra-state", "revision", "digest", "accounts"):
            with self.subTest(changes=changes):
                self.spec, self.state = copy.deepcopy(original_spec), copy.deepcopy(original_state)
                if changes == "extra-state":
                    self.state["extra"] = "unknown"
                elif changes == "revision":
                    self.state["revision"] += 1
                elif changes == "digest":
                    self.spec["control"]["last_digest"] = "f" * 64
                else:
                    self.spec["accounts"][0]["password"] = "ChangedControllerPassword.0123"
                self.seal()
                self.rejected()
        self.spec, self.state = original_spec, original_state
        self.seal()
        self.state_path.unlink()
        self.wg.seal()
        self.rejected()
        self.seal()
        extra = self.state_path.with_name("unknown.json")
        extra.write_bytes(b"{}\n")
        extra.chmod(0o600)
        self.wg.seal()
        self.rejected()

    def test_main_role_single_peer_and_original_tuple_are_required(self):
        original_spec, original_state = copy.deepcopy(self.spec), copy.deepcopy(self.state)
        for changes in ("version", "control-version", "controlled", "integration", "tuple"):
            with self.subTest(changes=changes):
                self.spec, self.state = copy.deepcopy(original_spec), copy.deepcopy(original_state)
                if changes == "version":
                    self.spec["schema_version"] = 2
                elif changes == "control-version":
                    for value in (self.spec["control"], self.state):
                        value["schema_version"] = 3
                        value["peers"] = [value.pop("peer")]
                elif changes == "controlled":
                    self.spec["control_sync"] = {}
                elif changes == "integration":
                    self.spec["host_integrations"].append({"type": "fail2ban-control"})
                else:
                    self.spec["control"]["listen"]["address"] = "10.77.0.3"
                    self.state["listen"]["address"] = "10.77.0.3"
                self.seal()
                self.rejected()
        self.spec, self.state = original_spec, original_state
        self.seal()
        (self.source / recovery.WIREGUARD_PREFIX / "private.key").unlink()
        self.wg.seal()
        self.rejected()

    def test_control_schedules_authorizations_and_source_evidence_are_rejected(self):
        for relative in ("data/control-log/schedule.json", "secrets/control-sync/request.json",
                         "data/control-source/challenge.json", "logs/control/source.receipt"):
            with self.subTest(relative=relative):
                path = self.source / relative
                path.parent.mkdir(parents=True, mode=0o700)
                path.write_bytes(b'{"schema_version":1,"enabled":false}\n')
                path.chmod(0o600)
                self.wg.seal()
                self.rejected()
                path.unlink()
                path.parent.rmdir()
        self.wg.seal()
        recovery.controller_inputs(str(self.source))

    def test_manifest_drift_private_state_and_read_mutation_fail_before_output(self):
        original = self.state_path.read_bytes()
        self.state_path.write_bytes(original + b"\n")
        self.rejected()
        self.state_path.write_bytes(original)
        self.state_path.chmod(0o640)
        self.rejected()
        self.state_path.chmod(0o600)
        original_read = recovery.transaction_read

        def changed_read(owner, name, *args, **kwargs):
            result = original_read(owner, name, *args, **kwargs)
            if name == "state.json":
                self.state_path.write_bytes(original + b"\n")
            return result

        with mock.patch.object(recovery, "transaction_read", side_effect=changed_read):
            self.rejected()
        self.state_path.write_bytes(original)
        original_write = recovery.transaction_write

        def changed_write(owner, name, data):
            original_write(owner, name, data)
            self.state_path.write_bytes(original + b"\n")

        with mock.patch.object(recovery, "transaction_write", side_effect=changed_write):
            self.rejected()

    def test_existing_or_linked_output_and_source_output_are_rejected(self):
        marker = SECRET + b"-keep"
        self.output.write_bytes(marker)
        self.output.chmod(0o600)
        with self.assertRaises(FileExistsError):
            recovery.controller_inputs(str(self.source), str(self.output))
        self.assertEqual(self.output.read_bytes(), marker)
        self.output.unlink()
        outside = self.root / "outside"
        outside.write_bytes(marker)
        self.output.symlink_to(outside)
        with self.assertRaises(OSError):
            recovery.controller_inputs(str(self.source), str(self.output))
        self.assertEqual(outside.read_bytes(), marker)
        self.output.unlink()
        with self.assertRaises(ValueError):
            recovery.controller_inputs(str(self.source), str(self.source / "new-spec.json"))
        self.assertFalse((self.source / "new-spec.json").exists())


class GeoInputTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix="padm-geo-recovery-",
                                                     dir=os.environ["TMPDIR"])
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.source = self.root / "source"
        self.geo = self.source / "config/xray/geo"
        self.geo.mkdir(parents=True, mode=0o700)
        for name in recovery.REQUIRED:
            path = self.source / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"docker\n" if name == "mode" else b"{}\n")
            path.chmod(0o600)
        self.destination = self.root / "candidate"
        (self.destination / "config/xray").mkdir(parents=True)
        self.payload = {"geoip.dat": b"\x00\xffip\n", "geosite.dat": b"\x00\xfesite\n"}
        for name, data in self.payload.items():
            path = self.geo / name
            path.write_bytes(data)
            path.chmod(0o600)
        self.state = {"schema_version": 1, "version": "202610170001", "enabled": False,
                      "sha256": {name: recovery.hashlib.sha256(data).hexdigest()
                                 for name, data in self.payload.items()}}
        self.put_state(self.state)

    def seal(self):
        archive = self.root / "source.tar"
        if archive.exists():
            archive.unlink()
        recovery.export_archive(str(self.source), str(archive))
        with tarfile.open(archive, "r:") as source:
            path = self.source / recovery.MANIFEST
            path.write_bytes(source.extractfile(recovery.MANIFEST).read())
            path.chmod(0o600)

    def put_state(self, state):
        path = self.geo / "state.json"
        path.write_bytes(state if isinstance(state, bytes) else
                         (json.dumps(state, indent=3) + "\n\n").encode())
        path.chmod(0o600)
        self.seal()

    def rejected(self):
        with self.assertRaises((ValueError, OSError)):
            recovery.geo_inputs(str(self.source), str(self.destination))
        self.assertFalse((self.destination / "config/xray/geo").exists())

    def test_exact_private_copy_streaming_and_cli_summary(self):
        payload = b"\x00\xff" * (recovery.CHUNK + 17)
        (self.geo / "geoip.dat").write_bytes(payload)
        self.state["sha256"]["geoip.dat"] = recovery.hashlib.sha256(payload).hexdigest()
        self.put_state(self.state)
        original = os.read

        def bounded_read(fd, size):
            self.assertLessEqual(size, recovery.CHUNK)
            return original(fd, size)

        with mock.patch.object(recovery.os, "read", side_effect=bounded_read):
            self.assertEqual(recovery.geo_inputs(str(self.source), str(self.destination)),
                             {"geo_files": 3})
        target = self.destination / "config/xray/geo"
        self.assertEqual(stat.S_IMODE(target.stat().st_mode), 0o700)
        for path in self.geo.iterdir():
            copied = target / path.name
            self.assertEqual(copied.read_bytes(), path.read_bytes())
            self.assertEqual(stat.S_IMODE(copied.stat().st_mode), 0o600)
            self.assertEqual((copied.stat().st_uid, copied.stat().st_gid), (0, 0))
        with self.assertRaises(FileExistsError):
            recovery.geo_inputs(str(self.source), str(self.destination))
        result = subprocess.run([sys.executable, "-B", str(HELPER), "geo-inputs",
                                 "--directory", str(self.source)], capture_output=True, check=True)
        self.assertEqual(json.loads(result.stdout), {"geo_files": 3})
        self.assertEqual(result.stderr, b"")

    def test_absent_geo_compatibility_and_exact_manifest_files(self):
        for path in self.geo.iterdir():
            path.unlink()
        self.geo.rmdir()
        self.geo.parent.rmdir()
        self.seal()
        self.assertEqual(recovery.geo_inputs(str(self.source), str(self.destination)), {"geo_files": 0})
        self.geo.mkdir(parents=True, mode=0o700)
        self.rejected()
        self.seal()
        self.rejected()

    def test_enabled_schedule_preserves_state_bytes(self):
        self.state["enabled"] = True
        self.put_state(self.state)
        self.assertEqual(recovery.geo_inputs(str(self.source), str(self.destination)), {"geo_files": 3})
        self.assertEqual((self.destination / "config/xray/geo/state.json").read_bytes(),
                         (self.geo / "state.json").read_bytes())

    def test_state_schema_fixed_version_boolean_schedule_and_digest_contract(self):
        invalid = []
        for key, value in (("schema_version", True), ("enabled", "true"), ("enabled", 0),
                           ("enabled", None),
                           ("version", "latest"), ("version", ""), ("version", "bad/tag"),
                           ("version", "x" * 129), ("sha256", {}),
                           ("sha256", {"geoip.dat": "A" * 64, "geosite.dat": "0" * 64})):
            state = copy.deepcopy(self.state)
            state[key] = value
            invalid.append(state)
        invalid.extend([dict(self.state, extra="unexpected"),
                        b'{"schema_version":1,"schema_version":1}', b"[]", b""])
        for state in invalid:
            with self.subTest(state=state):
                self.put_state(state)
                self.rejected()
        self.put_state(self.state)
        (self.geo / "geoip.dat").write_bytes(b"changed")
        self.seal()
        self.rejected()

    def test_missing_extra_empty_and_changed_manifest_data_rejected(self):
        path = self.geo / "geoip.dat"
        path.write_bytes(b"changed")
        self.rejected()
        path.write_bytes(self.payload[path.name])
        path.unlink()
        self.rejected()
        path.write_bytes(b"")
        path.chmod(0o600)
        self.state["sha256"][path.name] = recovery.hashlib.sha256(b"").hexdigest()
        self.put_state(self.state)
        self.rejected()
        path.write_bytes(self.payload[path.name])
        self.state["sha256"][path.name] = recovery.hashlib.sha256(path.read_bytes()).hexdigest()
        self.put_state(self.state)
        extra = self.geo / "extra"
        extra.write_bytes(b"extra")
        extra.chmod(0o600)
        self.rejected()
        self.seal()
        self.rejected()

    def test_size_boundaries_are_checked_before_streaming(self):
        path = self.geo / "geoip.dat"
        os.truncate(path, recovery.MAX_GEO_FILE + 1)
        with mock.patch.object(recovery, "geo_stream", side_effect=AssertionError("超限文件被读取")):
            self.rejected()
        path.write_bytes(self.payload[path.name])
        path = self.geo / "state.json"
        os.truncate(path, recovery.MAX_TRANSACTION_FILE + 1)
        inode = path.stat().st_ino
        original = os.read

        def bounded_read(fd, size):
            self.assertNotEqual(os.fstat(fd).st_ino, inode, "超限 state 被读取")
            return original(fd, size)

        with mock.patch.object(recovery.os, "read", side_effect=bounded_read):
            self.rejected()

    def test_unsafe_files_directories_and_links_rejected(self):
        path = self.geo / "geoip.dat"
        path.chmod(0o640)
        self.rejected()
        path.chmod(0o600)
        self.geo.chmod(0o750)
        self.rejected()
        self.geo.chmod(0o700)
        outside = self.root / "outside"
        path.rename(outside)
        path.symlink_to(outside)
        self.rejected()
        path.unlink()
        os.link(outside, path)
        self.rejected()
        path.unlink()
        path.mkdir()
        self.rejected()

    def test_stream_mutation_and_path_replacement_rejected_before_destination(self):
        path = self.geo / "geoip.dat"
        inode = path.stat().st_ino
        original = os.read

        def changed_read(fd, size):
            data = original(fd, size)
            if data and os.fstat(fd).st_ino == inode:
                path.write_bytes(b"changed")
            return data

        with mock.patch.object(recovery.os, "read", side_effect=changed_read):
            self.rejected()
        path.write_bytes(self.payload[path.name])
        self.seal()
        original_stream = recovery.geo_stream

        def replaced_stream(fd, size, target=None):
            digest = original_stream(fd, size, target)
            if os.fstat(fd).st_ino == inode and target is None:
                path.rename(self.root / "moved.dat")
                path.write_bytes(self.payload[path.name])
                path.chmod(0o600)
            return digest

        with mock.patch.object(recovery, "geo_stream", side_effect=replaced_stream):
            self.rejected()


class RecoveryTransactionTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix="padm-transaction-", dir=os.environ["TMPDIR"])
        self.addCleanup(self.directory.cleanup)
        self.base = Path(self.directory.name)
        self.root = self.base / "state"
        self.root.mkdir(mode=0o750)
        self.project = "padm-test"
        self.candidate = self.root / ".candidate.Abc123"
        self.candidate.mkdir(mode=0o750)
        self.source = {
            "compose.json": json.dumps({"name": self.project}).encode(),
            "images.runtime.env": b"XRAY_IMAGE=" + SECRET + b"\n",
            "deployment.json": json.dumps({"compose": {"project": self.project}}).encode(),
        }
        for name, data in self.source.items():
            path = self.candidate / name
            path.write_bytes(data)
            path.chmod(0o640)
        self.pending = self.root / recovery.TRANSACTION

    def prepare(self, stage=None):
        return recovery.transaction_prepare(str(self.root), self.project, str(self.candidate),
                                            str(stage) if stage is not None else None)

    def check(self):
        return recovery.transaction_check(str(self.root), self.project)

    def cli(self, action, *arguments):
        return subprocess.run(
            [sys.executable, "-B", str(HELPER), "transaction-" + action,
             "--root", str(self.root), "--project", self.project, *arguments],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False,
            env={**os.environ, "TMPDIR": str(self.base / "missing")},
        )

    def write_metadata(self, metadata, directory=None):
        path = (directory or self.pending) / recovery.TRANSACTION_METADATA
        path.write_bytes(recovery.transaction_encoded(metadata))

    def snapshot(self, job="traffic"):
        snapshot = self.pending / (job + "-source")
        snapshot.mkdir(mode=0o700)
        return snapshot

    def save_schedule(self, snapshot, job="traffic"):
        return recovery.transaction_schedule_save(
            str(self.root), self.project, str(snapshot), "/etc/systemd/system", 1, 0, 1, job,
        )

    def test_prepare_persists_private_copies_and_original_directory_metadata(self):
        (self.root / "config").mkdir(mode=0o750)
        (self.root / "secrets").mkdir(mode=0o700)
        stage = self.root / ".recovery.Def456"
        stage.mkdir(mode=0o700)
        metadata = self.prepare(stage)
        self.assertEqual(metadata["directories"]["config"],
                         {"exists": True, "mode": 0o750, "uid": 0, "gid": 0})
        self.assertEqual(metadata["directories"]["data"], {"exists": False})
        self.assertEqual(metadata["input_stage"], stage.name)
        self.assertEqual(self.check(), (metadata, None))
        self.assertEqual(stat.S_IMODE(self.pending.stat().st_mode), 0o700)
        for path in self.pending.iterdir():
            self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o600)
            self.assertEqual((path.stat().st_uid, path.stat().st_gid, path.stat().st_nlink),
                             (0, 0, 1))
        self.assertEqual((self.pending / "images.env").read_bytes(), self.source["images.runtime.env"])
        for path in self.candidate.iterdir():
            path.unlink()
        self.candidate.rmdir()
        result = self.cli("check")
        self.assertEqual(result.returncode, 0, result.stderr.decode())
        self.assertEqual(json.loads(result.stdout), {"state": "active"})
        result = self.cli("metadata")
        self.assertEqual(json.loads(result.stdout), metadata)
        self.assertNotIn(SECRET, result.stdout + result.stderr)

    def test_begin_registers_paths_before_creation_and_only_exact_candidate_can_activate(self):
        result = self.cli("begin")
        self.assertEqual(result.returncode, 0, result.stderr.decode())
        metadata = json.loads(result.stdout)
        candidate = self.root / metadata["candidate"]
        stage = self.root / metadata["input_stage"]
        self.assertEqual(metadata["state"], "preparing")
        self.assertFalse(candidate.exists())
        self.assertFalse(stage.exists())
        self.assertEqual(self.check(), (metadata, None))
        for action in (self.prepare, lambda: recovery.transaction_commit(str(self.root), self.project)):
            with self.assertRaises(ValueError):
                action()
        candidate.mkdir(mode=0o750)
        stage.mkdir(mode=0o700)
        for name, data in self.source.items():
            path = candidate / name
            path.write_bytes(data)
            path.chmod(0o640)
        actual = recovery.transaction_prepare(str(self.root), self.project, str(candidate), str(stage))
        self.assertEqual(actual["state"], "active")
        self.assertEqual(actual["directories"], metadata["directories"])
        self.assertEqual(self.check(), (actual, None))

    def test_unpublished_marker_accepts_only_private_bounded_metadata_and_no_paths(self):
        self.pending.mkdir(mode=0o700)
        path = self.pending / recovery.TRANSACTION_NEXT
        path.write_bytes(b'{"schema_version":')
        path.chmod(0o600)
        self.assertEqual(self.check(), ({"state": "unpublished"}, None))
        for kind in ("public", "owner", "hardlink", "symlink", "extra", "oversize"):
            with self.subTest(kind=kind):
                if kind == "public":
                    path.chmod(0o640)
                elif kind == "owner":
                    os.chown(path, 65534, 65534)
                elif kind == "hardlink":
                    os.link(path, self.base / "unpublished-alias")
                elif kind == "symlink":
                    path.unlink()
                    path.symlink_to(self.candidate / "images.runtime.env")
                elif kind == "extra":
                    (self.pending / "unregistered").write_bytes(SECRET)
                else:
                    with path.open("r+b") as target:
                        target.truncate(recovery.MAX_TRANSACTION_METADATA + 1)
                with self.assertRaises((ValueError, OSError)):
                    self.check()
                with self.assertRaises((ValueError, OSError)):
                    recovery.transaction_clean(str(self.root), self.project)
                if kind == "hardlink":
                    (self.base / "unpublished-alias").unlink()
                if kind == "extra":
                    (self.pending / "unregistered").unlink()
                if path.is_symlink():
                    path.unlink()
                path.write_bytes(b'{"schema_version":')
                path.chmod(0o600)
                os.chown(path, 0, 0)
        result = self.cli("clean")
        self.assertEqual(result.returncode, 0, result.stderr.decode())
        self.assertFalse(self.pending.exists())
        self.assertEqual((self.candidate / "images.runtime.env").read_bytes(),
                         self.source["images.runtime.env"])

    def test_preparing_rejects_changed_skeleton_and_unsafe_registered_tree(self):
        metadata = recovery.transaction_begin(str(self.root), self.project)
        stage = self.root / metadata["input_stage"]
        stage.mkdir(mode=0o700)
        path = stage / "partial"
        path.write_bytes(SECRET)
        path.chmod(0o600)
        for kind in ("symlink", "hardlink", "public", "owner", "stage-mode", "stage-link"):
            with self.subTest(kind=kind):
                if kind == "symlink":
                    path.unlink()
                    path.symlink_to(self.candidate / "images.runtime.env")
                elif kind == "hardlink":
                    os.link(path, self.base / "preparing-alias")
                elif kind == "public":
                    path.chmod(0o666)
                elif kind == "owner":
                    os.chown(path, 65534, 65534)
                elif kind == "stage-mode":
                    stage.chmod(0o750)
                else:
                    path.unlink()
                    stage.rmdir()
                    stage.symlink_to(self.candidate, target_is_directory=True)
                with self.assertRaises((ValueError, OSError)):
                    self.check()
                self.assertEqual((self.candidate / "images.runtime.env").read_bytes(),
                                 self.source["images.runtime.env"])
                if kind == "hardlink":
                    (self.base / "preparing-alias").unlink()
                if kind == "stage-link":
                    stage.unlink()
                    stage.mkdir(mode=0o700)
                if path.is_symlink():
                    path.unlink()
                path.write_bytes(SECRET)
                path.chmod(0o600)
                os.chown(path, 0, 0)
                stage.chmod(0o700)
        skeleton = self.root / "data"
        skeleton.mkdir(mode=0o750)
        with self.assertRaises(ValueError):
            self.check()
        skeleton.rmdir()
        self.assertEqual(self.check(), (metadata, None))

    def test_commit_is_atomic_idempotent_and_clean_removes_registration(self):
        self.prepare()
        original = recovery.transaction_write

        def interrupted_write(parent, name, data):
            original(parent, name, data)
            raise SystemExit(143)

        with mock.patch.object(recovery, "transaction_write", side_effect=interrupted_write):
            with self.assertRaises(SystemExit):
                recovery.transaction_commit(str(self.root), self.project)
        self.assertEqual(self.check()[0]["state"], "active")
        self.assertFalse((self.pending / recovery.TRANSACTION_NEXT).exists())
        self.assertEqual(list(self.root.glob(".restore-metadata-*")), [])
        recovery.transaction_commit(str(self.root), self.project)
        before = (self.pending / recovery.TRANSACTION_METADATA).stat().st_mtime_ns
        recovery.transaction_commit(str(self.root), self.project)
        self.assertEqual((self.pending / recovery.TRANSACTION_METADATA).stat().st_mtime_ns, before)
        self.assertEqual(self.check()[0]["state"], "committed")
        recovery.transaction_clean(str(self.root), self.project)
        self.assertFalse(self.pending.exists())
        self.assertTrue(self.candidate.is_dir())

    def test_sigkill_keeps_partial_writes_registered_and_cross_process_cleanable(self):
        script = """
import importlib.util
import os
import signal
import sys

spec = importlib.util.spec_from_file_location("recovery", sys.argv[1])
recovery = importlib.util.module_from_spec(spec)
spec.loader.exec_module(recovery)
root, project, phase = sys.argv[2:]
job = "geo" if phase.startswith("geo-") else "traffic"
phase = phase.removeprefix("geo-")
write = recovery.transaction_write
replace = recovery.os.replace
rename = recovery.os.rename
mkdir = recovery.os.mkdir

def kill():
    os.kill(os.getpid(), signal.SIGKILL)

def interrupted_write(parent, name, data):
    if (phase == "begin-partial" and name == recovery.TRANSACTION_NEXT
            or phase == "activate-partial" and name == "compose.json"):
        write(parent, name, data[:len(data) // 2])
        kill()
    if phase == "commit-partial" and name == recovery.TRANSACTION_NEXT:
        write(parent, name, data[:len(data) // 2])
        kill()
    if phase == "schedule-partial" and name == "crontab":
        write(parent, name, data[:len(data) // 2])
        kill()
    write(parent, name, data)
    if (phase == "commit-written" and name == recovery.TRANSACTION_NEXT
            or phase == "schedule-written" and name == recovery.TRANSACTION_METADATA
            or phase in ("begin-written", "activate-written")
            and name == recovery.TRANSACTION_NEXT):
        kill()

def interrupted_mkdir(*arguments, **keywords):
    mkdir(*arguments, **keywords)
    if arguments[0] == recovery.TRANSACTION:
        kill()

def interrupted_replace(*arguments, **keywords):
    replace(*arguments, **keywords)
    kill()

def interrupted_rename(*arguments, **keywords):
    rename(*arguments, **keywords)
    kill()

recovery.transaction_write = interrupted_write
if phase in ("begin-published", "activate-published", "commit-published"):
    recovery.os.replace = interrupted_replace
if phase == "begin-created":
    recovery.os.mkdir = interrupted_mkdir
if phase == "schedule-published":
    recovery.os.rename = interrupted_rename
if phase.startswith("begin-"):
    recovery.transaction_begin(root, project)
elif phase.startswith("activate-"):
    recovery.transaction_prepare(root, project, root + "/.candidate.Abc123")
elif phase.startswith("commit-"):
    recovery.transaction_commit(root, project)
else:
    recovery.transaction_schedule_save(root, project, root + "/.restore-pending/" + job + "-source",
                                       "/etc/systemd/system", 1, 0, 1, job)
raise AssertionError("kill point was not reached")
"""
        for phase in ("begin-created", "begin-partial", "begin-written", "begin-published",
                      "activate-partial", "activate-written", "activate-published",
                      "commit-partial", "commit-written", "commit-published",
                      "schedule-partial", "schedule-written", "schedule-published",
                      "geo-schedule-partial", "geo-schedule-written", "geo-schedule-published"):
            with self.subTest(phase=phase):
                job = "geo" if phase.startswith("geo-") else "traffic"
                schedule_phase = phase.removeprefix("geo-")
                if phase.startswith("activate-"):
                    recovery.transaction_begin(str(self.root), self.project, str(self.candidate))
                elif not phase.startswith("begin-"):
                    self.prepare()
                if schedule_phase.startswith("schedule-"):
                    snapshot = self.snapshot(job)
                    for name in recovery.SCHEDULE_JOBS[job]:
                        path = snapshot / name
                        path.write_bytes(SECRET + name.encode())
                        path.chmod(0o600)
                result = subprocess.run(
                    [sys.executable, "-B", "-c", script, str(HELPER), str(self.root),
                     self.project, phase], stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                    check=False,
                )
                self.assertEqual(result.returncode, -signal.SIGKILL, result.stderr.decode())
                checked = self.cli("check")
                self.assertEqual(checked.returncode, 0, checked.stderr.decode())
                expected = "active"
                if phase in ("begin-created", "begin-partial", "begin-written"):
                    expected = "unpublished"
                elif phase in ("begin-published", "activate-partial", "activate-written"):
                    expected = "preparing"
                elif phase == "commit-published":
                    expected = "committed"
                self.assertEqual(json.loads(checked.stdout), {"state": expected})
                schedule = self.cli("schedule-metadata", "--job", job)
                self.assertEqual(schedule.returncode, 0, schedule.stderr.decode())
                self.assertEqual(json.loads(schedule.stdout) is not None,
                                 schedule_phase == "schedule-published")
                if phase in ("commit-partial", "commit-written"):
                    self.assertTrue((self.pending / recovery.TRANSACTION_NEXT).is_file())
                if schedule_phase in ("schedule-partial", "schedule-written"):
                    self.assertTrue((self.pending / (job + "-building")).is_dir())
                cleaned = self.cli("clean")
                self.assertEqual(cleaned.returncode, 0, cleaned.stderr.decode())
                self.assertFalse(self.pending.exists())
                self.assertFalse((self.root / recovery.TRANSACTION_CLEANING).exists())
                self.assertEqual(list(self.root.glob(".restore-*")), [])
                self.assertEqual(list((self.root / "locks").glob("*")), [])
                self.assertEqual((self.candidate / "images.runtime.env").read_bytes(),
                                 self.source["images.runtime.env"])
                self.assertNotIn(SECRET, result.stdout + result.stderr + checked.stdout
                                 + checked.stderr + schedule.stdout + schedule.stderr
                                 + cleaned.stdout + cleaned.stderr)

    def test_staging_rejects_unsafe_files_before_any_cleanup(self):
        self.prepare()
        metadata = (self.pending / recovery.TRANSACTION_METADATA).read_bytes()
        for staging in (recovery.TRANSACTION_NEXT, "traffic-source", "traffic-building"):
            directory = self.pending if staging == recovery.TRANSACTION_NEXT else self.pending / staging
            if directory != self.pending:
                directory.mkdir(mode=0o700)
            name = recovery.TRANSACTION_NEXT if directory == self.pending else "crontab"
            path = directory / name
            for kind in ("public", "owner", "hardlink", "symlink", "directory", "oversize"):
                with self.subTest(staging=staging, kind=kind):
                    path.write_bytes(SECRET)
                    path.chmod(0o600)
                    alias = self.base / "staging-alias"
                    if kind == "public":
                        path.chmod(0o640)
                    elif kind == "owner":
                        os.chown(path, 65534, 65534)
                    elif kind == "hardlink":
                        os.link(path, alias)
                    elif kind == "symlink":
                        path.unlink()
                        path.symlink_to(self.candidate / "images.runtime.env")
                    elif kind == "directory":
                        path.unlink()
                        path.mkdir(mode=0o700)
                    else:
                        limit = (recovery.MAX_TRANSACTION_METADATA if directory == self.pending
                                 else recovery.MAX_TRANSACTION_FILE)
                        with path.open("r+b") as target:
                            target.truncate(limit + 1)
                    before = path.lstat()
                    for action in (self.check, lambda: recovery.transaction_clean(str(self.root),
                                                                                self.project)):
                        with self.assertRaises((ValueError, OSError)):
                            action()
                        self.assertEqual((self.pending / recovery.TRANSACTION_METADATA).read_bytes(),
                                         metadata)
                        self.assertEqual(recovery.signature(path.lstat()),
                                         recovery.signature(before))
                    if alias.exists():
                        alias.unlink()
                    path.rmdir() if kind == "directory" else path.unlink()
            if directory != self.pending:
                extra = directory / "unregistered"
                extra.write_bytes(SECRET)
                extra.chmod(0o600)
                with self.assertRaises(ValueError):
                    self.check()
                extra.unlink()
                for kind in ("public", "owner", "symlink"):
                    with self.subTest(staging=staging, kind=kind):
                        if kind == "public":
                            directory.chmod(0o750)
                        elif kind == "owner":
                            os.chown(directory, 65534, 65534)
                        else:
                            directory.rmdir()
                            directory.symlink_to(self.candidate, target_is_directory=True)
                        with self.assertRaises((ValueError, OSError)):
                            self.check()
                        if kind == "symlink":
                            directory.unlink()
                            directory.mkdir(mode=0o700)
                        directory.chmod(0o700)
                        os.chown(directory, 0, 0)
                directory.rmdir()
        recovery.transaction_clean(str(self.root), self.project)

    def test_prepare_rejects_existing_registration_without_changing_it(self):
        self.prepare()
        before = {path.name: path.read_bytes() for path in self.pending.iterdir()}
        with self.assertRaises(ValueError):
            self.prepare()
        self.assertEqual({path.name: path.read_bytes() for path in self.pending.iterdir()}, before)

    def test_clean_retries_every_partial_unlink_without_touching_candidate(self):
        original = recovery.os.unlink
        cleaning = self.root / recovery.TRANSACTION_CLEANING
        for interrupted_after in range(1, 19):
            with self.subTest(interrupted_after=interrupted_after):
                self.prepare()
                snapshot = self.snapshot()
                for name in recovery.SCHEDULE_FILES:
                    path = snapshot / name
                    path.write_bytes(SECRET)
                    path.chmod(0o600)
                self.save_schedule(snapshot)
                geo_snapshot = self.snapshot("geo")
                for name in recovery.SCHEDULE_JOBS["geo"]:
                    path = geo_snapshot / name
                    path.write_bytes(SECRET)
                    path.chmod(0o600)
                self.save_schedule(geo_snapshot, "geo")
                count = 0

                def interrupted_unlink(*arguments, **keywords):
                    nonlocal count
                    original(*arguments, **keywords)
                    count += 1
                    if count == interrupted_after:
                        raise SystemExit(137)

                with mock.patch.object(recovery.os, "unlink", side_effect=interrupted_unlink):
                    with self.assertRaises(SystemExit):
                        recovery.transaction_clean(str(self.root), self.project)
                self.assertFalse(self.pending.exists())
                self.assertTrue(cleaning.is_dir())
                result = self.cli("clean")
                self.assertEqual(result.returncode, 0, result.stderr.decode())
                self.assertFalse(cleaning.exists())
                self.assertEqual((self.candidate / "images.runtime.env").read_bytes(),
                                 self.source["images.runtime.env"])

    def test_prepare_reaps_interrupted_cleaning_before_new_registration(self):
        self.prepare()
        original = recovery.os.unlink

        def interrupted_unlink(*arguments, **keywords):
            original(*arguments, **keywords)
            raise SystemExit(137)

        with mock.patch.object(recovery.os, "unlink", side_effect=interrupted_unlink):
            with self.assertRaises(SystemExit):
                recovery.transaction_clean(str(self.root), self.project)
        self.prepare()
        self.assertEqual(self.check()[0]["state"], "active")
        self.assertFalse((self.root / recovery.TRANSACTION_CLEANING).exists())

    def test_clean_rejects_unsafe_tombstone_before_removing_anything(self):
        self.prepare()
        cleaning = self.root / recovery.TRANSACTION_CLEANING
        self.pending.rename(cleaning)
        path = cleaning / "images.env"
        original = path.read_bytes()
        for kind in ("public", "foreign", "hardlink", "symlink", "extra", "directory"):
            with self.subTest(kind=kind):
                if kind == "public":
                    path.chmod(0o640)
                elif kind == "foreign":
                    os.chown(path, 65534, 65534)
                elif kind == "hardlink":
                    os.link(path, self.base / "clean-alias")
                elif kind == "symlink":
                    path.unlink()
                    path.symlink_to(self.candidate / "images.runtime.env")
                elif kind == "extra":
                    (cleaning / "unregistered").write_bytes(SECRET)
                else:
                    path.unlink()
                    path.mkdir(mode=0o700)
                with self.assertRaises((ValueError, OSError)):
                    recovery.transaction_clean(str(self.root), self.project)
                self.assertEqual((cleaning / "compose.json").read_bytes(),
                                 self.source["compose.json"])
                if kind == "hardlink":
                    (self.base / "clean-alias").unlink()
                if kind == "extra":
                    (cleaning / "unregistered").unlink()
                if kind == "directory":
                    path.rmdir()
                if path.is_symlink():
                    path.unlink()
                path.write_bytes(original)
                path.chmod(0o600)
                os.chown(path, 0, 0)
        recovery.transaction_clean(str(self.root), self.project)
        with self.assertRaises(ValueError):
            recovery.transaction_clean(str(self.root), self.project)

    def test_prepare_rejects_nonempty_or_unsafe_skeleton(self):
        for kind in ("nonempty", "symlink", "public", "foreign"):
            with self.subTest(kind=kind):
                path = self.root / "data"
                if kind == "symlink":
                    path.symlink_to(self.candidate, target_is_directory=True)
                else:
                    path.mkdir(mode=0o750)
                    if kind == "nonempty":
                        (path / "sentinel").write_bytes(SECRET)
                    elif kind == "public":
                        path.chmod(0o777)
                    else:
                        os.chown(path, 65534, 65534)
                with self.assertRaises((ValueError, OSError)):
                    self.prepare()
                self.assertFalse(self.pending.exists())
                if kind == "nonempty":
                    self.assertEqual((path / "sentinel").read_bytes(), SECRET)
                    (path / "sentinel").unlink()
                path.unlink() if path.is_symlink() else path.rmdir()

    def test_prepare_rejects_unsafe_source_files_without_publishing(self):
        path = self.candidate / "images.runtime.env"
        for kind in ("symlink", "hardlink", "fifo", "public", "foreign", "oversize"):
            with self.subTest(kind=kind):
                path.unlink()
                alias = self.base / "source-alias"
                if kind == "symlink":
                    path.symlink_to(self.candidate / "compose.json")
                elif kind == "fifo":
                    os.mkfifo(path, 0o600)
                else:
                    path.write_bytes(SECRET)
                    path.chmod(0o640)
                    if kind == "hardlink":
                        os.link(path, alias)
                    elif kind == "public":
                        path.chmod(0o644)
                    elif kind == "foreign":
                        os.chown(path, 65534, 65534)
                    else:
                        with path.open("r+b") as target:
                            target.truncate(recovery.MAX_TRANSACTION_FILE + 1)
                with self.assertRaises((ValueError, OSError)):
                    self.prepare()
                self.assertFalse(self.pending.exists())
                self.assertEqual(list(self.root.glob(".restore-building-*")), [])
                if alias.exists():
                    alias.unlink()

    def test_prepare_rejects_wrong_candidate_project_and_escaping_paths(self):
        path = self.candidate / "compose.json"
        path.write_bytes(b'{"name":"another-project"}')
        with self.assertRaises(ValueError):
            self.prepare()
        path.write_bytes(self.source[path.name])
        for candidate in (self.base / self.candidate.name, self.root / ".." / self.candidate.name,
                          self.root / ".candidate.too-long"):
            with self.subTest(candidate=candidate):
                with self.assertRaises((ValueError, OSError)):
                    recovery.transaction_prepare(str(self.root), self.project, str(candidate))
        for stage in (self.candidate, self.base / ".recovery.Abc123"):
            with self.assertRaises(ValueError):
                self.prepare(stage)
        self.assertFalse(self.pending.exists())

    def test_prepare_failure_or_signal_never_publishes_partial_registration(self):
        original = recovery.transaction_write
        for failure in (ValueError("injected"), SystemExit(143)):
            count = 0

            def interrupted_write(parent, name, data):
                nonlocal count
                original(parent, name, data)
                count += 1
                if count == 2:
                    raise failure

            with self.subTest(failure=type(failure).__name__):
                with mock.patch.object(recovery, "transaction_write", side_effect=interrupted_write):
                    with self.assertRaises(type(failure)):
                        self.prepare()
                self.assertFalse(self.pending.exists())
                self.assertEqual(list(self.root.glob(".restore-building-*")), [])

    def test_prepare_rechecks_empty_skeleton_before_publish(self):
        original = recovery.transaction_validate

        def populate_skeleton(directory, root, project, *arguments):
            result = original(directory, root, project, *arguments)
            (self.root / "data").mkdir(mode=0o750)
            (self.root / "data/sentinel").write_bytes(SECRET)
            return result

        with mock.patch.object(recovery, "transaction_validate", side_effect=populate_skeleton):
            with self.assertRaises(ValueError):
                self.prepare()
        self.assertFalse(self.pending.exists())
        self.assertEqual((self.root / "data/sentinel").read_bytes(), SECRET)

    def test_check_rejects_malformed_or_mismatched_metadata(self):
        original = self.prepare()
        for key, value in (("schema_version", True), ("schema_version", 2),
                           ("root", "/other"), ("project", "other"), ("state", "unknown"),
                           ("candidate", "../escape"), ("input_stage", "bad"),
                           ("directories", {}), ("files", {}), ("unexpected", "value")):
            metadata = copy.deepcopy(original)
            metadata[key] = value
            self.write_metadata(metadata)
            with self.subTest(key=key, value=value):
                with self.assertRaises(ValueError):
                    self.check()
        self.write_metadata(original)
        path = self.pending / recovery.TRANSACTION_METADATA
        path.write_bytes(b'{"schema_version":1,' + path.read_bytes()[1:])
        with self.assertRaises(ValueError):
            self.check()

    def test_check_rejects_copy_tampering_and_unregistered_contents(self):
        metadata = self.prepare()
        path = self.pending / "images.env"
        original = path.read_bytes()
        for kind in ("content", "mode", "owner", "hardlink", "symlink", "extra"):
            with self.subTest(kind=kind):
                if kind == "content":
                    path.write_bytes(b"tampered")
                elif kind == "mode":
                    path.chmod(0o640)
                elif kind == "owner":
                    os.chown(path, 65534, 65534)
                elif kind == "hardlink":
                    os.link(path, self.base / "copy-alias")
                elif kind == "symlink":
                    path.unlink()
                    path.symlink_to(self.candidate / "images.runtime.env")
                else:
                    (self.pending / "extra").write_bytes(SECRET)
                with self.assertRaises((ValueError, OSError)):
                    self.check()
                if kind == "hardlink":
                    (self.base / "copy-alias").unlink()
                if kind == "extra":
                    (self.pending / "extra").unlink()
                if path.is_symlink():
                    path.unlink()
                path.write_bytes(original)
                path.chmod(0o600)
                os.chown(path, 0, 0)
        self.assertEqual(self.check()[0], metadata)

    def test_schedule_snapshot_is_private_persistent_and_single_use(self):
        self.prepare()
        result = self.cli("schedule-metadata")
        self.assertEqual(json.loads(result.stdout), None)
        snapshot = self.snapshot()
        for name in recovery.SCHEDULE_FILES:
            path = snapshot / name
            path.write_bytes(SECRET + name.encode())
            path.chmod(0o600)
        saved = self.save_schedule(snapshot)
        self.assertEqual(self.check()[1], saved)
        self.assertEqual(saved["snapshot"], snapshot.name)
        for name in recovery.SCHEDULE_FILES:
            path = self.pending / "traffic-schedule" / name
            self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o600)
            self.assertEqual(path.read_bytes(), SECRET + name.encode())
            (snapshot / name).unlink()
        snapshot.rmdir()
        self.assertEqual(json.loads(self.cli("schedule-metadata").stdout), saved)
        with self.assertRaises(ValueError):
            self.save_schedule(snapshot)
        recovery.transaction_clean(str(self.root), self.project)
        self.assertFalse(self.pending.exists())

    def test_schedule_empty_snapshot_and_committed_save_gate(self):
        self.prepare()
        snapshot = self.snapshot()
        saved = self.save_schedule(snapshot)
        self.assertEqual(saved["files"], {})
        recovery.transaction_commit(str(self.root), self.project)
        self.assertEqual(self.check()[1], saved)
        with self.assertRaises(ValueError):
            self.save_schedule(snapshot)

    def test_geo_and_renewal_schedules_are_independent_and_default_traffic_stays_compatible(self):
        self.prepare()
        traffic = self.save_schedule(self.snapshot())
        for job in ("geo", "renewal"):
            snapshot = self.snapshot(job)
            path = snapshot / ("padm-docker-" + job + ".service")
            path.write_bytes(SECRET)
            path.chmod(0o600)
            saved = self.save_schedule(snapshot, job)
            self.assertEqual(self.check()[1], traffic)
            self.assertEqual(json.loads(self.cli("schedule-metadata").stdout), traffic)
            self.assertEqual(json.loads(self.cli("schedule-metadata", "--job", job).stdout), saved)
            self.assertEqual(saved["snapshot"], job + "-source")
            with self.assertRaises(ValueError):
                self.save_schedule(snapshot, job)
        with self.assertRaises(ValueError):
            self.save_schedule(snapshot, "control-sync")
        for job in ("geo", "renewal"):
            copied = self.pending / (job + "-schedule") / ("padm-docker-" + job + ".service")
            copied.write_bytes(b"tampered")
            with self.assertRaises(ValueError):
                self.check()
            copied.write_bytes(SECRET)
        recovery.transaction_commit(str(self.root), self.project)
        self.assertEqual(self.check()[0]["state"], "committed")
        recovery.transaction_clean(str(self.root), self.project)
        self.assertFalse(self.pending.exists())

    def test_schedule_keeps_legacy_random_snapshot_metadata_readable(self):
        self.prepare()
        saved = self.save_schedule(self.snapshot())
        saved["snapshot"] = "traffic-schedule.Abc123"
        self.write_metadata(saved, self.pending / "traffic-schedule")
        self.assertEqual(self.check()[1], saved)
        recovery.transaction_clean(str(self.root), self.project)

    def test_unit_cross_filesystem_rejects_writes_but_allows_cron_only_check(self):
        self.prepare()
        with tempfile.TemporaryDirectory(prefix="padm-unit-", dir="/dev/shm") as directory:
            unit_dir = Path(directory) / "units"
            unit_dir.mkdir(mode=0o700)
            self.assertNotEqual(unit_dir.stat().st_dev, self.pending.stat().st_dev)
            for job in ("traffic", "geo", "renewal"):
                snapshot = self.snapshot(job)
                service = "padm-docker-" + job + ".service"
                original = unit_dir / service
                original.write_bytes(b"original-" + job.encode())
                original.chmod(0o644)
                (snapshot / service).write_bytes(original.read_bytes())
                (snapshot / service).chmod(0o600)
                recovery.transaction_schedule_save(
                    str(self.root), self.project, str(snapshot), str(unit_dir), 1, 0, 0, job)
                for kind in ("service", "timer"):
                    template = snapshot / ("new." + kind)
                    template.write_bytes(b"replacement-" + kind.encode())
                    template.chmod(0o600)
                before = {path.name: (path.read_bytes(), recovery.signature(path.stat()))
                          for path in unit_dir.iterdir()}
                operations = (
                    {"install": True}, {"kind": "service"}, {"kind": "timer"},
                    {"kind": "service", "restore": True}, {"kind": "timer", "restore": True},
                )
                for operation in operations:
                    with self.subTest(job=job, operation=operation):
                        with self.assertRaises(ValueError):
                            recovery.transaction_unit(str(self.root), self.project, job, **operation)
                        self.assertEqual(
                            {path.name: (path.read_bytes(), recovery.signature(path.stat()))
                             for path in unit_dir.iterdir()}, before)
                        for kind in ("service", "timer"):
                            self.assertEqual((snapshot / ("new." + kind)).read_bytes(),
                                             b"replacement-" + kind.encode())
            recovery.transaction_clean(str(self.root), self.project)
            for path in unit_dir.iterdir():
                path.unlink()
            self.prepare()
            for job in ("traffic", "geo", "renewal"):
                with self.subTest(job=job, operation="cron-only"):
                    snapshot = self.snapshot(job)
                    (snapshot / "crontab").write_bytes(b"# original cron\n")
                    (snapshot / "crontab").chmod(0o600)
                    recovery.transaction_schedule_save(
                        str(self.root), self.project, str(snapshot), str(unit_dir), 0, 0, 0, job)
                    recovery.transaction_unit(str(self.root), self.project, job)
                    self.assertEqual(list(unit_dir.iterdir()), [])

    def test_schedule_rejects_unsafe_snapshot_or_tampered_registration(self):
        self.prepare()
        snapshot = self.snapshot()
        path = snapshot / "crontab"
        path.write_bytes(SECRET)
        path.chmod(0o666)
        with self.assertRaises(ValueError):
            self.save_schedule(snapshot)
        path.chmod(0o600)
        self.assertIsNone(self.check()[1])
        with self.assertRaises(ValueError):
            self.save_schedule(self.base / snapshot.name)
        self.save_schedule(snapshot)
        schedule = self.pending / "traffic-schedule"
        metadata = self.check()[1]
        metadata["timer_active"] = True
        self.write_metadata(metadata, schedule)
        with self.assertRaises(ValueError):
            self.check()

    def test_cli_rejection_does_not_disclose_private_contents(self):
        self.prepare()
        (self.pending / "images.env").write_bytes(SECRET + b"tampered")
        result = self.cli("check")
        self.assertEqual(result.returncode, 15)
        self.assertNotIn(SECRET, result.stdout + result.stderr)
        self.assertEqual(result.stdout, b"")


if __name__ == "__main__":
    unittest.main()
