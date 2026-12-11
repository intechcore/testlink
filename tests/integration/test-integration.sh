#!/bin/bash
set -euo pipefail

# Integration tests of the TestLink image: structure, security, LDAP login,
# the XML-RPC workflow, mail, and the schema upgrade from 1.9.19.
#
# Usage: tests/integration/test-integration.sh [IMAGE]
# Requires: docker compose, curl, openssl, python3.

IMAGE="${1:-testlink:test}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
WORK="$SCRIPT_DIR/.work"
export IMAGE
export TESTLINK_PORT="${TESTLINK_PORT:-18080}"
export TESTLINK_BADTLS_PORT="${TESTLINK_BADTLS_PORT:-18081}"
export TESTLINK_MIGRATED_PORT="${TESTLINK_MIGRATED_PORT:-18082}"
export MAILPIT_PORT="${MAILPIT_PORT:-18025}"
BASE_URL="http://127.0.0.1:${TESTLINK_PORT}"

# The 1.9.19 schema the migration test starts from: upstream tag 1.9.19.
TL1919_COMMIT=fdcaf803146558e13c9e8ff97089bc0abfe61514
TL1919_SQL_URL="https://raw.githubusercontent.com/TestLinkOpenSourceTRMS/testlink-code/${TL1919_COMMIT}/install/sql/mysql"

PASS=0
FAIL=0

COMPOSE_FILES=(-f "$SCRIPT_DIR/docker-compose.yml")
# tests/coverage.sh sets TESTLINK_COVERAGE_DIR: the containers write coverage there.
if [[ -n "${TESTLINK_COVERAGE_DIR:-}" ]]; then
    COMPOSE_FILES+=(-f "$SCRIPT_DIR/../coverage/docker-compose.yml")
fi
compose() {
    docker compose "${COMPOSE_FILES[@]}" -p testlink-it "$@"
}

cleanup() {
    local rc=$?
    if [[ $rc -ne 0 || $FAIL -ne 0 ]]; then
        echo ""
        echo "--- Logs ---"
        compose logs --no-color --tail=40 mariadb ldap testlink testlink-badtls testlink-migrated 2>&1 | sed 's/^/    /' || true
    fi
    echo ""
    echo "--- Cleanup ---"
    if [[ -z "${KEEP_STACK:-}" ]]; then
        compose down -v --remove-orphans > /dev/null 2>&1 || true
        rm -rf "$WORK"
    fi
}
trap cleanup EXIT

pass() {
    PASS=$((PASS + 1))
    echo "  PASS: $1"
}

fail() {
    FAIL=$((FAIL + 1))
    echo "  FAIL: $1"
}

check() {
    local name="$1"
    shift
    if "$@" > /dev/null 2>&1; then pass "$name"; else fail "$name"; fi
}

random_token() {
    openssl rand -hex 16
}

# HTTP status of a path, without following redirects.
# php -r runs without auto_prepend_file. In the coverage image the checks load
# its collector themselves, so their lines count too.
# shellcheck disable=SC2016  # PHP code, expanded by PHP
COVERAGE_PREPEND='$p = "/usr/local/lib/testlink-coverage/prepend.php"; if (is_file($p)) { require $p; }'

status_of() {
    curl -s --max-time 30 -o /dev/null -w '%{http_code}' "$@"
}

db_root() {
    compose exec -T mariadb mariadb -uroot -p"$(cat "$WORK/secrets/root")" "$@"
}

wait_healthy() {
    local service="$1" id state
    id="$(compose ps -q "$service")"
    for _i in $(seq 1 120); do
        state="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{end}}' "$id" 2>/dev/null || true)"
        if [[ "$state" == "healthy" ]]; then
            return 0
        fi
        sleep 1
    done
    echo "  $service did not become healthy (state: ${state:-none})"
    return 1
}

echo "=== Integration tests for $IMAGE ==="

