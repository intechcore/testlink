# Changelog

All notable changes to this image are recorded here. The format is loosely based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Image tags are
`<TestLink version>-<n>`; `<n>` counts the builds for one TestLink version.

## [Unreleased]

### Security
- Guzzle 7.19.1: a proxy request header no longer sets the HTTP proxy of CLI requests
  (GHSA-jxpx-53gf-mvvw).

### Added
- TestLink 1.9.20 from the upstream branch `testlink_1_9_20_fixed` on PHP 8.5 and Apache.
- Composer packages without known advisories: Smarty 4, PHPMailer 7, PhpSpreadsheet 5,
  Guzzle 7.18 and others. The build fails when `composer audit` finds one.
- `testlink-db` to install the schema and to upgrade it from 1.9.19.
- Settings from `/etc/testlink/conf.d/*.php`, database access from `TESTLINK_DB_*`.
- `X-Forwarded-*` headers count only from `TESTLINK_TRUSTED_PROXIES`, by default loopback only.
- Behind a TLS proxy the session cookie is `Secure`.
- Integration tests with MariaDB, OpenLDAP over LDAPS and Mailpit.
- Line coverage of the PHP code of the image, analyzed by SonarCloud in CI.

### Changed
- `testlink-db` lives in `/usr/local/lib/testlink/testlink-db.php`. `/usr/local/bin/testlink-db` links to it.

### Fixed
- A release only publishes the head of `main`. A queued rebuild of an older commit no longer moves
  `latest` back.
- A release checks the head of `main` again after the build. When `main` moved during the build,
  nothing is published. A release creates its GitHub release before it moves `latest`. Before,
  `1.9.20-7` moved `latest` and then failed to create its GitHub release.
- Only the CI run for the head of `main` updates the Trivy tracking issue. A duplicate issue is closed.

### Removed
- The REST API v1 and v2: upstream 1.9.20 removed the library they need. The REST API v3 stays.
