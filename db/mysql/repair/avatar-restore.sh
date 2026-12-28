#!/bin/sh
# Prints the SQL that gives an account back a profile picture whose row the profile server
# deleted (issue #31, docs/troubleshooting.md#a-profile-picture-goes-back-to-the-letter-avatar):
# avatar-restore.sql, after the line that sets its inputs. Pipe it into the accounts database's
# client (as root), on MySQL or MariaDB:
#   avatar-restore.sh (--uid UID | --email-file FILE | both) --id ID --base FXA_PROFILE_URL | <client>
#   avatar-restore.sh --uid-of-file FILE | <client>   the uid of a verified email, nothing changed
# FILE holds the email: one line of UTF-8, not empty, at most 1 KiB, no control characters and no
# invisible ones (a BOM, a no-break or zero-width space, a direction mark: Unicode's Cf, Zs but
# the ASCII space, Zl, Zp), its last newline (and a CR before it) and one BOM at its start (an
# editor's "UTF-8 with BOM") dropped; letters of any script pass as they are. The zero-width
# non-joiner and joiner (U+200C, U+200D), which a domain name can hold (Persian, the Indic
# scripts), pass only after the last @ and between two non-ASCII characters: elsewhere they
# would make an address look like another one. An address from someone's message goes into
# it with an editor, so it never passes through a shell, where a ' in it would end a quoted argument and a $( or ` after
# it would run; nor through a terminal prompt, where the lines of a paste after the first would
# reach the shell. FILE "-": stdin, only when it is not a terminal (a pipe, a redirect).
# UID and ID are checked here (32 hex characters), BASE too (http:// or https://, one line). All
# four reach the SQL as hex (X'…'), so no character of theirs, a quote or a backslash, can end
# the string, whatever the server's sql_mode. The email is never printed.
# On a mistake it prints the reason, nothing on stdout, and exits 2.
# bytes, not the locale's characters: in a UTF-8 locale, bash's [a-f] can match an á
export LC_ALL=C
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "avatar-restore: $*" >&2; exit 2; }
usage() { die "usage: avatar-restore.sh (--uid UID | --email-file (FILE | -) | both) --id ID --base FXA_PROFILE_URL, or --uid-of-file (FILE | -)"; }
# the whole value, not line by line (grep -x would pass "<32 hex>\n<anything>")
hex32() { case $1 in *[!0-9A-Fa-f]*) return 1 ;; esac; [ "${#1}" -eq 32 ]; }
nl='
'
hexof() { od -An -v -tx1 | tr -d ' \n'; }
# the UTF-8 of Unicode's invisible characters, as the bytes of hexof split by spaces: C1
# controls, Cf (format: soft hyphen, BOM, zero-width, direction marks, tags...) but U+200C and
# U+200D (checked by joiner_misplaced), Zs but the ASCII space (no-break, en, em, thin...
# spaces), Zl, Zp; and the rest of Default_Ignorable_Code_Point (Unicode's
# DerivedCoreProperties.txt), which render as nothing too: the combining grapheme joiner, the
# Hangul fillers, the Khmer inherent vowels, the Mongolian and other variation selectors, and
# U+E0000-U+E0FFF and U+FFF0-U+FFF8 whole, assigned or not
# well-formed UTF-8, as the same bytes (Unicode's table 3-7: no overlong form, no surrogate,
# nothing above U+10FFFF): on MySQL anything else makes CONVERT(... USING utf8mb4) NULL, as if
# no email had been given
x='[0-9a-f]' c='[89ab][0-9a-f]'
utf8="^( ([0-7]$x|c[2-9a-f] $c|d$x $c|e0 [ab]$x $c|e[1-9a-cef] $c $c|ed [89]$x $c|f0 (9$x|[ab]$x) $c $c|f[1-3] $c $c $c|f4 8$x $c $c))+ \$"
invisible=' c2 ([89][0-9a-f]|a0|ad) | cd 8f | d8 (8[0-5]|9c) | db 9d | dc 8f | e0 a2 9[01] | e0 a3 a2 | e1 85 (9f|a0) | e1 9a 80 | e1 9e b[45] | e1 a0 8[b-f] | e2 80 (8[0-9abef]|a[89a-f]) | e2 81 (9f|a[0-9a-f]) | e3 80 80 | e3 85 a4 | ef b8 8[0-9a-f] | ef bb bf | ef be a0 | ef bf b[0-9ab] | f0 91 82 bd | f0 91 83 8d | f0 93 90 b[0-9a-f] | f0 9b b2 a[0-3] | f0 9d 85 (b[3-9a]) | f3 a0 '
# joiner_misplaced ' <hex> <hex> ... ': a zero-width non-joiner or joiner (e2 80 8c, e2 80 8d)
# before the last @ (an FxA address's local part is ASCII), at the start or end of the domain,
# next to an ASCII byte or to another joiner
j='e2 80 8[cd]'
joiner_misplaced() {
  case $1 in *' 40 '*) lp="${1% 40 *} " dp=${1##* 40} ;; *) lp=$1 dp=' ' ;; esac
  printf '%s\n' "${lp}" | grep -Eq " $j " && return 0
  printf '%s\n' "${dp}" | grep -Eq "^ $j | $j \$| [0-7][0-9a-f] $j | $j [0-7][0-9a-f] | $j $j "
}
# email_hex <option> <FILE or ->: the email's bytes in hex, checked: at most 1 KiB (read no
# further), one BOM at the start dropped, one line, not blank, no control or invisible
# characters, a BOM elsewhere among them (NUL included: read as bytes, not into a shell
# variable)
email_hex() {
  if [ "$2" = - ]; then
    [ ! -t 0 ] || die "$1 -: stdin is a terminal; put the email in a file with an editor and give its path"
    h=$(head -c 1025 | hexof) || die "$1: stdin can't be read"
  else
    [ -f "$2" ] && [ -r "$2" ] || die "$1: no readable file $2"
    h=$(head -c 1025 < "$2" | hexof) || die "$1: $2 can't be read"
  fi
  [ "${#h}" -le 2048 ] || die "$1: more than 1 KiB, not an email"
  h=${h#efbbbf}
  case $h in *0d0a) h=${h%0d0a} ;; *0a) h=${h%0a} ;; esac
  [ -n "$h" ] || die "$1: an empty line, not an email"
  # pairs of hex: a byte below 0x20 (a newline, a CR, a tab, a NUL...) or 0x7f refused
  if printf '%s' "$h" | fold -w 2 | grep -Eq '^(0|1)[0-9a-f]$|^7f$'; then
    die "$1: more than one line, or a control character: only the address, on one line"
  fi
  printf '%s' "$h" | fold -w 2 | grep -qvx 20 || die "$1: only spaces, not an email"
  # ' <hex> <hex> ... ', a space on each side of every byte
  sp=" $(printf '%s' "$h" | fold -w 2 | tr '\n' ' ') "
  if ! printf '%s\n' "${sp}" | grep -Eq "${utf8}"; then
    die "$1: not UTF-8 (a byte of another encoding, such as Windows-1252's é): save the file as UTF-8"
  fi
  if printf '%s\n' "${sp}" | grep -Eq "${invisible}"; then
    die "$1: an invisible character (a BOM, a no-break or zero-width space, a direction mark): type the address into the file again"
  fi
  if joiner_misplaced "${sp}"; then
    die "$1: a zero-width non-joiner or joiner (U+200C, U+200D) outside the domain's non-ASCII characters, where it makes an address look like another: type the address into the file again"
  fi
  printf '%s' "$h"
}
# CONVERT(X'<hex>' USING utf8mb4): a string of any bytes, without quoting
sqlhex() { printf "CONVERT(X'%s' USING utf8mb4)" "$1"; }
sqlstr() { sqlhex "$(printf '%s' "$1" | hexof)"; }

