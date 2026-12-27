#!/usr/bin/env python3
"""Self-test of db/mysql/repair/avatar-restore.sh and avatar-owners.awk, no database:
python3 -I tests/test_avatar_restore.py

avatar-restore.sh: what it refuses prints nothing for the client and exits 2 (a value of several
lines among them: a line-by-line check passed those once, with GNU grep); what it takes reaches
the SQL only as X'<hex>', the email from stdin too. avatar-owners.awk: a statement on
fxa_profile.avatars over several lines is reported. Run in the docs workflow, on Linux (sh: dash)."""

import re
import subprocess
import tempfile
import unittest
from pathlib import Path

REPAIR = Path(__file__).resolve().parent.parent / "db" / "mysql" / "repair"
SCRIPT = REPAIR / "avatar-restore.sh"
UID = "0123456789abcdef0123456789abcdef"
ID = "fedcba9876543210fedcba9876543210"
BASE = "https://profile.example.com"
SQL = "'; SELECT 0x494E4A4543544544 AS injected; -- "


def restore(*args, stdin=""):
    return subprocess.run(["sh", str(SCRIPT), *args], input=stdin, capture_output=True, text=True)


def set_values(out):
    """The SET line's values, decoded from X'<hex>' (None for NULL); fails on any other quote."""
    line = out.splitlines()[0]
    assert line.startswith("SET @uid = "), line
    assert "'" not in re.sub(r"X'[0-9a-f]*'", "", line), f"a quote outside X'<hex>': {line}"
    values = {}
    for name, value, hexed in re.findall(r"@(\w+) = (NULL|CONVERT\(X'([0-9a-f]*)' USING utf8mb4\))", line):
        values[name] = None if value == "NULL" else bytes.fromhex(hexed).decode()
    assert set(values) == {"uid", "email", "id", "base"}, line
    return values


class Refused(unittest.TestCase):
    def assertRefused(self, *args, stdin=""):
        r = restore(*args, stdin=stdin)
        self.assertEqual((r.returncode, r.stdout), (2, ""), (args, r.stderr))
        self.assertTrue(r.stderr.startswith("avatar-restore: "), r.stderr)

    def test_several_lines(self):
        self.assertRefused("--uid", UID + "\n" + SQL, "--id", ID, "--base", BASE)
        self.assertRefused("--uid", UID, "--id", ID + "\n" + SQL, "--base", BASE)
        self.assertRefused("--uid", UID, "--id", ID, "--base", BASE + "\nx")
        self.assertRefused("--uid", UID + "\n", "--id", ID, "--base", BASE)
        self.assertRefused("--uid", UID, "--id", ID, "--base", BASE + "/\n")
        self.assertRefused("--uid", "\n" + UID, "--id", ID, "--base", BASE)

    def test_malformed(self):
        self.assertRefused("--uid", UID[:-1], "--id", ID, "--base", BASE)
        self.assertRefused("--uid", UID, "--id", ID + "0", "--base", BASE)
        self.assertRefused("--uid", "g" * 32, "--id", ID, "--base", BASE)
        self.assertRefused("--uid", UID, "--id", ID, "--base", "httpx://profile.example.com")
        self.assertRefused("--uid", UID, "--id", ID, "--base", "https:// profile.example.com")
        self.assertRefused("--id", ID, "--base", BASE)
        self.assertRefused("--uid", UID, "--id", ID)
        self.assertRefused("--uid", UID, "--id")
        self.assertRefused("--nope", "x")
        self.assertRefused("--uid-of", "a@example.com", "--id", ID)
        self.assertRefused("--email", "-", "--id", ID, "--base", BASE, stdin="")
        self.assertRefused("--uid-of", "-", stdin="")


class Taken(unittest.TestCase):
    def test_all_four_as_hex(self):
        r = restore("--uid", UID.upper(), "--email", "A@Example.com", "--id", ID, "--base", BASE)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(set_values(r.stdout), {"uid": UID.upper(), "email": "A@Example.com", "id": ID, "base": BASE})
        self.assertEqual(r.stdout.split("\n", 1)[1], (REPAIR / "avatar-restore.sql").read_text())

    def test_email_from_stdin(self):
        # what a requester's address can hold: quotes, backslashes, a shell's $( and `, a space
        for email in ["x\\'; SELECT 1; -- @example.com", "a'$(touch /tmp/ran)'`id`\"@example.com", " Bob@example.com"]:
            for end in ["\n", "\r\n", ""]:
                r = restore("--email", "-", "--id", ID, "--base", BASE, stdin=email + end)
                self.assertEqual(r.returncode, 0, r.stderr)
                self.assertEqual(set_values(r.stdout), {"uid": None, "email": email, "id": ID, "base": BASE})

    def test_uid_of(self):
        email = "o'neil\\'$(id)@example.com"
        for r in [restore("--uid-of", email), restore("--uid-of", "-", stdin=email + "\n")]:
            self.assertEqual(r.returncode, 0, r.stderr)
            line = r.stdout.strip()
            self.assertNotIn("'", re.sub(r"X'[0-9a-f]*'", "", line))
            self.assertIn("COLLATE utf8mb4_bin", line)
            self.assertEqual(bytes.fromhex(re.search(r"X'([0-9a-f]*)'", line).group(1)).decode(), email)


class Owners(unittest.TestCase):
    def bad(self, log):
        with tempfile.TemporaryDirectory() as d:
            bad = Path(d) / "bad"
            bad.write_text("")
            subprocess.run(["awk", "-v", f"bad={bad}", "-f", str(REPAIR / "avatar-owners.awk")],
                           input=log, capture_output=True, text=True, env={"LC_ALL": "C"}, check=True)
            return bad.read_text().split()

    HEAD = "# at 4\n#261227 12:00:00 server id 1  end_log_pos 100 CRC32 0x0\tQuery\tthread_id=1\nSET TIMESTAMP=1/*!*/;\nuse `fxa_profile`/*!*/;\n"

    def test_statement_over_lines(self):
        self.assertEqual(self.bad(self.HEAD + "DELETE\nFROM avatars WHERE id = 1\n/*!*/;\n"), ["statement"])
        self.assertEqual(self.bad(self.HEAD + "DELETE FROM avatars WHERE id = 1\n/*!*/;\n"), ["statement"])

    def test_other_tables(self):
        self.assertEqual(self.bad(self.HEAD + "INSERT\nINTO avatar_providers VALUES (1)\n/*!*/;\n# at 300\nFROM avatars\n"), [])


if __name__ == "__main__":
    unittest.main()
