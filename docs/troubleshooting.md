# Troubleshooting

Symptoms and their fixes, by area. Each entry starts with what you see: an error text, a state, a log line. For how the stack is set up, start from [the docs index](README.md).

## Sync server

- **`docker compose up -d` fails, the Sync server stays down, with `ERROR: SYNC_X and X are both set ...`.** A setting has both its old and its new name, in `.env` or in the environment docker compose runs in. Run `./prepare_environment.sh --upgrade` for `.env`, or `unset` the old name in your shell. See [When both names are set](upgrading.md#when-both-names-are-set).
- **The init container refuses to start on an empty value, or on a `<REPLACE_WITH_...>` placeholder.** The public URL or a database password was never filled in. Set it in `.env` ([Settings](reference/settings.md#sync)).
- **The init container logs a warning listing old setting names, and the setup check "Old setting names (.env, environment)" fails.** Run `./prepare_environment.sh --upgrade`: see [Renamed settings](upgrading.md#renamed-settings).
- **`413 Request Entity Too Large` in `about:sync-log`.** The reverse proxy's limit of the request body is lower than the Sync server's: raise it, see [Request size](reverse-proxy.md#request-size). With the Helm chart, the Ingress annotation: see [Ingress](install/helm.md#ingress).
- **Anything else in `SYNC_MAX_USERS`** (empty, not a number) stops the init container, and with it the Sync server. The forms it takes: [Limits](limits.md#sync_max_users).
- **The account limit does not change after editing `.env`.** With `initial:N` the value is set only once; after that the admin UI manages it. See [Limits](limits.md#sync_max_users).
- **The Sync server crashes or panics, and its log shows no file or line.** The published images are built without debug information. Every release also has a debug image, the same server with it: set `SYNC_IMAGE_TAG=<release>-debug` (for example `0.25.2-debug`, the release you run; or `debug-latest`) in `.env` and `docker compose up -d`. With Quadlets, then `./prepare_environment.sh --render-units` and restart the Sync server's unit ([Change a setting](install/podman.md#change-a-setting)); with Helm, `--reuse-values --set image.syncstorageTag=0.25.2-debug`. Reproduce the crash: the panic's trace in the Sync server's log now has the file and line of each frame (`RUST_BACKTRACE=1` is set). Set the tag back afterwards (`latest`). To build one yourself: [Debug images](reference/images.md#sync-server).

## Databases

- **`ERROR 1419 ... You do not have the SUPER privilege and binary logging is enabled`** (init container or `fxa-policy`). Set `log_bin_trust_function_creators=ON` on the server: see [Server requirements](databases.md#server-requirements).
- **`ERROR 1267 (HY000) ... Illegal mix of collations ... for operation '=' or 'like'`** (the init container; the Sync server's log at a sign-up or a keys change, such as a password reset; or the admin UI's overview, its Invite-only Sync card). A release up to v2026.12.21 (included) on a database of mixed collations (v2026.12.21 fixed only the node load recount at the init container's start): a moved database ([Migrating](migrating.md#moving-the-database)), or your own server with a collation of its own ([Server requirements](databases.md#server-requirements)). Upgrade: nothing to change in the database.
- **`ERROR 2026 ... self-signed certificate in certificate chain`, then "Timeout waiting for database connection" in the init container.** Set `SYNC_DB_TLS_VERIFY=false` (Helm: `database.external.tlsVerify: false`).
- **"Timeout waiting for database connection", or the migrations never finish.** The containers cannot reach the server; the init container's message ends with the database client's last error (a name that does not resolve, a refused connection, a login). Check the host (not `localhost`), the port, the server's listen address, the firewall and the users' host part. Test from the stack's network: `docker compose run --rm --no-deps --entrypoint mariadb tokenserver_db_init --host=... --user=... -p --skip-ssl-verify-server-cert -e 'SELECT 1'`. With the Helm chart: `kubectl logs deploy/<release>-firefox-sync-syncstorage -c wait-db` (the server answers) and `-c db-bootstrap` (the logins).
- **`the Sync databases on your server lack what this release needs`** (or the accounts' databases), in `db-bootstrap` or `fxa-db-bootstrap`. A user, grant or database of `database-setup.sql` is missing, or a login is refused: the error names the statement. **`setup migrations NNN not applied`**: this release needs a file your server has not run, its SQL follows in the log. See [When a release needs new users or grants](databases.md#when-a-release-needs-new-users-or-grants).
- **`setup migrations of ... were applied as another file than this release's`**, in `db-bootstrap`. A file of `db/*/setup/` differs from the one that ran on your server: an edited checkout or image. Use this release's files; see [Setup migrations](databases.md#setup-migrations).
- **`Access denied` from PostgreSQL, or `no pg_hba.conf entry`.** Add a `host` line for the containers' addresses: see [Server requirements](databases.md#server-requirements).
- **A MariaDB or MySQL container does not start, with `keep-major.sh: this database is MySQL 8, the image is MySQL 9`** (or MariaDB). Its image setting (`SYNC_MARIADB_IMAGE`, `SYNC_MYSQL_IMAGE`, `FXA_MARIADB_IMAGE` or `FXA_MYSQL_IMAGE`) is not set, and its `lts` default is another major than the data. `./prepare_environment.sh --upgrade` pins it ([The database majors of an install from before](upgrading.md#the-database-majors-of-an-install-from-before)). To move the data to the new major instead: [MySQL 8 to 9](upgrading.md#mysql-8-to-9).
- **`Plugin 'mysql_native_password' is not loaded`** (MySQL 9, also for `root`). A user is still on `mysql_native_password`: for example an install from before moved to `mysql:lts` without step 2 of [MySQL 8 to 9](upgrading.md#mysql-8-to-9). Back on `FXA_MYSQL_IMAGE=mysql:8` the data no longer opens, because MySQL 9 upgraded it. Either restore the backup of that procedure ([Restore](backups.md#restore)), or start MySQL 9 once with `--skip-grant-tables`, run `FLUSH PRIVILEGES` and the `ALTER USER` of step 2.
- **The PostgreSQL container does not start, with `keep-major.sh: this database is PostgreSQL 18 ... Not started.`** The image is another major than the data: `SYNC_POSTGRES_IMAGE` is unset and `postgres:latest` moved on, or the pin changed. Set it to the major the data has (the message names it): see [PostgreSQL](upgrading.md#postgresql).
- **The setup check of the event log fails, and the admin UI's log says the event log is in the tokenserver database.** An install from before `ADMIN_DB_PASSWORD`: see [The admin UI's own database](upgrading.md#the-admin-uis-own-database).

## Self-hosted accounts

- **`ER_NOT_SUPPORTED_AUTH_MODE` from `fxa-migrations` or `fxa-auth`.** The accounts image has no [mozilla/fxa#21709](https://github.com/mozilla/fxa/pull/21709) (Mozilla's images before v1.350.0, or ours from before the patch). Then `FXA_MYSQL_USER` must use `mysql_native_password`, on MySQL 8.4 with `mysql_native_password=ON` (`fxa-db`: `FXA_MYSQL_IMAGE=mysql:8` with `FXA_MYSQL_ARGS`). For MySQL 9 use v1.350.0 or later, Mozilla's images too, or our current ones: see [MySQL 9](accounts.md#mysql-9).
- **`ER_CANT_DROP_FIELD_OR_KEY: Can't DROP FOREIGN KEY ..._ibfk_1` from `fxa-migrations`.** The server is MariaDB 12 and the accounts image does not have [mozilla/fxa#21494](https://github.com/mozilla/fxa/pull/21494) (Mozilla's images, or ours from before). Use our current images, or MariaDB 11.4 to 11.8 on a new database: see [MariaDB 12](accounts.md#mariadb-12).
- **`fxa-migrations` stops at once with `Access denied for user` and `not retried`.** The accounts database refused `FXA_MYSQL_USER`: a wrong `FXA_MYSQL_PASSWORD`, or missing grants. Unlike a server that does not answer yet, which is retried for 5 minutes, this stops at the first try. Fix the password or the grants ([Your own server](databases.md#your-own-server)), then start again. With the Helm chart the auth pod stays in its init containers until then. With Mozilla's own images (v1.350.0 on, without [mozilla/fxa#21731](https://github.com/mozilla/fxa/pull/21731) until a release has it), `fxa-migrations` exits without that error instead and is retried like a server not up yet, for 5 minutes: check the password and the grants when the migrations never finish.
- **`docker compose up -d` stops with an error after an upgrade.** `fxa-migrations` failed: `docker compose logs fxa-migrations` says why. To go back to the older release, restore the backup: see [Self-hosted accounts](upgrading.md#self-hosted-accounts).
- **`fxa-auth` stops at once with `Config 'mfa.jwt.secretKey' must be set in production`** (or `must be at least 32 bytes`), and stays `unhealthy`. The accounts image is v1.349.0 or later, the checkout older: since v1.349.0 the auth server needs its own key for the tokens that guard the password, email and 2-step changes. Update the checkout (`git pull`), then `docker compose up -d` (Quadlets: `./prepare_environment.sh --render-units`, then restart the units it names; Helm: a chart from then on). It derives the key from `FXA_OAUTH_SECRET`, nothing to add to `.env`: see [Self-hosted accounts](upgrading.md#self-hosted-accounts).
- **An uploaded profile picture shows for a few seconds, then goes back to the letter avatar.** An accounts image without the upstream fix takes the uploaded pictures for letter avatars and deletes their rows from the database: see [A profile picture goes back to the letter avatar](#a-profile-picture-goes-back-to-the-letter-avatar).
- **The accounts services stay `(health: starting)`.** They can take a few minutes after a start or an upgrade.
- **A new release runs on the old schema with Quadlets.** `podman auto-update` replaced the accounts services without running the migrations: see [Quadlets](upgrading.md#quadlets).
- **Firefox refuses to sign in to your accounts server.** The release is too old for that Firefox (for example Firefox 154 needs a recent one, because it switched to Bearer tokens). Upgrade: see [Self-hosted accounts](upgrading.md#self-hosted-accounts).
- **Firefox for Android (or iOS) stops right after the email: `Something went wrong. Error details: Invalid redirect parameter`.** See [Invalid redirect parameter](#invalid-redirect-parameter).
- **Firefox signs in to the account, but Sync never starts; the admin UI's setup check says "Sign-in keys (FXA_OAUTH_SERVER_URL) ... connection refused".** See [Sign-in keys: connection refused](#sign-in-keys-connection-refused).
- **`docker compose up -d` fails with `bind: address already in use`** for a port of the host (`127.0.0.1:9000`, `127.0.0.1:5000`...). Something else on the host has that port. Run `./prepare_environment.sh --upgrade`: it moves the ports something else took to the next free ones and writes `proxy/` again ([Ports in use](reverse-proxy.md#ports-in-use)); then put the new `proxy/` file into your proxy. By hand: change only that `*_EXPORT_PORT` in `.env`, then `./prepare_environment.sh --render-proxy`.

### Sign-in keys: connection refused

The Sync server checks every sign-in of Firefox with the keys at `FXA_OAUTH_SERVER_URL`. With the self-hosted accounts that is `http://fxa-auth:9000/v1`, container-to-container: inside the stack the accounts API always listens on `fxa-auth:9000`. `FXA_AUTH_EXPORT_PORT` is something else, the port of the host your reverse proxy reaches it on (`127.0.0.1:9000` by default). Changing the host port, for example to `127.0.0.1:9010` because the host had 9000 in use already, must not change `FXA_OAUTH_SERVER_URL`: set to `http://fxa-auth:9010/v1`, nothing answers there, every sign-in to Sync fails, and the admin UI's setup check **Sign-in keys** says `connection refused` (with the explicit `FXA_OAUTH_SERVER_URL is container-to-container` message). `prepare_environment.sh --upgrade` and `--render-proxy` warn of it too.

Fix `.env`:

```ini
FXA_OAUTH_SERVER_URL=http://fxa-auth:9000/v1
FXA_AUTH_EXPORT_PORT=127.0.0.1:9010
```

then `docker compose up -d` (Quadlets: `./prepare_environment.sh --render-units`, then restart the units it names). The setup itself picks a free host port for you when one is in use ([Ports in use](reverse-proxy.md#ports-in-use)), and never changes the ports inside the stack.

### Invalid redirect parameter

The accounts pages refused the Sync keys to the phone (`scopedKeys.validation`, see [Phones](accounts.md#phones)). The phones send no redirect URI, so the pages check the first one their client is registered with, your server's `/oauth/success/<client>`. Releases up to v2026.12.21 kept Mozilla's list, which has `https://accounts.firefox.com/oauth/success/<client>` instead, so Firefox for Android and Firefox for iOS could not sign in. Desktop, registered first with the WebChannel URN that list has, was not affected. Upgrade: the list follows `FXA_CONTENT_URL`.

Until then, set `SCOPED_KEYS_VALIDATION` on `fxa-content`, JSON on one line, with your `FXA_CONTENT_URL` (here `https://accounts.example.com`). These are Firefox for Android, iOS and the Reference Browser. It replaces the whole list, so keep `urn:ietf:wg:oauth:2.0:oob:oauth-redirect-webchannel`, or desktop stops (the pair-auth URN is in Mozilla's default too, kept as it is: v1.350.0's pages do not check it):

```json
{"https://identity.mozilla.com/apps/oldsync":{"redirectUris":["https://accounts.example.com/oauth/success/a2270f727f45f648","https://accounts.example.com/oauth/success/1b1a3e44c54fbb58","https://accounts.example.com/oauth/success/3c49430b43dfba77","urn:ietf:wg:oauth:2.0:oob:oauth-redirect-webchannel","urn:ietf:wg:oauth:2.0:oob:pair-auth-webchannel"]}}
```

With compose, in a compose file of your own added at the end of `COMPOSE_FILE` in `.env` ([The compose files](install/compose.md#the-compose-files)), under `services: fxa-content: environment:`, in single quotes; with the Quadlets, an `Environment='SCOPED_KEYS_VALIDATION=...'` line in a drop-in of `firefox-sync-fxa-content.container`; with the Helm chart, `kubectl set env` on the `fxa-content` Deployment (the next `helm upgrade` takes it away). After the upgrade, remove the variable: as long as it is set, it replaces the list of the release (the content server's log says `SCOPED_KEYS_VALIDATION is set`). Delete the line rather than leaving it empty: `fxa-content` does not start with an empty one.

### A profile picture goes back to the letter avatar

Accounts images without the fix (Mozilla's releases up to v1.350.0 at least, and ours before it) take every avatar under `FXA_PROFILE_URL` for a letter avatar, and so the uploaded pictures of `FXA_PROFILE_URL/img/` too ([Profile pictures](accounts.md#profile-pictures)). On the next profile load the profile server selects a letter avatar instead and deletes the picture's row from the `fxa_profile` database. The picture's files stay in the profile images volume.

The fix is in our accounts images that carry mozilla/fxa#<number>, the upstream fix that [upstream-patches.yml](reference/images.md#upstream-patches) applies. Our images list it in their label, as `mozilla/fxa#<number>@…`. This reads the label of the image the profile server runs:

```bash
docker image inspect -f '{{index .Config.Labels "org.firefox-sync.upstream-patches"}}' "$(docker inspect -f '{{.Image}}' "$(docker compose ps -q fxa-profile)")"
```

Mozilla's own images have no label: they have the fix from the release that [config/fxa/fixed-in](/config/fxa/fixed-in) names for mozilla/fxa#<number>, once Mozilla has released it.

On an image with the fix, the simplest way back is to upload the picture again. To give an account back the picture it had instead, put its row back as below. Don't do it on an image without the fix: the next profile load deletes the row again.

The commands below are for compose, run in the checkout. For the Quadlets and the chart, see [Other setups](#other-setups) under them. With an accounts image before v1.344.0, the row was kept but no longer selected. Step 1's list of deleted uploads is then empty: the account's uploads are its rows, `SELECT LOWER(HEX(id)) FROM fxa_profile.avatars WHERE url LIKE '%/img/a/%' AND userId = UNHEX('<uid>')`, the same way, and step 3 selects one again. The uid of an account's verified email: put the address in a file as in step 3, then `sh db/mysql/repair/avatar-restore.sh --uid-of-file <that file> |` and the client as in step 3.

1. Find the deleted pictures and whose they were. The files of a picture are named by its id: `<id>`, plus `<id>_small` and `<id>_large`.

    On MySQL (`FXA_DB=mysql`, the default), the database's binary log keeps every deleted row for 30 days, the uid of its account included. [db/mysql/repair/avatar-owners.sh](/db/mysql/repair/avatar-owners.sh) lists each deleted upload as `<id> <uid>`, oldest first. It runs in MariaDB's image, because the MySQL image has no `mysqlbinlog`, with the database's files mounted read-only. It decodes the log as it reads it, without writing a copy anywhere:

    ```bash
    docker run --rm --volumes-from "$(docker compose ps -q fxa-db):ro" -v "$PWD/db/mysql/repair:/repair:ro" --entrypoint sh mariadb:lts /repair/avatar-owners.sh
    docker compose exec fxa-profile ls /fxa/packages/fxa-profile-server/var/public
    ```

    Keep the lines whose `<id>` file is still there. An upload that its owner removed has no files left. An account the bug hit several times has a line for each picture: the last one is the newest. Step 3 takes the uid as it is; to tell the user, find the account's primary email:

    ```bash
    echo "SELECT normalizedEmail FROM fxa.emails WHERE uid = UNHEX('<uid>') AND isPrimary = 1;" |
      docker compose exec -T fxa-db sh -c 'MYSQL_PWD="${MYSQL_ROOT_PASSWORD:-$MARIADB_ROOT_PASSWORD}" "$(command -v mariadb || command -v mysql)" -uroot -N'
    ```

    No email means the account was deleted since: skip that picture. A `?` instead of the uid means that line couldn't be read with certainty: treat it as below.

    It needs a log of whole rows: `binlog_format=ROW` and `binlog_row_image=FULL`, the defaults of MySQL 8 and 9 and of the stack's `fxa-db` (`SELECT @@binlog_format, @@binlog_row_image` says what the server has now). The script fails, and says why, when it can't use the log: no binary log files (binary logging off, or the logs purged), a log `mariadb-binlog` can't read (with `binlog_transaction_compression` on, for one), statements instead of rows on `fxa_profile.avatars` (`binlog_format` STATEMENT or MIXED), or deleted rows that aren't whole (`binlog_row_image` MINIMAL). It never prints an owner it couldn't read from a whole deleted row. When it reads the log but finds no deleted upload, it says so: none was deleted in the 30 days the log keeps. In each of these cases, and on MariaDB (its binary log is off), go on as follows.

    Without the binary log the database no longer says whose a picture was. The files without a row are the ones whose id isn't in `SELECT LOWER(HEX(id)) FROM fxa_profile.avatars`, which you run the same way. Skip `00000000000000000000000000000000` and its sizes: that is the default picture, which never has a row. Open `https://profile.example.com/img/a/<id>` to see each other one, and only restore a picture whose owner you're sure of. Then step 3 takes the account's email instead of its uid.

1. Check that the picture's file is there: `docker compose exec fxa-profile ls -l /fxa/packages/fxa-profile-server/var/public/<id>`. The SQL can't see that volume, and a mistyped id of 32 hex characters would select a picture that doesn't exist.

1. Put the row back and select it. [db/mysql/repair/avatar-restore.sh](/db/mysql/repair/avatar-restore.sh) prints the SQL that does it, [avatar-restore.sql](/db/mysql/repair/avatar-restore.sql) with its inputs, for the database's client. Give it the account's uid from step 1, the picture's id and your `FXA_PROFILE_URL`:

    ```bash
    sh db/mysql/repair/avatar-restore.sh --uid '<uid>' --id '<id>' --base https://profile.example.com |
      docker compose exec -T fxa-db sh -c 'MYSQL_PWD="${MYSQL_ROOT_PASSWORD:-$MARIADB_ROOT_PASSWORD}" "$(command -v mariadb || command -v mysql)" -uroot'
    ```

    Without a uid, give the account's email in a file instead, `--email-file <that file>`. Make a new file that only you can read and open it in an editor: `(umask 077 && nano ~/restore-email.txt)`. Paste the address into it alone on one line, save it, and delete the file when you're done: `rm ~/restore-email.txt`. The address then never passes through your shell: one from someone's message can hold a `'` that would end a quoted argument, then a `$(` or a backtick that would run on your host. The script refuses a file with more than one line, an empty one, one over 1 KiB, one that isn't UTF-8 (an editor that saved it in another encoding, such as Windows-1252: save it as UTF-8), a control character, or an invisible one that a copy can bring along (a no-break or zero-width space, a direction mark, a variation selector, a BOM inside the line): then type the address in by hand. Letters of any script are fine. The zero-width non-joiner and joiner that some domain names hold (Persian, the Indic scripts) are taken only in the domain, after the `@`, between two non-ASCII characters: anywhere else they would make an address look like another account's, so the script refuses them. A BOM at the start of the file, which an editor saving "UTF-8 with BOM" adds, is dropped. The email must be one of the account's verified emails, its primary or a verified secondary one, never an unverified one (anyone can add an address that isn't theirs as an unverified secondary email). Given both, they must be the same account's. The script checks the uid, the id and the URL, and passes all four values to the SQL as hex, so nothing in them, a quote or a backslash, can end a string there or run SQL of its own. Don't write the SQL's `SET` line by hand with an address in quotes: on MySQL and MariaDB a backslash before a quote ends the string, a doubled quote or not. When the script refuses an input, it says why and the client gets nothing.

    It prints what it changed: `put back and selected <url> for …, uid <uid>` (the row and the selection), `URL corrected to <url> and selected` (a row an earlier run wrote with a wrong base), `selected <url>` (a row kept, the selection only), or `nothing changed:` and why. It changes nothing unless the account is found, `--base` is the address the stored avatars are under (in any case: the URL is written as they have it), and the id is free or already that account's uploaded picture (never a letter avatar), so it can't take a picture that another account has. A deleted picture has no row left to check against: for those it trusts the uid (or email) and id you give it, so take them from step 1. It replaces the avatar the account has selected now, an upload since included. Running it again changes nothing more.

    To undo it, delete the row (its selection goes with it, and the next profile load gives the letter avatar), then drop the cache as in the next step:

    ```bash
    echo "DELETE FROM fxa_profile.avatars WHERE id = UNHEX('<id>') AND userId = UNHEX('<uid>');" |
      docker compose exec -T fxa-db sh -c 'MYSQL_PWD="${MYSQL_ROOT_PASSWORD:-$MARIADB_ROOT_PASSWORD}" "$(command -v mariadb || command -v mysql)" -uroot'
    ```

1. The profile server keeps each profile in Redis for up to an hour. The picture shows again once that runs out, or right away when you drop that account's copy, with the uid of the result line:

    ```bash
    docker compose exec fxa-profile node -e "fetch('http://localhost:1111/v1/cache/<uid>', {method: 'DELETE', headers: {authorization: 'Bearer ' + process.env.AUTH_SECRET_BEARER_TOKEN}}).then(r => console.log(r.status))"
    ```

    It prints 200.

#### Other setups

| | Compose | Quadlets (the user running them) | Helm chart (release `ffs`) |
|---|---|---|---|
| the accounts database | `docker compose exec -T fxa-db` | `podman exec -i firefox-sync-fxa-db` | `kubectl exec -i ffs-firefox-sync-fxa-db-0 --` |
| the profile server | `docker compose exec fxa-profile` | `podman exec firefox-sync-fxa-profile` | `kubectl exec deploy/ffs-firefox-sync-fxa-profile -c profile --` |
| the binary log, step 1 | `docker run --rm --volumes-from "$(docker compose ps -q fxa-db):ro" …` | `podman run --rm --volumes-from firefox-sync-fxa-db:ro …` (`docker.io/library/mariadb:lts`) | copy it out first, see below |
| the running image's label | `docker inspect -f '{{.Image}}' "$(docker compose ps -q fxa-profile)"` | `podman inspect -f '{{.Image}}' firefox-sync-fxa-profile`, then `podman image inspect -f '{{index .Labels "org.firefox-sync.upstream-patches"}}'` | the image the pod runs, by digest: `kubectl get pod -l app.kubernetes.io/instance=ffs,app.kubernetes.io/component=fxa-profile -o jsonpath='{.items[0].status.containerStatuses[?(@.name=="profile")].imageID}'`, then `docker buildx imagetools inspect --format '{{json .Image}}' <that image> \| grep -o '"org.firefox-sync.upstream-patches": *"[^"]*"'` (one line per platform: the image is a multi-platform index). An image you loaded into the cluster yourself has no registry digest there: use the pod's image name, `.spec.containers[?(@.name=="profile")].image` |

With the chart, copy the binary log out of the database's pod, then read the copy. 30 days of it can take gigabytes: check the size first, and copy it to a directory outside the checkout, here `/tmp/binlogs`:

```bash
kubectl exec ffs-firefox-sync-fxa-db-0 -- sh -c 'du -ch /var/lib/mysql/binlog.[0-9]* | tail -n 1'
mkdir /tmp/binlogs && kubectl exec ffs-firefox-sync-fxa-db-0 -- sh -c 'cd /var/lib/mysql && tar -c binlog.[0-9]*' | tar -x -C /tmp/binlogs
docker run --rm -v /tmp/binlogs:/binlogs:ro -v "$PWD/db/mysql/repair:/repair:ro" --entrypoint sh mariadb:lts /repair/avatar-owners.sh /binlogs
```

Delete `/tmp/binlogs` afterwards: it holds the accounts' data. With your own database server, run step 1's queries, step 3 and its undo with your client (one that asks for its password works too: the script reads nothing from the terminal), as a user that can write `fxa_profile` and read `fxa.accounts` and `fxa.emails`; step 4 as for compose. If yours keeps a binary log, check it is one of whole rows (`SHOW VARIABLES LIKE 'binlog_format'` ROW, `SHOW VARIABLES LIKE 'binlog_row_image'` FULL; the script refuses another one), find its files with `SHOW VARIABLES LIKE 'log_bin_basename'` (for example `/var/lib/mysql/mysqld-bin`), copy them out as above and give the script their directory and name: `/repair/avatar-owners.sh /binlogs mysqld-bin`. A MariaDB server's own binary log works too, in ROW format.

## Backups

- **The `backup` or `backup-fxa` container is `unhealthy`.** Its loop stopped, its last run failed, or the last good run is more than 25 hours old. `docker compose logs backup` says which. See [Check that it runs](backups.md#check-that-it-runs).
- **A run failed with "another backup run ... was still going on".** A run waits for the one going on at most an hour, then fails. Check what holds the lock: a run that was killed has its lock taken over by the next run.
- **A restore loaded nothing, but did not fail.** Without `gunzip -t` a missing run (mistyped, or pruned by `BACKUP_KEEP`) gives the client an empty input, which it takes as a success. Use the commands of [Restore](backups.md#restore): they check the file first.
- **The restore of `ffs` fails on a `DEFINER`.** Restore the accounts as the user that made the dumps (`FXA_MYSQL_USER`): see [Restore](backups.md#restore).

## Podman

- **A setting changed in `.env` has no effect.** The installed units hold their own copy of the values: change it there, see [Change a setting](install/podman.md#change-a-setting).
- **`prepare_environment.sh` stops with `ERROR: <unit> needs <NAME>, which is not set in .env`.** A unit has a `%NAME%` placeholder the script has no value for: the units of `config/quadlet/` and the script come from different releases. Use the files of one release.
- **A one-shot unit does not run again** (the migrations, the init container, the sign-up policy). They stay "active" after their first run. Stop them along with the units that need them, as in [Quadlets](upgrading.md#quadlets).
- **The Sync server's state, logs and health checks.** See [Check the units](install/podman.md#check-the-units).
- **MySQL containers that cannot find `/etc/my.cnf` or their error messages, and that Podman cannot stop (`given PID did not die within timeout`), on an Ubuntu host with `mysql-server` installed.** The host's AppArmor profile for `/usr/sbin/mysqld` confines the `mysqld` of the `mysql` image in rootless Podman's containers too, as in [Kubernetes](#kubernetes): disable that profile as said there, or use MariaDB (the default) or PostgreSQL.
- **An init container stops with `Timeout waiting for database connection (postgres_db:5432): ... could not translate host name "postgres_db"`** (or `Unknown server host 'tokenserver_db'`) **right after `docker compose up -d` recreated the stack, with docker compose on Podman 4** (Ubuntu 24.04's Podman 4.9). The database container runs and is healthy, but Podman's DNS (aardvark-dns) does not find it: now and then Podman 4's network tools lose track of a container that compose recreated along with the others of its network. Run `docker compose down` (it keeps the volumes, unlike `down -v`), then `docker compose up -d`. We have seen it on Podman 4.9 only, not on Podman 5.
- **`rootless netns: kill network process: permission denied` on Ubuntu 26.04.** Ubuntu's AppArmor profile of `pasta` refuses the signal Podman sends it when the last container of its bridge networks goes ([Ubuntu bug 2154379](https://bugs.launchpad.net/bugs/2154379)): `docker compose up` on the Podman socket cannot remove the containers it recreates. Until Ubuntu fixes it, let `pasta` receive that signal, as CI does ([pasta-apparmor.sh](/.github/scripts/pasta-apparmor.sh)), and again after an update of the `passt` package puts the profile back:

    ```bash
    sudo sed -i 's|^\(\s*include <abstractions/pasta>\)$|\1\n  signal (receive) set=(term) peer=podman,|' /etc/apparmor.d/usr.bin.pasta
    sudo apparmor_parser -r /etc/apparmor.d/usr.bin.pasta
    ```

## Kubernetes

- **The Sync server's pod stays in `Init:` (`Init:Error`, `Init:CrashLoopBackOff`).** Read the logs of its init containers, in their order: `kubectl logs deploy/ffs-firefox-sync-syncstorage -c wait-db` (the database servers answer), `-c db-bootstrap` (your own server: its users and grants, a refused password stops it here), `-c sync-role` (PostgreSQL), `-c migrate` (a refused password of the bundled servers), `-c db-init` (`maxUsers`). A database server: `kubectl logs sts/ffs-firefox-sync-tokenserver-db` and `sts/ffs-firefox-sync-storage-db` (MariaDB, MySQL), `sts/ffs-firefox-sync-postgres` (PostgreSQL).
- **The accounts' auth pod stays in `Init:`.** Read its init containers' logs in their order: `kubectl logs deploy/ffs-firefox-sync-fxa-auth -c keys-copy` (with `fxa.keys.existingSecret`), `-c wait-db`, `-c db-bootstrap` (your own server: its users and grants), `-c migrations` (a refused password, or the database image of [MySQL 9](accounts.md#mysql-9)), `-c policy`, `-c wait-redis`. The content and profile pods wait for it in `wait-accounts` and `wait-auth`.
- **`CreateContainerConfigError`.** A key is missing from your `existingSecret`: `kubectl describe pod` names it. See [existingSecret](install/helm.md#existingsecret).
- **`helm install` fails with `firefox-sync: ...` before anything starts.** The values are refused: a release name too long, `database.bundled=false` without `database.external.host` or `existingSecret`, the admin UI's Ingress on the Sync server's host... The message says what to set.
- **`helm upgrade` fails with `StatefulSet.apps ... is invalid: spec: Forbidden: updates to statefulset spec`.** `database.persistence.*` changed, which Kubernetes never changes. The chart refuses that change first, unless it cannot read the cluster (`helm template`, a GitOps render). See [Volumes](install/helm.md#volumes).
- **`413 Request Entity Too Large` in `about:sync-log`.** The body size of the Ingress: see [Ingress](install/helm.md#ingress).
- **A node keeps an old `latest` image.** With `image.pullPolicy: IfNotPresent` it does not pull a newer one: see [Helm](upgrading.md#helm).
- **The bundled MySQL in `CrashLoopBackOff` on kind or k3s, on an Ubuntu host with `mysql-server` installed.** The host's AppArmor profile for `/usr/sbin/mysqld` also confines the `mysqld` of the `mysql` image, in pods that run unconfined. It denies `/etc/my.cnf`, `/usr/share/mysql-8.4` and the init file of the admin UI's users: the first start aborts half-way, and every next one finds no `mysql.user`. Disable that profile (the host's own MySQL then runs unconfined too), then delete the PVC of the half-made database:

    ```bash
    sudo ln -s /etc/apparmor.d/usr.sbin.mysqld /etc/apparmor.d/disable/ && sudo apparmor_parser -R /etc/apparmor.d/usr.sbin.mysqld
    ```

    Or use MariaDB (the default) or PostgreSQL. Docker's containers are not affected: they run in `docker-default`.
- **`helm upgrade` fails with `firefox-sync: database.image.<backend> is ... but the bundled database ... runs ...`.** The new image would move the data to another major: see [Database majors](upgrading.md#database-majors).

## Admin UI

- **A setup check fails.** Each check says what is wrong and what to do: see [Setup checks](admin/monitoring.md#setup-checks).
- **The admin UI does not start, and says `ffs_admin_ui` cannot create its tables.** Its grant on `ffs_admin` is missing on your own server: run the new `database-setup.sql` there ([The admin UI's own database](upgrading.md#the-admin-uis-own-database)).
- **With Quadlets on your own server, the admin UI does not start after an upgrade.** Its unit has only `ADMIN_DB_PASSWORD`: create its users first ([With Quadlets](upgrading.md#with-quadlets)).
- **Max users edits, slot resets or account deletions fail with a missing procedure.** An older init image runs with the newer admin UI: see [Rollback](upgrading.md#rollback).
