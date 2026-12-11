# TestLink 1.9.20 from the upstream maintenance branch, on PHP 8.5 with Apache.
# The upstream source is pinned by commit. Its composer dependencies are
# replaced by composer/composer.lock, which carries no known advisories.

# renovate: datasource=git-refs depName=https://github.com/TestLinkOpenSourceTRMS/testlink-code currentValue=testlink_1_9_20_fixed
ARG TESTLINK_COMMIT=9a9d13ce2ce88464c271068312685fe709618009

# ---------------------------------------------------------------------------
# Source: the upstream tree at the pinned commit, without the parts the image
# does not serve. The installer moves out of the web root: testlink-db uses
# its SQL files.
# ---------------------------------------------------------------------------
FROM composer:2.11.3@sha256:7300b1d7254fa3d1db0d6b30f006f7898fc768f28db6720607cb66e59566032f AS source
ARG TESTLINK_COMMIT
ADD --keep-git-dir=false https://github.com/TestLinkOpenSourceTRMS/testlink-code.git#${TESTLINK_COMMIT} /src
WORKDIR /src
COPY composer/composer.json composer/composer.lock ./
RUN rm -rf vendor composer.phar .git* .circleci .devcontainer .idea .squash.yml \
        docker docker-compose.yml Dockerfile .dockerignore .env.example \
        package.json yarn.lock docs \
        custom_config.inc.php.* config_db.inc.php \
        lib/api/xmlrpc/v1/sample_clients lib/api/xmlrpc/v1/sample_extended_server \
        third_party/ckeditor/samples third_party/kint/examples third_party/tinymce/examples \
        third_party/fogbugz-php-api/test third_party/fogbugz-php-api/sample.php \
        third_party/youtrackclient/test third_party/DataTables-1.10.24/README-media \
    && composer install --no-dev --no-interaction --no-progress --optimize-autoloader \
        --ignore-platform-req=ext-* \
    && composer audit --locked --no-interaction \
    && rm -f composer.json composer.lock \
    && mkdir -p /out/share \
    && mv install/sql /out/share/sql \
    && rm -rf install \
    && mv /src /out/html

# ---------------------------------------------------------------------------
# Runtime
# ---------------------------------------------------------------------------
FROM php:8.5.13-apache-trixie@sha256:256c25149bca6639f538ece3c5dda90684409227dec546b87ca174950569b8f1

ARG TESTLINK_COMMIT
LABEL org.opencontainers.image.title="testlink" \
      org.opencontainers.image.description="TestLink 1.9.20 test management on PHP 8.5 and Apache" \
      org.opencontainers.image.source="https://github.com/intechcore/testlink" \
      org.opencontainers.image.documentation="https://github.com/intechcore/testlink/blob/main/README.md" \
      org.opencontainers.image.licenses="GPL-2.0-or-later" \
      org.opencontainers.image.vendor="Intechcore GmbH" \
      org.opencontainers.image.authors="Sergey Grigoriev <s.grigoriev@intechcore.com>" \
      io.intechcore.testlink.commit="${TESTLINK_COMMIT}"

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# PHP extensions TestLink needs: mysqli (database), ldap (login), gd
# (charts), zip and intl (spreadsheet export). The compilers and headers of
# the base image ($PHPIZE_DEPS) go away in the same layer, with curl and xz.
# Only the runtime libraries stay.
# full-upgrade takes the Debian security fixes released after the base image.
# hadolint ignore=DL3008,SC2086
RUN apt-get update \
    && apt-get full-upgrade -y \
    && apt-get install -y --no-install-recommends \
        libldap2 libpng16-16t64 libjpeg62-turbo libfreetype6 libzip5 libicu76 \
        libldap-dev libpng-dev libjpeg-dev libfreetype-dev libzip-dev libicu-dev \
    && docker-php-ext-configure gd --with-freetype --with-jpeg \
    && docker-php-ext-install -j"$(nproc)" mysqli ldap gd zip intl \
    && apt-mark manual libldap2 libpng16-16t64 libjpeg62-turbo libfreetype6 libzip5 libicu76 \
    && apt-mark auto curl xz-utils \
    && apt-get purge -y --auto-remove \
        libldap-dev libpng-dev libjpeg-dev libfreetype-dev libzip-dev libicu-dev \
        $PHPIZE_DEPS libc6-dev linux-libc-dev curl xz-utils \
    && rm -rf /var/lib/apt/lists/* /usr/src/php* /usr/local/include/php \
    && php -m | grep -qx mysqli && php -m | grep -qx ldap && php -m | grep -qx gd

COPY --from=source --chown=root:root /out/html /var/www/html
COPY --from=source --chown=root:root /out/share/sql /usr/share/testlink/sql
COPY rootfs/ /

# Apache listens on 8080 as www-data. The code stays owned by root, so the
# web server cannot change it. Only /var/testlink is writable: uploads, logs
# and compiled templates.
RUN sed -i 's/^Listen 80$/Listen 8080/' /etc/apache2/ports.conf \
    && sed -i 's/<VirtualHost \*:80>/<VirtualHost *:8080>/' /etc/apache2/sites-available/000-default.conf \
    && a2enmod headers remoteip rewrite \
    && a2enconf testlink \
    && a2disconf other-vhosts-access-log serve-cgi-bin \
    && mv "$PHP_INI_DIR/php.ini-production" "$PHP_INI_DIR/php.ini" \
    && rm -rf /var/www/html/gui/templates_c /var/www/html/logs /var/www/html/upload_area \
    && mkdir -p /var/testlink/upload_area /var/testlink/logs /var/testlink/templates_c \
    && chown -R www-data:www-data /var/testlink /var/run/apache2 /var/log/apache2 \
    && chmod 0755 /usr/local/lib/testlink/testlink-db.php

ENV TESTLINK_TEMPLATES_C=/var/testlink/templates_c/ \
    TESTLINK_LOG_PATH=/var/testlink/logs/ \
    TESTLINK_UPLOAD_AREA=/var/testlink/upload_area/

VOLUME ["/var/testlink"]
EXPOSE 8080

# The healthcheck asks Apache on loopback with a static binary, so the image
# needs no curl: https://github.com/intechcore/container-healthcheck
COPY --from=ghcr.io/intechcore/container-healthcheck:0.1.5@sha256:11b6d18f7aaf65f3fc34afc6fa7ff7a83570dee6f11e4cc913cc09ed06ebbef4 \
    /container-healthcheck /usr/local/bin/container-healthcheck
ENV HEALTHCHECK_PORT=8080 \
    HEALTHCHECK_PATH=/login.php
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD ["container-healthcheck"]

ARG GIT_SHA=unknown
ARG BUILD_DATE=unknown
ARG BASE_IMAGE=unknown
ARG BASE_DIGEST=unknown
ARG VERSION=1.9.20
LABEL org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${GIT_SHA}" \
      org.opencontainers.image.created="${BUILD_DATE}" \
      org.opencontainers.image.base.name="${BASE_IMAGE}" \
      org.opencontainers.image.base.digest="${BASE_DIGEST}"

# SIGWINCH is the graceful stop of Apache: running requests finish first.
STOPSIGNAL SIGWINCH
# www-data
USER 33:33
