#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Kdenlive contributors
# SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-KDE-Accepted-GPL
"""Exercise the installer's runtime check with real shared-library failures.

Run with python3 tests/mcp/install-user-test.py. Requires a C compiler.
"""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest


INSTALLER = Path(__file__).resolve().parents[2] / "packaging/live-mcp/install-user.sh"


class InstallerTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="kdenlive-installer-test-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.source = self.root / "source"
        self.user_home = self.root / "home"
        self.destination = self.user_home / ".local/opt/kdenlive-live"
        for directory in ("bin", "lib", "share/kdenlive"):
            (self.source / directory).mkdir(parents=True)
        self.library_source = self.root / "dependency.c"
        self.library_source.write_text("int editor_dependency(void) { return 0; }\n")
        self.build_library()
        editor_source = self.root / "editor.c"
        editor_source.write_text("int editor_dependency(void); int main(void) { return editor_dependency(); }\n")
        subprocess.run([
            "cc", str(editor_source), "-L" + str(self.source / "lib"),
            "-Wl,--allow-shlib-undefined", "-l:libQt6HttpServer.so.6",
            "-o", str(self.source / "bin/kdenlive"),
        ], check=True)
        # Give failed updates an existing installation to protect.
        (self.destination / "bin").mkdir(parents=True)
        self.previous_editor = self.destination / "bin/kdenlive"
        self.previous_editor.write_text("previous editor\n")
        (self.destination / "keep.txt").write_text("existing file\n")
        self.env = {**os.environ, "HOME": str(self.user_home)}
        for name in ("LD_LIBRARY_PATH", "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME"):
            self.env.pop(name, None)
        # Use the known test environment for both dependency and publication checks.
        self.env["PATH"] = "/usr/bin:/bin"

    def build_library(self):
        subprocess.run([
            "cc", "-shared", "-fPIC", str(self.library_source),
            "-Wl,-soname,libQt6HttpServer.so.6",
            "-o", str(self.source / "lib/libQt6HttpServer.so.6"),
        ], check=True)

    def install(self):
        return subprocess.run(
            ["bash", str(INSTALLER), str(self.source)],
            env=self.env, capture_output=True, text=True,
        )

    def assert_not_published(self):
        self.assertEqual(self.previous_editor.read_bytes(), b"previous editor\n")
        self.assertFalse((self.user_home / ".local/bin/kdenlive-live").exists())

    def test_unresolved_symbol_rejected_before_update(self):
        self.library_source.write_text(
            "int missingQtPrivateApi(void); "
            "int editor_dependency(void) { return missingQtPrivateApi(); }\n"
        )
        self.build_library()
        result = self.install()
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("undefined symbol", result.stderr)
        self.assert_not_published()

    def test_missing_library_rejected_before_update(self):
        (self.source / "lib/libQt6HttpServer.so.6").unlink()
        result = self.install()
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assert_not_published()

    def test_working_editor_published(self):
        result = self.install()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        launcher = self.user_home / ".local/bin/kdenlive-live"
        self.assertTrue(launcher.is_symlink())
        self.assertEqual((self.destination / "keep.txt").read_text(), "existing file\n")
        self.assertTrue((self.user_home / ".local/share/applications/org.kde.kdenlive.live.desktop").is_file())
        launched = subprocess.run([str(launcher), "--version"], env=self.env, capture_output=True, text=True)
        self.assertEqual(launched.returncode, 0, launched.stderr)


if __name__ == "__main__":
    unittest.main()
