#!/usr/bin/env python3
"""Self-test of db/mysql/repair/avatar-restore.sh and avatar-owners.awk, no database:
python3 -I tests/test_avatar_restore.py

avatar-restore.sh: what it refuses prints nothing for the client and exits 2 (a value of several
lines among them: a line-by-line check passed those once, with GNU grep; an empty value, one given
twice; an email file of more than one line, a blank one, over 1 KiB, control or invisible
characters; "-" on a terminal); what it takes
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

# Default_Ignorable_Code_Point of Unicode's DerivedCoreProperties.txt (Python's unicodedata
# doesn't have it): what renders as nothing. Its ranges, unassigned code points of them
# included, are the same from Unicode 14 to 18 (as ICU's \p{Default_Ignorable_Code_Point} has
# them); for a new version, compare its file with this list
DEFAULT_IGNORABLE = [
    (0x00AD, 0x00AD), (0x034F, 0x034F), (0x061C, 0x061C), (0x115F, 0x1160), (0x17B4, 0x17B5),
    (0x180B, 0x180F), (0x200B, 0x200F), (0x202A, 0x202E), (0x2060, 0x206F), (0x3164, 0x3164),
    (0xFE00, 0xFE0F), (0xFEFF, 0xFEFF), (0xFFA0, 0xFFA0), (0xFFF0, 0xFFF8), (0x1BCA0, 0x1BCA3),
    (0x1D173, 0x1D17A), (0xE0000, 0xE0FFF),
]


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

    def test_invisible(self):
        # a no-break or zero-width space (copied from a web page or a mail), a soft hyphen, a
        # direction mark, a tag, a BOM but one at the start: refused, each with the message, at
        # the start and inside; letters of other scripts, an en dash, the zero-width non-joiner
        # and joiner, one BOM at the start: taken (Taken)
        for c in ["\ufeff", "\u00a0", "\u200b", "\u00ad", "\u200f", "\u2028", "\u3000", "\U000e0041", "\u0085"]:
            start = "\ufeff" + c if c == "\ufeff" else c
            for data in [(start + "a@example.com").encode(), ("a" + c + "@example.com\n").encode(),
                         ("a@example.com" + c + "\n").encode()]:
                r = restore("--uid-of-file", "-", stdin=data)
                self.assertEqual((r.returncode, r.stdout), (2, ""), (c, r.stderr))
                self.assertIn("an invisible character", r.stderr)

    def test_not_utf8(self):
        # bytes that aren't well-formed UTF-8 (on MySQL CONVERT makes the email NULL, as if none
        # had been given): Latin-1's é, a lone continuation byte, an overlong /, a surrogate,
        # above U+10FFFF, a cut character, and a joiner between two lone bytes
        for data in [b"nobody\xe9@example.org\n", b"a\x80b@example.com", b"a\xc0\xafb@example.com",
                     b"a\xe0\x80\xafb@example.com", b"a\xed\xa0\x80b@example.com", b"a\xf4\x90\x80\x80b@example.com",
                     b"a\xf5\x80\x80\x80b@example.com", b"a@example.com\xe2\x80", b"user@a\x80\xe2\x80\x8c\x80b.com\n"]:
            for r in [restore("--uid", UID, "--email-file", "-", "--id", ID, "--base", BASE, stdin=data),
                      restore("--email-file", email_file(data), "--id", ID, "--base", BASE),
                      restore("--uid-of-file", "-", stdin=data)]:
                self.assertEqual((r.returncode, r.stdout), (2, ""), (data, r.stderr))
                self.assertIn("not UTF-8", r.stderr)

    def test_joiner_misplaced(self):
        # the zero-width non-joiner and joiner pass only in the domain, between two non-ASCII
        # characters (Taken.test_idn): in the local part, next to ASCII, at the start or end of
        # the domain, two in a row, or without an @, they'd make an address look like another
        for email in ["us\u200der@example.com", "user\u200c@example.com", "user@exa\u200dmple.com",
                      "user@example.com\u200d", "user@\u200c\u0645\u06cc.ir", "user@\u0645\u06cc\u200c.ir",
                      "user@\u0645\u06cc\u200c", "user@\u0645\u06cc\u200c\u200c\u062e.ir",
                      "a\u200c@b@\u0645\u06cc\u200c\u062e.ir", "user\u200d"]:
            data = email.encode() + b"\n"
            for r in [restore("--uid-of-file", "-", stdin=data),
                      restore("--email-file", email_file(data), "--id", ID, "--base", BASE)]:
                self.assertEqual((r.returncode, r.stdout), (2, ""), (email, r.stderr))
                self.assertIn("zero-width non-joiner or joiner", r.stderr)

    def test_invisible_table(self):
        # the script's table of invisible characters is Unicode's Cf, Zs, Zl, Zp and C1 (Cc)
        # (this Python's Unicode version) and Default_Ignorable_Code_Point (DEFAULT_IGNORABLE,
        # unassigned code points of it included), and nothing else, but the zero-width
        # non-joiner and joiner, which an internationalised domain can hold (their place is
        # checked apart: test_joiner_misplaced)
        allowed = {0x200C, 0x200D}
        import unicodedata
        table = re.search(r"^invisible='(.*)'$", SCRIPT.read_text(), re.M).group(1)
        rx = re.compile(table)
        wrong = []
        for cp in range(0x80, 0x110000):
            if 0xD800 <= cp <= 0xDFFF:
                continue
            cat = unicodedata.category(chr(cp))
            ignorable = any(a <= cp <= b for a, b in DEFAULT_IGNORABLE)
            if cat == "Cn" and not ignorable:
                continue
            got = bool(rx.search(" " + " ".join("%02x" % b for b in chr(cp).encode()) + "  "))
            if got != ((cat in ("Cf", "Zs", "Zl", "Zp", "Cc") or ignorable) and cp not in allowed):
                wrong.append(f"U+{cp:04X} {cat}")
        self.assertEqual(wrong, [], f"Unicode {unicodedata.unidata_version}")

    def test_size(self):
        # 1 KiB at most, and no further read (a picture's file given by mistake)
        for data in [b"a" * 1025, b"a" * 1024 + b"\n" + b"b" * 100000, b"\x00" * 3000000]:
            r = restore("--uid-of-file", "-", stdin=data)
            self.assertEqual((r.returncode, r.stdout), (2, ""), r.stderr)
            self.assertIn("more than 1 KiB", r.stderr)
            self.assertRefused("--uid-of-file", email_file(data))
        self.assertEqual(restore("--uid-of-file", "-", stdin=b"a" * 1023 + b"\n").returncode, 0)

    def test_twice(self):
        # an option given twice: which one was meant isn't known
        self.assertRefused("--uid", UID, "--uid", UID.upper(), "--id", ID, "--base", BASE)
        self.assertRefused("--uid", UID, "--id", ID, "--id", ID, "--base", BASE)
        self.assertRefused("--uid", UID, "--id", ID, "--base", BASE, "--base", BASE)
        self.assertRefused("--email-file", email_file(b"a@example.com"), "--email-file", email_file(b"b@example.com"),
                           "--id", ID, "--base", BASE)
        self.assertRefused("--uid-of-file", "-", "--uid-of-file", "-", stdin=b"a@example.com\n")

    def test_locale(self):
        # the checks are on bytes: in a UTF-8 locale bash's [a-f] can match an á. Bash 5 has
        # globasciiranges on by default, which hides it: the script runs with it off (+O), in
        # the first locale where [a-f] then matches an á, so without the script's LC_ALL=C
        # this fails on bash 5 too
        import shutil
        bash = shutil.which("bash")
        if not bash:
            self.skipTest("no bash")
        # (bash < 4.3 has no such option, and its ranges are the locale's anyway)
        opts = ["+O", "globasciiranges"]
        if subprocess.run([bash, *opts, "-c", "true"], capture_output=True).stderr:
            opts = []
        for loc in ("en_US.UTF-8", "C.UTF-8"):
            env = {"LC_ALL": loc, "PATH": "/usr/bin:/bin"}
            probe = subprocess.run([bash, *opts, "-c", "case \u00e1 in [a-f]) echo match ;; esac"],
                                   capture_output=True, text=True, env=env)
            if probe.stdout.strip() == "match":
                break
        else:
            self.skipTest("no locale where bash's [a-f] matches an \u00e1")
        r = subprocess.run([bash, *opts, str(SCRIPT), "--uid", "\u00e1" * 32, "--id", ID, "--base", BASE],
                           capture_output=True, env=env)
        self.assertEqual((r.returncode, r.stdout), (2, b""), r.stderr)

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
        # @email_given: 1 with an email (the SQL then refuses one that comes out NULL), else 0
        self.assertIn(", @email_given = 1, ", r.stdout.splitlines()[0])
        r = restore("--uid", UID, "--id", ID, "--base", BASE)
        self.assertIn("@email = NULL, @email_given = 0, ", r.stdout.splitlines()[0])

    def test_email_file(self):
        # what a requester's address can hold: quotes, backslashes, a shell's $( and `, a space,
        # non-ASCII; from a file and from stdin, its last newline (and a CR before it) dropped
        for email in ["x\\'; SELECT 1; -- @example.com", "a'$(touch /tmp/ran)'`id`\"@example.com", " Bob@example.com", "j\u00f6rg@example.com",
                      "\u65e5\u672c@example.jp", "a\u2013b@example.com"]:
            for end in [b"\n", b"\r\n", b""]:
                data = email.encode() + end
                for r in [restore("--email-file", "-", "--id", ID, "--base", BASE, stdin=data),
                          restore("--email-file", email_file(data), "--id", ID, "--base", BASE)]:
                    self.assertEqual(r.returncode, 0, r.stderr)
                    self.assertEqual(set_values(r.stdout), {"uid": None, "email": email, "id": ID, "base": BASE})
                    self.assertNotIn(email, r.stdout + r.stderr)

    def test_idn(self):
        # an internationalised domain whose labels hold a zero-width non-joiner (Persian) or
        # joiner (Devanagari) between two of its letters, as typed: the bytes reach the SQL
        # unchanged
        for email in ["user@\u0645\u06cc\u200c\u062e\u0648\u0627\u0647\u0645.ir", "user@\u0915\u094d\u200d\u0937.example"]:
            data = email.encode() + b"\n"
            for r in [restore("--email-file", "-", "--id", ID, "--base", BASE, stdin=data),
                      restore("--email-file", email_file(data), "--id", ID, "--base", BASE)]:
                self.assertEqual(r.returncode, 0, r.stderr)
                self.assertEqual(set_values(r.stdout), {"uid": None, "email": email, "id": ID, "base": BASE})
            self.assertEqual(restore("--uid-of-file", "-", stdin=data).returncode, 0)

    def test_bom(self):
        # one BOM at the start, which an editor saving "UTF-8 with BOM" puts back on every
        # save: dropped
        for data in [b"\xef\xbb\xbfa@example.com\n", b"\xef\xbb\xbfa@example.com\r\n"]:
            for r in [restore("--email-file", "-", "--id", ID, "--base", BASE, stdin=data),
                      restore("--email-file", email_file(data), "--id", ID, "--base", BASE)]:
                self.assertEqual(r.returncode, 0, r.stderr)
                self.assertEqual(set_values(r.stdout), {"uid": None, "email": "a@example.com", "id": ID, "base": BASE})
        r = restore("--uid-of-file", "-", stdin=b"\xef\xbb\xbf\n")
        self.assertEqual((r.returncode, r.stdout), (2, ""), r.stderr)
        self.assertIn("an empty line", r.stderr)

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
