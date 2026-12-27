-- Gives an account back the profile picture whose row the profile server deleted (issue #31,
-- docs/troubleshooting.md#a-profile-picture-goes-back-to-the-letter-avatar). Run it only with an
-- accounts image that has the fix: else the next profile load deletes the row again.
--
-- Set first, in the same session (the client's input, before this file):
--   @email  the account's email
--   @id     the picture's id, 32 hex characters: the name of its file in the profile images
--   @base   FXA_PROFILE_URL, e.g. 'https://profile.example.com'
-- It changes nothing unless the account exists and the id is either free (no row) or already
-- that account's picture, so it can't take a picture another account has. A deleted picture has
-- no row left to check against: for those it trusts @email and @id (take them from the binary
-- log where you can). Run again, it changes nothing more. The last line says what it did.

SET @id = LOWER(TRIM(@id));
SET @base = TRIM(TRAILING '/' FROM @base);
SET @uid = (SELECT uid FROM fxa.accounts WHERE normalizedEmail = LOWER(@email));
SET @bid = IF(@id REGEXP '^[0-9a-f]{32}$', UNHEX(@id), NULL);

-- the picture's row, only for a free id and an existing account
INSERT INTO fxa_profile.avatars (id, url, userId, providerId)
  SELECT @bid, CONCAT(@base, '/img/a/', @id), @uid, p.id FROM fxa_profile.avatar_providers p
  WHERE p.name = 'fxa' AND @uid IS NOT NULL AND @bid IS NOT NULL AND @base LIKE 'http%'
    AND NOT EXISTS (SELECT 1 FROM fxa_profile.avatars a WHERE a.id = @bid);

-- selected, only if the row is this account's (also a row kept but not selected, as accounts
-- images before v1.344.0 left it)
INSERT INTO fxa_profile.avatar_selected (userId, avatarId)
  SELECT userId, id FROM fxa_profile.avatars WHERE id = @bid AND userId = @uid
  ON DUPLICATE KEY UPDATE avatarId = VALUES(avatarId);

SELECT CASE
  WHEN @uid IS NULL THEN 'nothing changed: no account with that email'
  WHEN @bid IS NULL THEN 'nothing changed: the id is not 32 hex characters'
  WHEN EXISTS (SELECT 1 FROM fxa_profile.avatar_selected WHERE userId = @uid AND avatarId = @bid)
    THEN CONCAT('selected ', @id, ' for ', @email, ': now drop the profile cache')
  WHEN @base IS NULL OR @base NOT LIKE 'http%' THEN 'nothing changed: @base is not FXA_PROFILE_URL'
  ELSE 'nothing changed: that id is another account''s picture'
END AS result;