uid="" id="" base="" email_file="" uid_of_file="" given=""
while [ "$#" -gt 0 ]; do
  [ "$#" -ge 2 ] || usage
  case "$1" in
    --uid) uid=$2 ;;
    --email-file) email_file=$2 ;;
    --id) id=$2 ;;
    --base) base=$2 ;;
    --uid-of-file) uid_of_file=$2 ;;
    *) usage ;;
  esac
  # an option given empty is a mistake, never the same as not given; given twice, which one
  # was meant isn't known
  [ -n "$2" ] || die "$1: empty"
  case "${given} " in *" $1 "*) die "$1 given twice" ;; esac
  given="${given} $1"
  shift 2
done

if [ -n "${uid_of_file}" ]; then
  [ "${given}" = " --uid-of-file" ] || usage
  e=$(email_hex --uid-of-file "${uid_of_file}") || exit 2
  echo "SELECT LOWER(HEX(uid)) AS uid FROM fxa.emails WHERE normalizedEmail = LOWER(TRIM($(sqlhex "${e}"))) COLLATE utf8mb4_bin AND isVerified = 1;"
  exit 0
fi

[ -n "${uid}${email_file}" ] || die "--uid or --email-file: the account's uid (avatar-owners.sh), or a file with one of its verified emails"
[ -z "${uid}" ] || hex32 "${uid}" || die "--uid: 32 hex characters, not ${uid}"
hex32 "${id}" || die "--id: 32 hex characters, the name of the picture's file, not ${id}"
url() { case $1 in *"${nl}"*) return 1 ;; esac; printf '%s' "$1" | grep -Eqx '[Hh][Tt][Tt][Pp][Ss]?://[^/[:space:]]+(/[^[:space:]]*)?'; }
url "${base}" ||
  die "--base: your FXA_PROFILE_URL, e.g. https://profile.example.com, not ${base}"
e=NULL
if [ -n "${email_file}" ]; then e=$(email_hex --email-file "${email_file}") || exit 2; e=$(sqlhex "${e}"); fi

# uid and id are checked above, and go as hex too
if [ -n "${uid}" ]; then u=$(sqlstr "${uid}"); else u=NULL; fi
# @email_given: avatar-restore.sql refuses an email given that comes out NULL or empty
if [ "${e}" = NULL ]; then g=0; else g=1; fi
echo "SET @uid = ${u}, @email = ${e}, @email_given = ${g}, @id = $(sqlstr "${id}"), @base = $(sqlstr "${base}");"
cat "${here}/avatar-restore.sql"
