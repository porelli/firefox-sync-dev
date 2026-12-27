#!/bin/sh
# The uploaded profile pictures whose rows were deleted, and their accounts, from the accounts
# database's binary log on MySQL (issue #31, docs/troubleshooting.md#a-profile-picture-goes-back-to-the-letter-avatar).
# Runs in MariaDB's image (mariadb:lts: its mariadb-binlog reads MySQL 8 and 9 logs; the MySQL
# images have no mysqlbinlog), with the database's files, or a copy of its binary logs, in DIR:
#   avatar-owners.sh [DIR [BASENAME]]   (default /var/lib/mysql, binlog: binlog.000001...)
# Prints "<id> <uid>" per deleted upload, oldest first (avatar-owners.awk). Fails, saying why,
# when it can't read the log; says so when the log has no deleted upload.
dir=${1:-/var/lib/mysql} base=${2:-binlog}
here=$(cd "$(dirname "$0")" && pwd)
cd "${dir}" || exit 1
# its files: BASENAME.000001... (not MariaDB's BASENAME.000001.idx)
set --
for f in "${base}".[0-9]*; do
  case "${f#"${base}".}" in *[!0-9]*) ;; *) [ -e "${f}" ] && set -- "$@" "${f}" ;; esac
done
if [ "$#" = 0 ]; then
  echo "avatar-owners: no binary log ${dir}/${base}.NNNNNN: binary logging is off (FXA_DB=mariadb, or --disable-log-bin), or the logs were purged. Open the files instead." >&2
  exit 1
fi
rows=$(mktemp)
trap 'rm -f "${rows}" "${rows}.out"' EXIT
# -d, -T: only the rows of fxa_profile.avatars are decoded. On others, those of a JSON column
# (fxa.securityEvents'), mariadb-binlog stops without a word
if ! mariadb-binlog -d fxa_profile -T avatars --base64-output=DECODE-ROWS -v "$@" > "${rows}"; then
  echo "avatar-owners: mariadb-binlog could not read ${dir}/${base}.* (above; binlog_transaction_compression on, for one): the list would miss uploads. Open the files instead." >&2
  exit 1
fi
LC_ALL=C awk -f "${here}/avatar-owners.awk" "${rows}" > "${rows}.out" || exit 1
if [ -s "${rows}.out" ]; then
  cat "${rows}.out"
else
  echo "avatar-owners: no deleted upload in the $# files of the binary log: none was deleted in the time it keeps (30 days by default)." >&2
fi
