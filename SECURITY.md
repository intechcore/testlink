# Security policy

## Reporting a vulnerability

Report a vulnerability privately through GitHub:
https://github.com/intechcore/testlink/security/advisories/new
(the **Security** tab, **Report a vulnerability**). Do not open a public issue for it.

We answer within a week. The fix goes into the next release, and its release notes name it.

## Supported versions

Only the latest image, `ghcr.io/intechcore/testlink:latest`, gets fixes. Automatic
releases pick up fixed packages and base image updates.

## Scope

The image: the Dockerfile, the Apache and PHP configuration it ships, the scripts, the tests and the
workflows.

Vulnerabilities in upstream software (TestLink, PHP, Apache httpd, the composer packages, the
Debian packages and the `php` base image) belong to the upstream project. Tell us as well if this project
is affected, so we can release a fix when the upstream fix is out.