# ------------------------------------------------------------------
echo ""
echo "--- Setup ---"
rm -rf "$WORK"
mkdir -p "$WORK/secrets" "$WORK/certs" "$WORK/ldap" "$WORK/conf-badtls.d"
cp "$SCRIPT_DIR"/fixtures/conf.d/*.php "$SCRIPT_DIR"/fixtures/conf-badtls.d/*.php "$WORK/conf-badtls.d/"
for name in root db admin; do
    random_token > "$WORK/secrets/$name"
done
chmod 644 "$WORK"/secrets/*
TEST_LDAP_ADMIN_SECRET="$(random_token)"
TEST_LDAP_READONLY_SECRET="$(random_token)"
export TEST_LDAP_ADMIN_SECRET TEST_LDAP_READONLY_SECRET
# A stack left by an earlier run would keep its old credentials.
compose down -v --remove-orphans > /dev/null 2>&1 || true
DAVE_SECRET="$(random_token)"
ERIN_SECRET="$(random_token)"
sed -e "s/@DAVE_SECRET@/${DAVE_SECRET}/" -e "s/@ERIN_SECRET@/${ERIN_SECRET}/" \
    "$SCRIPT_DIR/fixtures/ldap-users.ldif.in" > "$WORK/ldap/10-users.ldif"

# A test CA and an LDAP certificate for ldap.test only.
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=TestLink IT CA" \
    -keyout "$WORK/certs/ca.key" -out "$WORK/certs/ca.crt" 2> /dev/null
openssl req -newkey rsa:2048 -nodes -subj "/CN=ldap.test" \
    -keyout "$WORK/certs/ldap.key" -out "$WORK/certs/ldap.csr" 2> /dev/null
printf 'subjectAltName=DNS:ldap.test\n' > "$WORK/certs/ext.cnf"
openssl x509 -req -in "$WORK/certs/ldap.csr" -CA "$WORK/certs/ca.crt" -CAkey "$WORK/certs/ca.key" \
    -CAcreateserial -days 2 -extfile "$WORK/certs/ext.cnf" -out "$WORK/certs/ldap.crt" 2> /dev/null
chmod 644 "$WORK"/certs/*

compose up -d --quiet-pull mariadb ldap mailpit
wait_healthy mariadb
wait_healthy ldap

# Schema of the main instance, then the test accounts: admin logs in locally,
# carol is a local user for the mail test.
compose run --rm --no-deps -T testlink testlink-db install
TL_DEVKEY="$(random_token)"
db_root testlink <<SQL
UPDATE users SET auth_method = 'DB', email = 'admin@example.org', script_key = '${TL_DEVKEY}' WHERE login = 'admin';
INSERT INTO users (login, password, role_id, email, first, last, locale, active, cookie_string, auth_method)
VALUES ('carol', '', 7, 'carol@example.org', 'Carol', 'Example', 'en_GB', 1, '$(random_token)', 'DB');
SQL

# The migration database: the 1.9.19 schema as upstream shipped it, with a
# project, then the upgrade of the image. Its admin keeps the MD5 password
# "admin" of 1.9.19, as old accounts do.
db_root -e "CREATE DATABASE testlink119; GRANT ALL ON testlink119.* TO 'testlink'@'%';"
for file in testlink_create_tables.sql testlink_create_default_data.sql; do
    curl -fsSL "$TL1919_SQL_URL/$file" | sed 's#/\*prefix\*/##g' | db_root testlink119
done
PROJECT_KEY="$(random_token)$(random_token)"
# A real 1.9.19 database got its version row years ago. TestLink orders the
# versions by upgrade_ts alone, so a row from the same second as the upgrade
# would make the schema look old.
db_root testlink119 <<SQL
UPDATE db_version SET upgrade_ts = '2019-01-01 00:00:00';
UPDATE users SET auth_method = 'DB', script_key = '${TL_DEVKEY}' WHERE login = 'admin';
INSERT INTO nodes_hierarchy (id, name, parent_id, node_type_id, node_order) VALUES (9001, 'Migrated Project', NULL, 1, 1);
INSERT INTO testprojects (id, notes, prefix, options, api_key) VALUES (9001, 'created on 1.9.19', 'MIG',
  'O:8:"stdClass":4:{s:19:"requirementsEnabled";i:0;s:19:"testPriorityEnabled";i:1;s:17:"automationEnabled";i:1;s:16:"inventoryEnabled";i:0;}',
  '${PROJECT_KEY}');
SQL
MIGRATION_BEFORE="$(compose run --rm --no-deps -T testlink-migrated testlink-db status)"
MIGRATION_OUTPUT="$(compose run --rm --no-deps -T testlink-migrated testlink-db upgrade)"
MIGRATION_AGAIN="$(compose run --rm --no-deps -T testlink-migrated testlink-db upgrade)"

compose up -d --quiet-pull testlink testlink-badtls testlink-migrated
wait_healthy testlink
wait_healthy testlink-badtls
wait_healthy testlink-migrated
APP="$(compose ps -q testlink)"

