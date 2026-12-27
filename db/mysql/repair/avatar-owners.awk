# The uploaded profile pictures whose rows were deleted, and their accounts, from the accounts
# database's binary log on MySQL (issue #31, docs/troubleshooting.md#a-profile-picture-goes-back-to-the-letter-avatar).
# Reads the output of MariaDB's client (the MySQL images have no mysqlbinlog)
#   mariadb-binlog -d fxa_profile -T avatars --base64-output=DECODE-ROWS -v binlog.[0-9]*
# and prints one line per deleted upload: its id (its file's name) and the account's uid, both
# in hex. "?" when the uid can't be read back without doubt. Run with LC_ALL=C. (-d and -T: only
# the rows of fxa_profile.avatars are decoded; on the rows of a JSON column of MySQL, such as
# fxa.securityEvents', mariadb-binlog stops, silently.) Not tried on MySQL's own mysqlbinlog.
BEGIN { for (i = 0; i < 256; i++) ord[sprintf("%c", i)] = i }
# the binary log prints a byte below 0x20 as \xNN, any other as itself
function hex(v,   out, i, c) {
  out = ""
  for (i = 1; i <= length(v); i++) {
    c = substr(v, i, 1)
    if (c == "\\" && substr(v, i + 1, 1) == "x") { out = out tolower(substr(v, i + 2, 2)); i += 3 }
    else out = out sprintf("%02x", ord[c])
  }
  return out
}
# a deleted row of fxa_profile.avatars: @1 id, @2 url, @3 userId
/^### DELETE FROM `fxa_profile`.`avatars`$/ { row = 1; url = ""; next }
row && /^###   @2=/ { url = substr($0, 11, length($0) - 11) }
row && /^###   @3=/ {
  if (url ~ /\/img\/a\/[0-9a-f]+$/) {
    sub(/.*\/img\/a\//, "", url)
    uid = hex(substr($0, 11, length($0) - 11))
    print url, (uid ~ /^[0-9a-f]+$/ && length(uid) == 32 ? uid : "?")
  }
  row = 0
}
