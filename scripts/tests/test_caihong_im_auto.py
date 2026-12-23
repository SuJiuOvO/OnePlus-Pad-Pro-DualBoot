#!/usr/bin/env python3
"""Unit tests for scripts/rootfs_overlay/usr/local/bin/caihong-im-auto."""

import importlib.machinery
import importlib.util
from pathlib import Path
import signal
import tempfile
import unittest


SCRIPT_PATH = (
    Path(__file__).resolve().parents[1]
    / "rootfs_overlay"
    / "usr"
    / "local"
    / "bin"
    / "caihong-im-auto"
)


def load_module():
    loader = importlib.machinery.SourceFileLoader("caihong_im_auto", str(SCRIPT_PATH))
    spec = importlib.util.spec_from_loader("caihong_im_auto", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


def make_proc_stat(pid: int, comm: str, state: str, ppid: int, starttime: int) -> str:
    # Fields after (comm): 3=state, 4=ppid, 5..21=zeros (17 fields), 22=starttime
    filler = " ".join(["0"] * 17)
    return f"{pid} ({comm}) {state} {ppid} {filler} {starttime} 0 0\n"


class CaihongImAutoTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.mod = load_module()

    def test_parse_proc_stat_handles_spaces_and_parens_in_comm(self):
        with tempfile.TemporaryDirectory() as td:
            proc = Path(td)
            (proc / "123").mkdir()
            (proc / "123" / "stat").write_text(
                make_proc_stat(123, "kwin (wayland)", "S", 1, 98765),
                encoding="utf-8",
            )
            parsed = self.mod.parse_proc_stat(123, proc_root=proc)
            self.assertEqual(parsed, ("kwin (wayland)", "S", 1, 98765))

    def test_find_kwin_im_children_matches_only_live_kwin_children(self):
        with tempfile.TemporaryDirectory() as td:
            proc = Path(td)
            for pid, comm, state, ppid, st in [
                (100, "kwin_wayland", "S", 1, 10),
                (200, "maliit-keyboard", "S", 100, 50),
                (201, "maliit-keyboard", "Z", 100, 51),  # zombie ignored
                (202, "maliit-keyboard", "S", 1, 52),    # non-kwin parent ignored
                (203, "fcitx5", "S", 100, 53),
            ]:
                (proc / str(pid)).mkdir()
                (proc / str(pid) / "stat").write_text(
                    make_proc_stat(pid, comm, state, ppid, st),
                    encoding="utf-8",
                )
            found = self.mod.find_kwin_im_children(("maliit-keyboard",), proc_root=proc)
            self.assertEqual(found, [(200, "maliit-keyboard", 50)])

    def test_reap_stuck_im_children_kills_only_matching_starttime(self):
        with tempfile.TemporaryDirectory() as td:
            proc = Path(td)
            # pid 300 still stuck (same starttime); pid 301 reused by different starttime
            (proc / "300").mkdir()
            (proc / "300" / "stat").write_text(
                make_proc_stat(300, "maliit-keyboard", "S", 100, 1111),
                encoding="utf-8",
            )
            (proc / "301").mkdir()
            (proc / "301" / "stat").write_text(
                make_proc_stat(301, "maliit-keyboard", "S", 100, 9999),
                encoding="utf-8",
            )
            now = [0.0]
            killed = []

            def fake_monotonic():
                return now[0]

            def fake_sleep(dt):
                now[0] += dt

            def fake_kill(pid, sig):
                killed.append((pid, sig))

            res = self.mod.reap_stuck_im_children(
                [(300, "maliit-keyboard", 1111), (301, "maliit-keyboard", 2222)],
                timeout_ms=100,
                proc_root=proc,
                kill_fn=fake_kill,
                sleep_fn=fake_sleep,
                monotonic_fn=fake_monotonic,
            )
            self.assertEqual(res, [300])
            self.assertEqual(killed, [(300, self.mod.SIGKILL_NUM)])

    def test_reap_stuck_im_children_does_not_kill_clean_exit(self):
        with tempfile.TemporaryDirectory() as td:
            proc = Path(td)
            (proc / "400").mkdir()
            stat_file = proc / "400" / "stat"
            stat_file.write_text(
                make_proc_stat(400, "fcitx5", "S", 100, 777),
                encoding="utf-8",
            )
            now = [0.0]
            killed = []

            def fake_sleep(dt):
                now[0] += dt
                if now[0] >= 0.04 and stat_file.exists():
                    stat_file.unlink()

            res = self.mod.reap_stuck_im_children(
                [(400, "fcitx5", 777)],
                timeout_ms=200,
                proc_root=proc,
                kill_fn=lambda pid, sig: killed.append((pid, sig)),
                sleep_fn=fake_sleep,
                monotonic_fn=lambda: now[0],
            )
            self.assertEqual(res, [])
            self.assertEqual(killed, [])

    def test_write_and_read_kwin_im_config(self):
        with tempfile.TemporaryDirectory() as td:
            rc = Path(td) / "kwinrc"
            rc.write_text(
                "[Compositing]\nAllowTearing=false\n\n[Wayland]\nVirtualKeyboardEnabled=false\n",
                encoding="utf-8",
            )
            self.mod.write_kwin_im_config(self.mod.FCITX5_DESKTOP, kwinrc=rc)
            self.assertEqual(self.mod.current_kwin_im(kwinrc=rc), self.mod.FCITX5_DESKTOP)
            text = rc.read_text(encoding="utf-8")
            self.assertIn("VirtualKeyboardEnabled=true", text)
            self.assertNotIn("VirtualKeyboardEnabled=false", text)

            self.mod.write_kwin_im_config(self.mod.MALIIT_DESKTOP, kwinrc=rc)
            self.assertEqual(self.mod.current_kwin_im(kwinrc=rc), self.mod.MALIIT_DESKTOP)

    def test_stylus_fake_hid_keyboard_is_ignored(self):
        self.assertTrue(
            self.mod.is_ignored_virtual_or_stylus_keyboard("OnePlus Pencil Pro Keyboard")
        )
        self.assertTrue(
            self.mod.is_ignored_virtual_or_stylus_keyboard("OPPO Smart Pen HID")
        )
        self.assertFalse(
            self.mod.is_ignored_virtual_or_stylus_keyboard("OnePlus Pad Pro Keyboard")
        )
        self.assertFalse(
            self.mod.is_ignored_virtual_or_stylus_keyboard("HHKB Professional Hybrid")
        )
        with tempfile.TemporaryDirectory() as td:
            inp = Path(td)
            ev = inp / "event8" / "device"
            (ev / "capabilities").mkdir(parents=True)
            (ev / "name").write_text("OnePlus Pencil Pro Keyboard\n", encoding="utf-8")
            (ev / "capabilities" / "key").write_text(
                "1000000000007 ff9f207ac14057ff febeffdfffefffff fffffffffffffffe\n",
                encoding="utf-8",
            )
            # Even with full QWERTY key_caps, Pencil Pro HID must be filtered before udevadm
            self.assertFalse(self.mod.has_real_hardware_keyboard(input_root=inp))


if __name__ == "__main__":
    unittest.main()