# ------------------------------------------------------------------
echo ""
echo "--- Image ---"
# Contract: Apache runs as www-data on port 8080, never as root
check "Apache runs as www-data" test "$(docker exec "$APP" id -un)" = "www-data"
check "no process runs as root" bash -c "users=\$(docker top '$APP' -o pid,user) && ! tail -n +2 <<< \"\$users\" | grep -qw root"
check "the image listens on 8080" bash -c "docker image inspect '$IMAGE' -f '{{json .Config.ExposedPorts}}' | grep -q '8080/tcp'"
# Contract: The code is read-only for the web server
check "the code is not writable by the web server" docker exec "$APP" sh -c '! touch /var/www/html/probe.php 2>/dev/null'
# Contract: No installer in the web root
check "no installer in the web root" docker exec "$APP" sh -c '! test -e /var/www/html/install'
check "PHP 8.5 with mysqli, ldap and gd" docker exec "$APP" php -r \
    'exit(PHP_MAJOR_VERSION . "." . PHP_MINOR_VERSION === "8.5" && extension_loaded("mysqli") && extension_loaded("ldap") && extension_loaded("gd") ? 0 : 1);'
check "no compiler in the image" docker exec "$APP" sh -c '! command -v gcc && ! command -v cc && ! command -v make'
check "healthcheck reports healthy" test "$(docker inspect -f '{{.State.Health.Status}}' "$APP")" = "healthy"

# ------------------------------------------------------------------
echo ""
echo "--- Schema tool ---"
# Contract: `testlink-db` installs the schema and upgrades it from 1.9.19
check "install created DB 1.9.20" test "$(docker exec "$APP" testlink-db status)" = "DB 1.9.20"
check "install refuses a non-empty database" bash -c "out=\$(docker exec '$APP' testlink-db install 2>&1); [[ \$? -eq 1 ]] && grep -q 'is not empty, use upgrade' <<< \"\$out\""
check "migration started at DB 1.9.19" test "$MIGRATION_BEFORE" = "DB 1.9.19"
check "upgrade reports DB 1.9.20" grep -q "upgraded to DB 1.9.20" <<< "$MIGRATION_OUTPUT"
check "a second upgrade changes nothing" grep -q "already at DB 1.9.20" <<< "$MIGRATION_AGAIN"
check "a wrong database password fails clearly" bash -c \
    "docker exec -e TESTLINK_DB_PASSWORD_FILE= -e TESTLINK_DB_PASSWORD=wrong -e TESTLINK_DB_WAIT=1 '$APP' testlink-db status 2>&1 | grep -q 'not reachable'"
check "an unreadable secret file fails clearly" bash -c \
    "docker exec -e TESTLINK_DB_PASSWORD_FILE=/run/secrets/missing '$APP' testlink-db status 2>&1 | grep -q 'cannot read /run/secrets/missing'"

# A scratch database for the failure cases of install and status.
db_root -e "CREATE DATABASE tlscratch; GRANT ALL ON tlscratch.* TO 'testlink'@'%';"
scratch() { docker exec -e TESTLINK_DB_NAME=tlscratch "$@"; }
# A bad admin password fails with exit 1 and leaves the database empty.
docker exec -u 0 "$APP" sh -c 'printf "0123456789abcd\000x" > /tmp/nul-secret'
for case in "TESTLINK_ADMIN_PASSWORD=short|at least 12" "TESTLINK_ADMIN_PASSWORD_FILE=/tmp/nul-secret|not usable" \
    "TESTLINK_ADMIN_PASSWORD_FILE=/run/secrets/missing|cannot read"; do
    setting=${case%%|*}
    rc=0
    out=$(scratch -e TESTLINK_ADMIN_PASSWORD_FILE= -e "$setting" "$APP" testlink-db install 2>&1) || rc=$?
    check "install refuses $setting" bash -c '[[ $1 -eq 1 ]] && grep -q "$2" <<< "$3"' _ "$rc" "${case#*|}" "$out"
    check "the database stays empty after $setting" test "$(scratch "$APP" testlink-db status)" = "empty"
done
check "upgrade refuses an empty database" bash -c \
    "out=\$(docker exec -e TESTLINK_DB_NAME=tlscratch '$APP' testlink-db upgrade 2>&1); [[ \$? -eq 1 ]] && grep -q 'is empty, use install' <<< \"\$out\""
