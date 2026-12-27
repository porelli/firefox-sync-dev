# The uploaded profile pictures whose rows were deleted, and their accounts, from the accounts
# database's binary log on MySQL (issue #31, docs/troubleshooting.md#a-profile-picture-goes-back-to-the-letter-avatar).
# avatar-owners.sh runs it on the output of MariaDB's client (the MySQL images have no mysqlbinlog)
#   mariadb-binlog -d fxa_profile -T avatars --base64-output=DECODE-ROWS -v binlog.[0-9]*
# and it prints one line per deleted upload, oldest first: its id (its file's name) and the
# account's uid, both in hex. Run with LC_ALL=C. Not tried on MySQL's own mysqlbinlog.
# The log keeps a BINARY value without its trailing 0x00 bytes; they are put back. It prints a
# byte below 0x20 as \xNN, any other as itself, a backslash too: a \xNN with NN of 0x20 or more is
# a backslash then. "?" instead of the uid when it can't be read back without doubt: shorter
# than 16 bytes by 3 or more, with a \xNN that could be a backslash and 3 characters (1 uid in
# about 16 million, the last 3 bytes 0x00).
BEGIN { for (i = 0; i < 256; i++) ord[sprintf("%c", i)] = i; for (i = 0; i < 16; i++) hexval[sprintf("%x", i)] = i }
function byte(h) { return hexval[substr(h, 1, 1)] * 16 + hexval[substr(h, 2, 1)] }
# the value's bytes in hex, escapes the number of \xNN read as escapes
function hex(v,   out, i, c, h) {
  out = ""; escapes = 0
  for (i = 1; i <= length(v); i++) {
    c = substr(v, i, 1); h = tolower(substr(v, i + 2, 2))
    if (c == "\\" && substr(v, i + 1, 1) == "x" && h ~ /^[0-9a-f][0-9a-f]$/ && byte(h) < 32) { out = out h; i += 3; escapes++ }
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
    if (length(uid) <= 26 && escapes) uid = "?"
    else while (length(uid) < 32) uid = uid "00"
    print url, (uid ~ /^[0-9a-f]+$/ && length(uid) == 32 ? uid : "?")
  }
  row = 0
}
