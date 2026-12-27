#!/usr/bin/env python3
"""Self-test of db/mysql/repair/avatar-restore.sh and avatar-owners.awk, no database:
python3 -I tests/test_avatar_restore.py

avatar-restore.sh: what it refuses prints nothing for the client and exits 2 (a value of several
lines among them: a line-by-line check passed those once, with GNU grep; an empty value; an email
file of more than one line, a blank one or control characters; "-" on a terminal); what it takes
reaches the SQL only as X'<hex>', the email from a file or a pipe. avatar-owners.awk: a statement on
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


def restore(*args, stdin=b"", tty=False):
    """The script's exit, stdout and stderr; stdin bytes, or a terminal (tty)."""
    if tty:
        import os
        import pty
        master, slave = pty.openpty()
        try:
            r = subprocess.run(["sh", str(SCRIPT), *args], stdin=slave, capture_output=True, timeout=10)
        finally:
            os.close(master)
            os.close(slave)
    else:
        r = subprocess.run(["sh", str(SCRIPT), *args], input=stdin, capture_output=True, timeout=10)
    return subprocess.CompletedProcess(r.args, r.returncode, r.stdout.decode(), r.stderr.decode())


def email_file(data):
    """A file of the email's bytes (deleted at exit)."""
    f = tempfile.NamedTemporaryFile(delete=False)
    f.write(data)
    f.close()
    FILES.append(f.name)
    return f.name


FILES = []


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
    def assertRefused(self, *args, stdin=b""):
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
        # the email only from a file: no --email, no --uid-of on the command line
        self.assertRefused("--email", "a@example.com", "--id", ID, "--base", BASE)
        self.assertRefused("--uid-of", "a@example.com")
        self.assertRefused("--uid-of-file", "-", "--id", ID, stdin=b"a@example.com\n")
        self.assertRefused("--uid-of-file", "/nonexistent/email")

    def test_empty(self):
        # an empty value never stands for one not given (the cross-check of both would go)
        self.assertRefused("--uid", "", "--id", ID, "--base", BASE)
        self.assertRefused("--uid", UID, "--email-file", "", "--id", ID, "--base", BASE)
        self.assertRefused("--uid-of-file", "")
        for data in [b"", b"\n", b"\r\n", b"   \n", b"   "]:
            self.assertRefused("--uid", UID, "--email-file", "-", "--id", ID, "--base", BASE, stdin=data)
            self.assertRefused("--uid-of-file", "-", stdin=data)
            self.assertRefused("--uid-of-file", email_file(data))

    def test_email_file_of_more(self):
        # a second line (what a paste can carry), NUL and other control bytes, a second CR
        for data in [b"a@example.com\necho ran\n", b"a@example.com\n\n", b"a\0b@example.com\n", b"a\x01b@example.com",
                     b"a\tb@example.com", b"a@example.com\r\r\n", b"a@example.com\x7f", b"\x1b[2Ja@example.com"]:
            self.assertRefused("--uid", UID, "--email-file", "-", "--id", ID, "--base", BASE, stdin=data)
            self.assertRefused("--email-file", email_file(data), "--id", ID, "--base", BASE)
            self.assertRefused("--uid-of-file", "-", stdin=data)

    def test_terminal(self):
        # "-" is a pipe or a redirect, never the terminal (a paste's later lines reach the shell)
        for args in [("--uid-of-file", "-"), ("--email-file", "-", "--id", ID, "--base", BASE)]:
            r = restore(*args, tty=True)
            self.assertEqual((r.returncode, r.stdout), (2, ""), r.stderr)
            self.assertIn("stdin is a terminal", r.stderr)


class Taken(unittest.TestCase):
    def test_all_four_as_hex(self):
        r = restore("--uid", UID.upper(), "--email-file", "-", "--id", ID, "--base", BASE, stdin=b"A@Example.com\n")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(set_values(r.stdout), {"uid": UID.upper(), "email": "A@Example.com", "id": ID, "base": BASE})
        self.assertEqual(r.stdout.split("\n", 1)[1], (REPAIR / "avatar-restore.sql").read_text())

    def test_email_file(self):
        # what a requester's address can hold: quotes, backslashes, a shell's $( and `, a space,
        # non-ASCII; from a file and from stdin, its last newline (and a CR before it) dropped
        for email in ["x\\'; SELECT 1; -- @example.com", "a'$(touch /tmp/ran)'`id`\"@example.com", " Bob@example.com", "j\u00f6rg@example.com"]:
            for end in [b"\n", b"\r\n", b""]:
                data = email.encode() + end
                for r in [restore("--email-file", "-", "--id", ID, "--base", BASE, stdin=data),
                          restore("--email-file", email_file(data), "--id", ID, "--base", BASE)]:
                    self.assertEqual(r.returncode, 0, r.stderr)
                    self.assertEqual(set_values(r.stdout), {"uid": None, "email": email, "id": ID, "base": BASE})
                    self.assertNotIn(email, r.stdout + r.stderr)

    def test_uid_of(self):
        email = "o'neil\\'$(id)@example.com"
        for r in [restore("--uid-of-file", email_file(email.encode())), restore("--uid-of-file", "-", stdin=email.encode() + b"\n")]:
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
    import atexit
    import os
    atexit.register(lambda: [os.unlink(f) for f in FILES])
    unittest.main()