check "a bad table prefix is refused" bash -c \
    "docker exec -e TESTLINK_DB_TABLE_PREFIX='x;drop' '$APP' testlink-db status 2>&1 | grep -q 'letters, digits and _ only'"
check "an unknown command prints the usage" bash -c \
    "out=\$(docker exec '$APP' testlink-db bogus 2>&1); [[ \$? -eq 2 ]] && grep -q 'usage: testlink-db' <<< \"\$out\""
# The default data fails after the tables exist: install must leave no table behind.
docker exec "$APP" sh -c 'mkdir -p /tmp/sql/mysql && cp /usr/share/testlink/sql/mysql/testlink_create_tables.sql /tmp/sql/mysql/ &&
    echo "INSERT INTO no_such_table VALUES (1);" > /tmp/sql/mysql/testlink_create_default_data.sql'
SCRATCH_INSTALL="$(scratch -e TESTLINK_SQL_DIR=/tmp/sql "$APP" testlink-db install 2>&1 || true)"
check "a failed install reports it" grep -q "install failed, the database is empty again" <<< "$SCRATCH_INSTALL"
check "a failed install leaves an empty database" test "$(scratch "$APP" testlink-db status)" = "empty"
check "install works after a failed install" bash -c "docker exec -e TESTLINK_DB_NAME=tlscratch '$APP' testlink-db install | grep -q 'installed DB 1.9.20'"
# Two containers install at the same time: both succeed, one schema.
db_root -e "DROP DATABASE tlscratch; CREATE DATABASE tlscratch;"
scratch "$APP" testlink-db install > "$WORK/install-a.log" 2>&1 & first=$!
scratch "$APP" testlink-db install > "$WORK/install-b.log" 2>&1 & second=$!
rc_a=0; wait "$first" || rc_a=$?
rc_b=0; wait "$second" || rc_b=$?
check "two installs at the same time both succeed" test "$rc_a$rc_b" = "00"
check "one of them reports the other install" grep -q "by another run" "$WORK/install-a.log" "$WORK/install-b.log"
db_root -e "DROP DATABASE tlscratch; CREATE DATABASE tlscratch; CREATE TABLE tlscratch.other (id INT);"
check "a database of another application reports unknown" test "$(scratch "$APP" testlink-db status)" = "unknown"
check "install names the manual cleanup for a database of another application" bash -c \
    "docker exec -e TESTLINK_DB_NAME=tlscratch '$APP' testlink-db install 2>&1 | grep -q 'Drop all its tables by hand'"
check "upgrade refuses a database of another application" bash -c \
    "docker exec -e TESTLINK_DB_NAME=tlscratch '$APP' testlink-db upgrade 2>&1 | grep -q 'cannot upgrade from unknown'"

# ------------------------------------------------------------------
echo ""
echo "--- Web server security ---"
# Contract: Code, configuration, logs and uploads are never served
for path in /install/ /docs/ /vendor/autoload.php /config_db.inc.php /custom_config.inc.php \
    /config.inc.php /logs/ /upload_area/ /cfg/const.inc.php /custom/ /locale/en_GB/strings.txt \
    /lib/functions/common.php /gui/templates_c/ /composer.json /CHANGELOG /LICENSE /README.md \
    /.htaccess /cfg/.htaccess /third_party/ckeditor/samples/ /lib/api/xmlrpc/v1/sample_clients/; do
    code="$(status_of "$BASE_URL$path")"
    if [[ "$code" == "403" || "$code" == "404" ]]; then pass "$path is not served ($code)"; else fail "$path is served ($code)"; fi
done
check "REST API v3 answers through the rewrite" bash -c "curl -s '$BASE_URL/lib/api/rest/v3/whoAmI' | grep -q 'missing authentication key'"
for version in v1 v2; do
    check "REST API $version is not served" test "$(status_of "$BASE_URL/lib/api/rest/$version/whoAmI")" = "403"
done
check "CKEditor config stays reachable" test "$(status_of "$BASE_URL/cfg/tl_ckeditor_config.js")" = "200"
check "no directory listing" bash -c "body=\$(curl -s -w '%{http_code}' '$BASE_URL/gui/themes/') && [[ \$body =~ (403|404)\$ ]] && ! grep -qi 'Index of' <<< \"\$body\""
check "TRACE is disabled" test "$(status_of -X TRACE "$BASE_URL/login.php")" = "405"
HEADERS="$(curl -sI "$BASE_URL/login.php")"
# Contract: Security headers on every response
for header in "X-Content-Type-Options: nosniff" "X-Frame-Options: SAMEORIGIN" "Referrer-Policy: same-origin"; do
    check "header $header" grep -qi "^$header" <<< "$HEADERS"
