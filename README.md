# testlink

[![CI](https://github.com/intechcore/testlink/actions/workflows/ci.yml/badge.svg)](https://github.com/intechcore/testlink/actions/workflows/ci.yml)
[![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/intechcore/testlink/badge)](https://scorecard.dev/viewer/?uri=github.com/intechcore/testlink)
[![Release](https://img.shields.io/github/v/release/intechcore/testlink)](https://github.com/intechcore/testlink/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

[![Quality Gate Status](https://sonarcloud.io/api/project_badges/measure?project=intechcore_testlink&metric=alert_status)](https://sonarcloud.io/summary/new_code?id=intechcore_testlink)

[TestLink](https://github.com/TestLinkOpenSourceTRMS/testlink-code) 1.9.20 test management on
PHP 8.5 and Apache, Debian 13. It replaces the retired `bitnami/testlink` image.

The image builds the upstream maintenance branch `testlink_1_9_20_fixed` at a pinned commit. It
replaces the composer packages of upstream with versions that carry no known advisories, and runs
with a hardened Apache and PHP setup.

## Quick Start

```yaml
# docker-compose.yml
services:
  testlink:
    # renovate: image=ghcr.io/intechcore/testlink
    image: ghcr.io/intechcore/testlink:1.9.20-13
    ports:
      - "8080:8080"
    environment:
      TESTLINK_DB_HOST: mariadb
      TESTLINK_DB_NAME: testlink
      TESTLINK_DB_USER: testlink
      TESTLINK_DB_PASSWORD_FILE: /run/secrets/db
    volumes:
      - testlink-data:/var/testlink
      - ./conf.d:/etc/testlink/conf.d:ro
      - ./secrets/db:/run/secrets/db:ro
    depends_on: [mariadb]

  mariadb:
    image: mariadb:11.8
    environment:
      MARIADB_RANDOM_ROOT_PASSWORD: "1"
      MARIADB_DATABASE: testlink
      MARIADB_USER: testlink
      MARIADB_PASSWORD_FILE: /run/secrets/db
    volumes:
      - mariadb-data:/var/lib/mysql
      - ./secrets/db:/run/secrets/db:ro

volumes:
  testlink-data:
  mariadb-data:
```

Create the database password file first. Without it, Compose creates a directory in its place:

```sh
mkdir -p secrets && openssl rand -hex 24 > secrets/db && chmod 644 secrets/db
```

Create the schema once, then start TestLink. Export `TESTLINK_ADMIN_PASSWORD` first, at least 12
characters: it becomes the password of the user `admin`.

```sh
docker compose up -d mariadb
docker compose run --rm -e TESTLINK_ADMIN_PASSWORD testlink testlink-db install
docker compose up -d
```

TestLink is then at `http://localhost:8080`.

## Features

- Apache runs as www-data on port 8080, never as root
- The code is read-only for the web server
- No installer in the web root
- `testlink-db` installs the schema and upgrades it from 1.9.19
- Code, configuration, logs and uploads are never served
- Security headers on every response
- `X-Forwarded-*` headers count only from trusted proxies
- Uploads are stored outside the web root
- LDAP login over LDAPS with a verified certificate
- The XML-RPC API, attachments and the Excel export
- Mail over SMTP

## Configuration

| Path | Content |
|---|---|
| `/etc/testlink/conf.d` | Your TestLink settings as `*.php` files, read in name order after `config.inc.php`: LDAP, SMTP, attachments |
| `/var/testlink` | Volume: `upload_area/`, `logs/` and the compiled templates |

Settings go into PHP files in `/etc/testlink/conf.d/`, with the variables of the upstream
`config.inc.php`. Do not mount over `custom_config.inc.php`: the image uses it to read
`conf.d`. An example for LDAP over LDAPS and SMTP:

```php
<?php
$tlCfg->authentication['method'] = 'LDAP';
$tlCfg->authentication['ldap'][1]['ldap_server'] = 'ldaps://ldap.example.org:636';
$tlCfg->authentication['ldap'][1]['ldap_port'] = '636';
$tlCfg->authentication['ldap'][1]['ldap_root_dn'] = 'ou=people,dc=example,dc=org';
$tlCfg->authentication['ldap'][1]['ldap_bind_dn'] = 'cn=readonly,dc=example,dc=org';
$tlCfg->authentication['ldap'][1]['ldap_bind_passwd'] = getenv('LDAP_BIND_SECRET');
$g_smtp_host = 'smtp.example.org';
```

## Environment Variables

| Variable | Default | Description |
|---|---|---|
| `TESTLINK_DB_HOST` | `mariadb` | Database host |
| `TESTLINK_DB_PORT` | `3306` | Database port |
| `TESTLINK_DB_NAME` | `testlink` | Database name |
| `TESTLINK_DB_USER` | `testlink` | Database user |
| `TESTLINK_DB_PASSWORD` | empty | Database password |
| `TESTLINK_DB_TABLE_PREFIX` | empty | Table prefix, letters, digits and `_` |
| `TESTLINK_ADMIN_PASSWORD` | none | Password of `admin`, for `testlink-db install` only |
| `TESTLINK_TRUSTED_PROXIES` | loopback | Comma separated CIDRs whose `X-Forwarded-*` headers count |
| `TESTLINK_DB_WAIT` | `60` | Seconds `testlink-db` waits for the database |
| `LDAPTLS_CACERT` | system CAs | CA file for LDAPS, if the LDAP certificate is not from a public CA |

Each `TESTLINK_*` secret also reads from a file: `TESTLINK_DB_PASSWORD_FILE`,
`TESTLINK_ADMIN_PASSWORD_FILE`.

### Behind a reverse proxy

TestLink builds its links from `X-Forwarded-Host` and `X-Forwarded-Proto` and keeps them in the
session. The image accepts these headers, `X-Forwarded-Port` and `X-Forwarded-For` only from
`TESTLINK_TRUSTED_PROXIES`, by default loopback only. From any other client it drops them. Set the
variable to the address of your reverse proxy, for example `10.0.0.10/32`. Do not trust a whole
private network: it may hold other containers, or a NAT gateway that every client passes.

### Attachments

TestLink 1.9.20 accepts only the file types of `$tlCfg->attachments->allowed_files`, by default
`doc,xls,gif,png,jpg,xlsx,csv`, and only names that match
`$tlCfg->attachments->allowed_filenames_regexp`, by default 1 to 20 letters, digits, `_` and `-`.
Older versions had no such check. Widen both in `conf.d` if your users attach other files.

### APIs

The XML-RPC API is at `/lib/api/xmlrpc/v1/xmlrpc.php`, the REST API at `/lib/api/rest/v3/`, both
with the API key of a user. Upstream 1.9.20 removed the library of the REST API v1 and v2, so the
image does not serve them.

## Upgrade from TestLink 1.9.19

1. Back up the database and the upload folder of the old installation.
2. Dump the old database and import it into the new MariaDB.
3. Copy the old `upload_area` into the volume, to `/var/testlink/upload_area`. Then give it to
   `www-data`: `docker compose run --rm -u 0 testlink chown -R 33:33 /var/testlink/upload_area`.
   Bitnami wrote it as UID 1001, and TestLink cannot add files to those folders.
4. Run `docker compose run --rm testlink testlink-db upgrade`. On an error, restore the backup.
5. Start the service. Old MD5 passwords keep working.

`testlink-db upgrade` applies the upgrade SQL of upstream, `DB 1.9.19` to `DB 1.9.20`. A second run
changes nothing. `testlink-db status` prints the schema version.

## Building Locally

```sh
make build              # testlink:dev
make test               # integration tests
make coverage           # integration tests with PHP line coverage, build/coverage.xml
make lint               # ShellCheck, Hadolint, contract coverage
make scan               # Trivy, CRITICAL and HIGH
```

## Testing

`tests/integration/test-integration.sh <image>` starts TestLink with MariaDB, the OpenLDAP image of
`ghcr.io/intechcore/openldap` with LDAPS, and Mailpit. It creates random credentials and a test CA
for each run. It checks:

- the image: user, ports, read-only code, no installer and no compiler;
- the schema tool: install, upgrade of a 1.9.19 schema from upstream, error messages;
- the web server: blocked paths, headers, TRACE, cookies, the trusted proxy rules;
- LDAP: login, auto-created users, wrong passwords, filter injection, a certificate for another
  host name;
- the application through the XML-RPC API: project, suite, test case, plan, build, results,
  attachments, a refused PHP upload, pages without PHP errors, the Excel export, mail;
- the upgraded 1.9.19 database: an old MD5 password, old data, new builds.

`tests/coverage.sh <image> <dir>` runs the same tests on the image with pcov added. It writes the
line coverage of the PHP code in `rootfs/` to `<dir>/coverage.xml`. CI sends it to SonarCloud.

`tests/contract.sh` checks that every feature above and every configuration path has a test.

## Releasing New Versions

Releases are automatic, see [Automatic Releases](#automatic-releases). To release by hand, run the
**Release** workflow (`workflow_dispatch`). It builds and tests the image on amd64 and arm64, each
on its own job, and pushes exactly the tested images. It reads the TestLink version from the image
and pushes `<version>-<n>` to ghcr.io. It signs that image, then moves `<version>` and `latest` to
it. `<n>` counts the builds for one TestLink version. A release starts only from the head of `main`; it checks this before the build and again before it publishes.
A run for an older commit ends without a release, with a warning.

The release notes start with the rebuild reason, then the `CHANGELOG.md` entries added since the
previous release. A table lists TestLink with its upstream commit, PHP, Apache HTTPD and the base
image with its digest. The commits follow in a collapsed block.

Pull requests and pushes to `main` run `ci.yml`: lint (ShellCheck, Hadolint, PHP syntax,
actionlint, zizmor, `trivy config`), the integration tests on amd64 and arm64, the coverage run
with the SonarCloud analysis, and a Trivy scan of the image. Trivy fails on CRITICAL findings and
reports HIGH ones to a tracking issue. Only the run for the head of `main` changes the issue.

### Verify an image

```sh
gh attestation verify oci://ghcr.io/intechcore/testlink:1.9.20-1 --owner intechcore
```

### Automatic Releases

The `Rebuild` workflow checks the published `latest` image every night, and on each push to `main`
that changes an input of the image. It releases the next build (`1.9.20-1 → 1.9.20-2`) when:

- the base image digest pinned in the last `FROM` differs from the
  `org.opencontainers.image.base.digest` label of the published image;
- Trivy finds fixable CRITICAL or HIGH vulnerabilities in Debian packages of the published image;
- apt has a newer version of a package of the running server: Apache, its modules, the PHP
  extensions and the libraries they link, see `.github/scripts/runtime-package-updates.sh`;
- the `Dockerfile`, `composer/` or `rootfs/` changed since the commit in the
  `org.opencontainers.image.revision` label. A new upstream TestLink commit is such a change.

Renovate proposes new upstream commits of `testlink_1_9_20_fixed`, minor and patch composer updates
and lock file maintenance. Upstream commits never merge by themselves: review the upstream diff
first. Renovate keeps the major of each composer package: TestLink code is written against it.
It keeps the PHP minor too: move to a new PHP minor by hand, after a test of TestLink on it.
`league/oauth2-client` stays below 2.10, which needs Guzzle 8.

## Architecture

- Multi-arch: `linux/amd64`, `linux/arm64`
- Base image: `php:8.5-apache-trixie`, with `apt-get full-upgrade` at build time
- User: `www-data` (UID 33), port 8080
- Code: `/var/www/html`, owned by root; data: `/var/testlink`
- Schema SQL of upstream: `/usr/share/testlink/sql`

TestLink itself is licensed under the GPL 2.0 or later. This repository holds the build files only.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Report vulnerabilities privately, see [SECURITY.md](SECURITY.md).

## Disclaimer

This image is provided "as is", without warranty of any kind, as the LICENSE states. Use it at
your own risk. Intechcore GmbH is not liable for damage from its use, as far as the law allows. It
is published free of charge, outside of any commercial offering, with no obligation to support
it. Security reports are welcome, see SECURITY.md.

## License

MIT, see [LICENSE](LICENSE). TestLink is GPL-2.0-or-later.
