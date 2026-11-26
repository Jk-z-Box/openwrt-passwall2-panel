#!/usr/bin/env python3
"""Automated verification tests for openwrt-passwall2-panel."""

import json
import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FILES = ROOT / "files"


class TestPanelProject(unittest.TestCase):
    def test_shell_syntax(self):
        sh_files = [
            ROOT / "install.sh",
            FILES / "usr/bin/pw2",
            FILES / "usr/lib/pw2panel/common.sh",
            FILES / "usr/lib/pw2panel/firewall.sh",
            FILES / "etc/init.d/pw2panel",
            FILES / "usr/libexec/rpcd/pw2panel",
        ]
        for path in sh_files:
            self.assertTrue(path.exists(), f"Missing {path}")
            res = subprocess.run(["sh", "-n", str(path)], capture_output=True, text=True)
            self.assertEqual(res.returncode, 0, f"Syntax error in {path}: {res.stderr}")

    def test_json_files(self):
        json_files = [
            FILES / "usr/share/luci/menu.d/luci-app-pw2panel.json",
            FILES / "usr/share/rpcd/acl.d/luci-app-pw2panel.json",
        ]
        for path in json_files:
            with open(path, "r", encoding="utf-8") as f:
                data = json.load(f)
            self.assertIsInstance(data, dict, f"Invalid JSON object in {path}")

    def test_password_hashing_and_verification(self):
        common = FILES / "usr/lib/pw2panel/common.sh"
        res = subprocess.run(
            ["sh", str(common), "hash_password", "mySecret#2026"],
            capture_output=True,
            text=True,
            check=True,
        )
        hashed = res.stdout.strip()
        self.assertRegex(hashed, r"^(sha256|md5)\$[0-9a-f]+\$[0-9a-f]+$")

        ok = subprocess.run(
            ["sh", str(common), "verify_password", "mySecret#2026", hashed],
            capture_output=True,
            text=True,
        )
        self.assertEqual(ok.returncode, 0)

        bad = subprocess.run(
            ["sh", str(common), "verify_password", "wrongPass", hashed],
            capture_output=True,
            text=True,
        )
        self.assertNotEqual(bad.returncode, 0)

        # Also test md5$ format explicitly
        md5_check = subprocess.run(
            [
                "sh",
                "-c",
                f'. "{common}" && d=$(pw2_digest md5 "deadbeef:hello123") && pw2_verify_password "hello123" "md5\\$deadbeef\\$$d"',
            ],
            capture_output=True,
            text=True,
        )
        self.assertEqual(md5_check.returncode, 0, md5_check.stderr)

        # Validate domain, IPv4, and port validators
        val_check = subprocess.run(
            [
                "sh",
                "-c",
                f'. "{common}" && pw2_valid_domain "op.passwall" && ! pw2_valid_domain "bad domain" && pw2_valid_ipv4 "10.254.254.254" && ! pw2_valid_ipv4 "999.1.1.1" && pw2_valid_port "8088" && ! pw2_valid_port "70000"',
            ],
            capture_output=True,
            text=True,
        )
        self.assertEqual(val_check.returncode, 0, val_check.stderr)

    def test_rpcd_list_schema(self):
        rpcd = FILES / "usr/libexec/rpcd/pw2panel"
        common = FILES / "usr/lib/pw2panel/common.sh"
        env = os.environ.copy()
        env["PW2_COMMON_SH"] = str(common)
        res = subprocess.run(
            ["sh", str(rpcd), "list"],
            capture_output=True,
            text=True,
            env=env,
            check=True,
        )
        schema = json.loads(res.stdout)
        self.assertIn("status", schema)
        self.assertIn("service", schema)
        self.assertIn("set_password", schema)
        self.assertIn("apply", schema)

    def test_pw2_cli_help(self):
        pw2 = FILES / "usr/bin/pw2"
        common = FILES / "usr/lib/pw2panel/common.sh"
        env = os.environ.copy()
        env["PW2_COMMON_SH"] = str(common)
        res = subprocess.run(
            ["sh", str(pw2), "help"],
            capture_output=True,
            text=True,
            env=env,
            check=True,
        )
        self.assertIn("pw2 status", res.stdout)
        self.assertIn("pw2 domain", res.stdout)

    def test_index_html_offline_and_api_parity(self):
        html = (FILES / "www/pw2panel/index.html").read_text(encoding="utf-8")
        api = (FILES / "www/pw2panel/cgi-bin/api").read_text(encoding="utf-8")

        # Must not contain external CDN <script src="http..."> or <link href="http...">
        self.assertIsNone(re.search(r'<script[^>]+src=["\']https?://', html, re.I))
        self.assertIsNone(re.search(r'<link[^>]+href=["\']https?://', html, re.I))

        # Every action invoked in index.html must exist in cgi-bin/api
        html_actions = set(re.findall(r"apiCall\(['\"]([a-z_]+)['\"]", html))
        html_actions.update(re.findall(r"\?action=([a-z_]+)", html))
        self.assertTrue(len(html_actions) >= 8)
        for act in html_actions:
            self.assertIn(f'action == "{act}"', api, f"API missing action: {act}")

    def test_rpcd_status_json(self):
        rpcd = FILES / "usr/libexec/rpcd/pw2panel"
        common = FILES / "usr/lib/pw2panel/common.sh"
        env = os.environ.copy()
        env["PW2_COMMON_SH"] = str(common)
        res = subprocess.run(
            ["sh", str(rpcd), "call", "status"],
            input="{}",
            capture_output=True,
            text=True,
            env=env,
            check=True,
        )
        data = json.loads(res.stdout)
        self.assertIn("running", data)
        self.assertIn("domain", data)
        self.assertIn("access_mode", data)
        self.assertIn("url", data)

    def test_no_secret_tokens_in_repo(self):
        prefix = "ghp" + "_"
        for p in ROOT.rglob("*"):
            if p.is_file() and ".git" not in p.parts:
                content = p.read_text(encoding="utf-8", errors="ignore")
                self.assertNotIn(prefix, content, f"Token leaked in {p}")


if __name__ == "__main__":
    unittest.main()
