-- Gives an account back the profile picture whose row the profile server deleted (issue #31,
-- docs/troubleshooting.md#a-profile-picture-goes-back-to-the-letter-avatar). Run it only with an
-- accounts image that has the fix: else the next profile load deletes the row again.
--
-- Run it through avatar-restore.sh, which checks the inputs and sets them before this file:
--   avatar-restore.sh (--uid UID | --email-file FILE | both) --id ID --base FXA_PROFILE_URL | <client>
-- Don't write that SET line by hand with an address from someone's message in quotes: under the
-- default sql_mode a backslash before a quote ends the string, doubled or not, and the rest runs
-- as SQL, as root. avatar-restore.sh passes all four values as hex (CONVERT(X'…' USING
-- utf8mb4)), which nothing in them can end. Its inputs:
--   @uid    the account's uid, 32 hex characters, as avatar-owners.sh lists it; or NULL
--   @email  one of the account's verified emails (its primary, or a verified secondary one); or
--           NULL. With @uid as well, both must be the same account's
--   @email_given  1 when an email was given (avatar-restore.sh sets it): then an @email that
--           comes out NULL or empty changes nothing (on MySQL, CONVERT(... USING utf8mb4) of
--           bytes that aren't UTF-8 is NULL), rather than going ahead on @uid alone
--   @id     the picture's id, 32 hex characters: the name of its file in the profile images,
--           which must be there (the SQL can't see that volume)
--   @base   FXA_PROFILE_URL, e.g. https://profile.example.com: the one the profile server has
--           written its avatars under (the URL is written with the case they have)
-- It changes nothing unless the account is found, @base is the address of the avatars already
-- stored, and the id is either free (no row) or already that account's uploaded picture (not a
-- letter avatar): it can't take a picture another account has. A deleted picture has no row
-- left to check against: for those it trusts @uid (or @email) and @id; take them from the
-- binary log where you can. It replaces the account's selected avatar. The last line says what
-- it changed. Run again, it changes nothing more; run with the right @base after a wrong one,
-- it corrects the URL it wrote.
-- Undo: DELETE FROM fxa_profile.avatars WHERE id = UNHEX('<id>') AND userId = UNHEX('<uid>');
-- (its selection goes with it; the next profile load gives the letter avatar).

SET @email = NULLIF(LOWER(TRIM(@email)), '');
SET @email_bad = COALESCE(@email_given, 0) = 1 AND @email IS NULL;
SET @uid = NULLIF(LOWER(TRIM(@uid)), '');
SET @id = LOWER(TRIM(@id));
SET @base = TRIM(TRAILING '/' FROM TRIM(@base));
-- fxa.emails: every address of every account, each of one account only (UNIQUE); verified
-- only: anyone can add an address that isn't theirs as an unverified secondary email
-- (in utf8mb4_bin: exact, as FxA writes it lowercased; and no ERROR 1267 when the column has
-- another utf8mb4 collation than the server's default for the variable. CONVERT first: a NULL
-- @email, a restore by uid, is a binary string, which takes no utf8mb4 collation)
SET @by_email = (SELECT uid FROM fxa.emails WHERE normalizedEmail = CONVERT(@email USING utf8mb4) COLLATE utf8mb4_bin AND isVerified = 1);
SET @by_uid = (SELECT uid FROM fxa.accounts WHERE @uid REGEXP '^[0-9a-f]{32}$' AND uid = UNHEX(@uid));
SET @acct = CASE
  WHEN @email_bad THEN NULL
  WHEN @uid IS NOT NULL AND @email IS NOT NULL THEN IF(@by_uid = @by_email, @by_uid, NULL)
  ELSE COALESCE(@by_uid, @by_email) END;
SET @who = COALESCE(@email, 'the account');
SET @bid = IF(@id REGEXP '^[0-9a-f]{32}$', UNHEX(@id), NULL);
-- @base is where the stored avatars are: a letter avatar (<base>/v1/avatar/<letter>, as the bug
-- left one for each account it hit) or an upload (<base>/img/a/<id>) under it. The comparison
-- ignores case; @base then takes the stored avatars' own, so the URL written is theirs. The
-- URLs are compared in utf8mb4_bin, lowercased where case doesn't count: the column's collation
-- may be any (utf8mb3 upstream, a utf8mb4 one of its own after a conversion), and two
-- different utf8mb4 collations can't be compared (ERROR 1267)
SET @stored = (SELECT CONVERT(LEFT(url, CHAR_LENGTH(@base)) USING utf8mb4) FROM fxa_profile.avatars
  WHERE @base REGEXP '^https?://[^/]+'
    AND (LOWER(CONVERT(LEFT(url, CHAR_LENGTH(@base) + 11) USING utf8mb4)) COLLATE utf8mb4_bin = LOWER(CONCAT(@base, '/v1/avatar/'))
      OR LOWER(CONVERT(LEFT(url, CHAR_LENGTH(@base) + 7) USING utf8mb4)) COLLATE utf8mb4_bin = LOWER(CONCAT(@base, '/img/a/')))
  LIMIT 1);
SET @base_ok = @stored IS NOT NULL;
SET @base = COALESCE(@stored, @base);
SET @url = CONCAT(@base, '/img/a/', @id);
SET @go = @acct IS NOT NULL AND @bid IS NOT NULL AND @base_ok;
-- the row of that id before: none, this account's upload, or something else
SET @row_url = (SELECT url FROM fxa_profile.avatars WHERE id = @bid AND userId = @acct);
SET @row_other = EXISTS (SELECT 1 FROM fxa_profile.avatars WHERE id = @bid AND userId <> @acct);

-- the picture's row, only for a free id
INSERT INTO fxa_profile.avatars (id, url, userId, providerId)
  SELECT @bid, @url, @acct, p.id FROM fxa_profile.avatar_providers p
  WHERE p.name = 'fxa' AND @go AND @row_url IS NULL AND NOT @row_other;
SET @inserted = ROW_COUNT();

-- that account's upload with another URL: the one a wrong @base wrote, corrected (a letter
-- avatar, <…>/v1/avatar/<letter>, never)
UPDATE fxa_profile.avatars SET url = @url
  WHERE id = @bid AND userId = @acct AND @go AND CONVERT(url USING utf8mb4) COLLATE utf8mb4_bin <> @url AND url LIKE '%/img/a/%';
SET @corrected = ROW_COUNT();

-- selected, only this account's upload of that URL (also a row kept but not selected, as
-- accounts images before v1.344.0 left it)
INSERT INTO fxa_profile.avatar_selected (userId, avatarId)
  SELECT userId, id FROM fxa_profile.avatars WHERE id = @bid AND userId = @acct AND CONVERT(url USING utf8mb4) COLLATE utf8mb4_bin = @url AND @go
  ON DUPLICATE KEY UPDATE avatarId = VALUES(avatarId);
