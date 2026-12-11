# Coverage image: the tested image with pcov. Only tests/coverage.sh builds it.
#
#   docker build --build-arg IMAGE=<image> --build-arg BASE=<runtime base> tests/coverage
#
# BASE is the runtime base of the image, so pcov matches its PHP build.
ARG BASE
ARG IMAGE

FROM ${BASE} AS pcov
# renovate: datasource=github-tags depName=krakjoe/pcov
ARG PCOV_VERSION=1.0.12
RUN pecl install "pcov-${PCOV_VERSION}" \
    && cp "$(php-config --extension-dir)/pcov.so" /pcov.so

# hadolint ignore=DL3006
FROM ${IMAGE}
USER 0:0
COPY --from=pcov /pcov.so /tmp/pcov.so
RUN mv /tmp/pcov.so "$(php -r 'echo ini_get("extension_dir");')/pcov.so"
COPY coverage.ini /usr/local/etc/php/conf.d/zzz-coverage.ini
COPY prepend.php /usr/local/lib/testlink-coverage/prepend.php
# www-data
USER 33:33