done
DENIED_HEADERS="$(curl -sI --max-time 30 "$BASE_URL/config_db.inc.php")"
check "security headers on a denied response" bash -c \
    'grep -qi "^X-Content-Type-Options: nosniff" <<< "$1" && grep -qi "^X-Frame-Options: SAMEORIGIN" <<< "$1"' _ "$DENIED_HEADERS"
# From loopback, a trusted proxy by default. The image has no curl, PHP asks.
# shellcheck disable=SC2016  # PHP code, expanded by PHP
TLS_COOKIE="$(docker exec "$APP" php -r '
    $context = stream_context_create(["http" => ["header" => "X-Forwarded-Proto: https", "timeout" => 30]]);
    file_get_contents("http://127.0.0.1:8080/login.php", false, $context);
    echo implode("\n", $http_response_header);' | grep -i '^Set-Cookie: PHPSESSID' || true)"
check "the session cookie is Secure behind a TLS proxy" bash -c '[[ -n $1 ]] && grep -qi "; secure" <<< "$1"' _ "$TLS_COOKIE"
PLAIN_COOKIE="$(grep -i '^Set-Cookie: PHPSESSID' <<< "$HEADERS" || true)"
check "the session cookie is not Secure over plain HTTP" bash -c '[[ -n $1 ]] && ! grep -qi "; secure" <<< "$1"' _ "$PLAIN_COOKIE"
check "an empty TESTLINK_DB_PORT means the default port" test \
    "$(docker exec -e TESTLINK_DB_PORT= "$APP" php -r "$COVERAGE_PREPEND"'require "/var/www/html/config_db.inc.php"; echo DB_HOST;')" = "mariadb"
check "no X-Powered-By header" bash -c '! grep -qi "^X-Powered-By" <<< "$1"' _ "$HEADERS"
check "Server header without version" grep -qx $'Server: Apache\r' <<< "$HEADERS"
check "session cookie is HttpOnly and SameSite" bash -c \
    'grep -i "^Set-Cookie: PHPSESSID" <<< "$1" | grep -i HttpOnly | grep -qi SameSite=Lax' _ "$HEADERS"
check "no PHP error text in the login page" bash -c "body=\$(curl -sf '$BASE_URL/login.php') && grep -q tl_login <<< \"\$body\" && ! grep -Eqi 'Warning:|Fatal error|Deprecated:|Notice:' <<< \"\$body\""

# Contract: `X-Forwarded-*` headers count only from trusted proxies
proxy() {
    # shellcheck disable=SC2016  # PHP code, expanded by PHP
    docker exec "$APP" php -r "$COVERAGE_PREPEND"'
        parse_str($argv[1], $_SERVER);
        if (isset($argv[2])) { putenv("TESTLINK_TRUSTED_PROXIES=" . $argv[2]); }
        require "/usr/local/lib/testlink/proxy.php";
        echo $_SERVER["HTTP_X_FORWARDED_HOST"] ?? "-", "|", $_SERVER["HTTP_X_FORWARDED_PROTO"] ?? "-", "|",
             $_SERVER["HTTPS"] ?? "-", "|", $_SERVER["REMOTE_ADDR"], "|", $_SERVER["SERVER_PORT"] ?? "-";' "$@"
}
check "proxy headers from a trusted proxy apply" test \
    "$(proxy 'REMOTE_ADDR=10.0.0.5&HTTP_X_FORWARDED_HOST=tl.example.org:443&HTTP_X_FORWARDED_PROTO=https&HTTP_X_FORWARDED_PORT=443&HTTP_X_FORWARDED_FOR=203.0.113.7&SERVER_PORT=8080' '10.0.0.0/8')" \
    = "tl.example.org:443|https|on|203.0.113.7|443"
check "proxy headers from a client are dropped" test \
    "$(proxy 'REMOTE_ADDR=203.0.113.9&HTTP_X_FORWARDED_HOST=evil.example&HTTP_X_FORWARDED_PROTO=https&HTTP_X_FORWARDED_FOR=10.0.0.1&SERVER_PORT=8080')" \
    = "-|-|-|203.0.113.9|8080"
