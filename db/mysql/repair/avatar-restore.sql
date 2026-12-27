-- Gives an account back the profile picture whose row the profile server deleted (issue #31,
-- docs/troubleshooting.md#a-profile-picture-goes-back-to-the-letter-avatar). Run it only with an
-- accounts image that has the fix: else the next profile load deletes the row again.
--
-- Set first, in the same session (the client's input, before this file):
--   @email  one of the account's emails: the one it signed up with, its primary or a
--           secondary one (a quote in it doubled: 'o''neil@example.com')
--   @id     the picture's id, 32 hex characters: the name of its file in the profile images,
--           which must be there (the SQL can't see that volume)
--   @base   FXA_PROFILE_URL, e.g. 'https://profile.example.com': the one the profile server has
--           written its avatars under
-- It changes nothing unless the email is one account's, @base is the address of the avatars
-- already stored, and the id is either free (no row) or already that account's picture: it
-- can't take a picture another account has. A deleted picture has no row left to check
-- against: for those it trusts @email and @id (take them from the binary log where you can).
-- It replaces the account's selected avatar. Run again, it changes nothing more; run with the
-- right @base after a wrong one, it corrects the URL it wrote. The last line says what it did.
-- Undo: DELETE FROM fxa_profile.avatars WHERE id = UNHEX('<id>') AND userId = UNHEX('<uid>');
-- (its selection goes with it; the next profile load gives the letter avatar).

SET @email = LOWER(TRIM(@email));
SET @id = LOWER(TRIM(@id));
SET @base = TRIM(TRAILING '/' FROM TRIM(@base));
-- fxa.emails: every address of every account, each of one account only (UNIQUE)
SET @uid = (SELECT uid FROM fxa.emails WHERE normalizedEmail = @email);
SET @bid = IF(@id REGEXP '^[0-9a-f]{32}$', UNHEX(@id), NULL);
SET @url = CONCAT(@base, '/img/a/', @id);
-- @base is where the stored avatars are: a letter avatar (<base>/v1/avatar/<letter>, as the bug
-- left one for each account it hit) or an upload (<base>/img/a/<id>) under it
SET @base_ok = IFNULL(@base REGEXP '^https?://[^/]+' AND EXISTS (SELECT 1 FROM fxa_profile.avatars
  WHERE LEFT(url, CHAR_LENGTH(@base) + 11) = CONCAT(@base, '/v1/avatar/')
     OR LEFT(url, CHAR_LENGTH(@base) + 7) = CONCAT(@base, '/img/a/')), 0);

-- the picture's row, only for a free id, an existing account and the right @base
INSERT INTO fxa_profile.avatars (id, url, userId, providerId)
  SELECT @bid, @url, @uid, p.id FROM fxa_profile.avatar_providers p
  WHERE p.name = 'fxa' AND @uid IS NOT NULL AND @bid IS NOT NULL AND @base_ok
    AND NOT EXISTS (SELECT 1 FROM fxa_profile.avatars a WHERE a.id = @bid);

-- that account's row with another URL: the one a wrong @base wrote, corrected
UPDATE fxa_profile.avatars SET url = @url
  WHERE id = @bid AND userId = @uid AND @base_ok AND url <> @url AND url LIKE '%/img/a/%';

-- selected, only if the row is this account's (also a row kept but not selected, as accounts
-- images before v1.344.0 left it)
INSERT INTO fxa_profile.avatar_selected (userId, avatarId)
  SELECT userId, id FROM fxa_profile.avatars WHERE id = @bid AND userId = @uid AND @base_ok
  ON DUPLICATE KEY UPDATE avatarId = VALUES(avatarId);

SELECT CASE
  WHEN @uid IS NULL THEN 'nothing changed: no account with that email'
  WHEN @bid IS NULL THEN 'nothing changed: the id is not 32 hex characters'
  WHEN NOT @base_ok THEN 'nothing changed: no avatar is stored under that @base, set it to FXA_PROFILE_URL'
  WHEN EXISTS (SELECT 1 FROM fxa_profile.avatar_selected s JOIN fxa_profile.avatars a ON a.id = s.avatarId
               WHERE s.userId = @uid AND s.avatarId = @bid AND a.url = @url)
    THEN CONCAT('selected ', @url, ' for ', @email, ', uid ', LOWER(HEX(@uid)), ': now drop the profile cache of that uid')
  WHEN EXISTS (SELECT 1 FROM fxa_profile.avatars WHERE id = @bid AND userId = @uid)
    THEN 'nothing changed: that id is a row of this account that is not an uploaded picture'
  ELSE 'nothing changed: that id is another account''s picture'
END AS result;
