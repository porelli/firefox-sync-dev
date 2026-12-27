#!/bin/sh
# Prints the SQL that gives an account back a profile picture whose row the profile server
# deleted (issue #31, docs/troubleshooting.md#a-profile-picture-goes-back-to-the-letter-avatar):
# avatar-restore.sql, after the line that sets its inputs. Pipe it into the accounts database's
# client (as root), on MySQL or MariaDB:
#   avatar-restore.sh (--uid UID | --email EMAIL | both) --id ID --base FXA_PROFILE_URL | <client>
#   avatar-restore.sh --uid-of EMAIL | <client>   the uid of a verified email, nothing changed
# EMAIL "-": read from stdin, one line (its newline, and a CR before it, dropped). That is the
# form for an address from someone's message: pasted at the prompt, it never goes through the
# shell, where a ' in it would end a quoted argument and a $( or ` after it would run.
# UID and ID are checked here (32 hex characters), BASE too (http:// or https://, one line). All four
# reach the SQL as hex (X'…'), so no character of theirs, a quote or a backslash, can end the
# string, whatever the server's sql_mode.
# On a mistake it prints the reason, nothing on stdout, and exits 2.
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "avatar-restore: $*" >&2; exit 2; }
usage() { die "usage: avatar-restore.sh (--uid UID | --email EMAIL) --id ID --base FXA_PROFILE_URL, or --uid-of EMAIL"; }
# the whole value, not line by line (grep -x would pass "<32 hex>\n<anything>")
hex32() { case $1 in *[!0-9A-Fa-f]*) return 1 ;; esac; [ "${#1}" -eq 32 ]; }
nl='
'
# stdin_value: one line from stdin, a prompt on stderr when that is a terminal
stdin_value() {
  [ -t 0 ] && printf 'avatar-restore: the email, then Enter: ' >&2
  IFS= read -r v || [ -n "${v}" ] || die "no email on stdin"
  v=${v%"$(printf '\r')"}
  printf '%s' "${v}"
}
# CONVERT(X'<the bytes>' USING utf8mb4): a string of any bytes, without quoting
sqlstr() { printf "CONVERT(X'%s' USING utf8mb4)" "$(printf '%s' "$1" | od -An -v -tx1 | tr -d ' \n')"; }

uid="" email="" id="" base="" uid_of="" mode=restore
while [ "$#" -gt 0 ]; do
  [ "$#" -ge 2 ] || usage
  case "$1" in
    --uid) uid=$2 ;;
    --email) email=$2 ;;
    --id) id=$2 ;;
    --base) base=$2 ;;
    --uid-of) uid_of=$2 mode=uid-of ;;
    *) usage ;;
  esac
  shift 2
done
[ "${email}" != - ] || email=$(stdin_value) || exit 2
[ "${uid_of}" != - ] || uid_of=$(stdin_value) || exit 2

if [ "${mode}" = uid-of ]; then
  [ -n "${uid_of}" ] && [ -z "${uid}${email}${id}${base}" ] || usage
  echo "SELECT LOWER(HEX(uid)) AS uid FROM fxa.emails WHERE normalizedEmail = LOWER(TRIM($(sqlstr "${uid_of}"))) COLLATE utf8mb4_bin AND isVerified = 1;"
  exit 0
fi

[ -n "${uid}${email}" ] || die "--uid or --email: the account's uid (avatar-owners.sh), or one of its verified emails"
[ -z "${uid}" ] || hex32 "${uid}" || die "--uid: 32 hex characters, not ${uid}"
hex32 "${id}" || die "--id: 32 hex characters, the name of the picture's file, not ${id}"
url() { case $1 in *"${nl}"*) return 1 ;; esac; printf '%s' "$1" | grep -Eqx '[Hh][Tt][Tt][Pp][Ss]?://[^/[:space:]]+(/[^[:space:]]*)?'; }
url "${base}" ||
  die "--base: your FXA_PROFILE_URL, e.g. https://profile.example.com, not ${base}"

# uid and id are checked above, and go as hex too
if [ -n "${uid}" ]; then u=$(sqlstr "${uid}"); else u=NULL; fi
if [ -n "${email}" ]; then e=$(sqlstr "${email}"); else e=NULL; fi
echo "SET @uid = ${u}, @email = ${e}, @id = $(sqlstr "${id}"), @base = $(sqlstr "${base}");"
cat "${here}/avatar-restore.sql"