check "a forged host from a trusted proxy is dropped" test \
    "$(proxy 'REMOTE_ADDR=10.0.0.5&HTTP_X_FORWARDED_HOST=evil.example%2F%22%3E%3Cscript%3E&HTTP_X_FORWARDED_PROTO=javascript&SERVER_PORT=8080' '10.0.0.0/8')" \
    = "-|-|-|10.0.0.5|8080"
check "the client is the last untrusted address" test \
    "$(proxy 'REMOTE_ADDR=10.0.0.5&HTTP_X_FORWARDED_FOR=198.51.100.1, 203.0.113.7, 10.0.0.9&SERVER_PORT=8080' '10.0.0.0/8')" \
    = "-|-|-|203.0.113.7|8080"
check "a proxy outside TESTLINK_TRUSTED_PROXIES is not trusted" test \
    "$(proxy 'REMOTE_ADDR=10.0.0.5&HTTP_X_FORWARDED_PROTO=https&SERVER_PORT=8080' '192.0.2.0/24')" \
    = "-|-|-|10.0.0.5|8080"
check "by default a private network is not trusted" test \
    "$(proxy 'REMOTE_ADDR=172.17.0.1&HTTP_X_FORWARDED_HOST=evil.example&SERVER_PORT=8080')" \
    = "-|-|-|172.17.0.1|8080"
check "by default loopback is trusted" test \
    "$(proxy 'REMOTE_ADDR=127.0.0.1&HTTP_X_FORWARDED_HOST=tl.example.org&SERVER_PORT=8080')" \
    = "tl.example.org|-|-|127.0.0.1|8080"
check "a malformed CIDR trusts nobody" test \
    "$(proxy 'REMOTE_ADDR=203.0.113.9&HTTP_X_FORWARDED_HOST=evil.example&SERVER_PORT=8080' '10.0.0.0/,10.0.0.0/x,10.0.0.0/33' 2>/dev/null)" \
    = "-|-|-|203.0.113.9|8080"
check "a CIDR prefix inside a byte matches" test \
    "$(proxy 'REMOTE_ADDR=172.20.0.1&HTTP_X_FORWARDED_HOST=tl.example.org&SERVER_PORT=8080' '172.16.0.0/12')" \
    = "tl.example.org|-|-|172.20.0.1|8080"
check "an address just outside the CIDR is not trusted" test \
    "$(proxy 'REMOTE_ADDR=172.32.0.1&HTTP_X_FORWARDED_HOST=tl.example.org&SERVER_PORT=8080' '172.16.0.0/12')" \
    = "-|-|-|172.32.0.1|8080"
check "a bracketed IPv6 forwarded host applies" test \
    "$(proxy 'REMOTE_ADDR=10.0.0.5&HTTP_X_FORWARDED_HOST=[2001:db8::10]:8443&SERVER_PORT=8080' '10.0.0.0/8')" \
    = "[2001:db8::10]:8443|-|-|10.0.0.5|8080"

# ------------------------------------------------------------------
echo ""
echo "--- Application ---"
export BASE_URL TL_DEVKEY DAVE_SECRET ERIN_SECRET
export BADTLS_URL="http://127.0.0.1:${TESTLINK_BADTLS_PORT}"
export MIGRATED_URL="http://127.0.0.1:${TESTLINK_MIGRATED_PORT}"
export MAILPIT_URL="http://127.0.0.1:${MAILPIT_PORT}"
ADMIN_SECRET="$(cat "$WORK/secrets/admin")"
export ADMIN_SECRET
if python3 "$SCRIPT_DIR/functional.py"; then
    pass "functional tests"
else
    fail "functional tests"
fi

# Contract: Uploads are stored outside the web root
check "attachments land in /var/testlink/upload_area" bash -c \
    "docker exec '$APP' find /var/testlink/upload_area -type f | grep -q ."
check "no uploaded file in the web root" bash -c \
    "files=\$(docker exec '$APP' find /var/www/html ! -user root) && [[ -z \$files ]]"

# The project of the functional tests, through the REST API v3.
check "REST API v3 lists projects with a key" bash -c "curl -s -H 'Apikey: $TL_DEVKEY' '$BASE_URL/lib/api/rest/v3/testprojects' | grep -q '\"notes\":\"integration test\"'"
check "REST API v3 refuses a wrong key" bash -c "curl -s -H 'Apikey: wrong' '$BASE_URL/lib/api/rest/v3/testprojects' | grep -q 'Authentication Error'"

echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
[[ $FAIL -eq 0 ]]