SET @selected = ROW_COUNT();

SET @tail = CONCAT(' for ', @who, ', uid ', LOWER(HEX(@acct)), ': now drop the profile cache of that uid');
SELECT CASE
  WHEN @email_bad THEN 'nothing changed: the email given is empty or not UTF-8 (save its file as UTF-8)'
  WHEN @uid IS NULL AND @email IS NULL THEN 'nothing changed: set @uid or @email'
  WHEN @uid IS NOT NULL AND @by_uid IS NULL THEN 'nothing changed: no account with that uid'
  WHEN @email IS NOT NULL AND @by_email IS NULL THEN 'nothing changed: no account with that email (verified)'
  WHEN @acct IS NULL THEN 'nothing changed: @uid and @email are two different accounts'
  WHEN @bid IS NULL THEN 'nothing changed: the id is not 32 hex characters'
  WHEN NOT @base_ok THEN 'nothing changed: no avatar is stored under that @base, set it to FXA_PROFILE_URL'
  WHEN @row_other THEN 'nothing changed: that id is another account''s picture'
  WHEN @row_url IS NOT NULL AND @row_url NOT LIKE '%/img/a/%' THEN 'nothing changed: that id is not an uploaded picture of this account (a letter avatar, or another provider''s)'
  WHEN @inserted > 0 THEN CONCAT('put back and selected ', @url, @tail)
  WHEN @corrected > 0 THEN CONCAT('URL corrected to ', @url, ' and selected', @tail)
  WHEN @selected > 0 THEN CONCAT('selected ', @url, @tail)
  ELSE CONCAT('nothing changed: ', @url, ' is already selected for ', @who, ', uid ', LOWER(HEX(@acct)))
END AS result;
