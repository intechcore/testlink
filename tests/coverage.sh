#!/usr/bin/env bash
# Measures the line coverage of the PHP code of the image: testlink-db,
# proxy.php and the configuration files in rootfs/. Builds the coverage image
# on top of the tested image, runs the integration tests against it, then
# merges the pcov dumps of all containers and processes.
#
#   tests/coverage.sh <image> <output directory>
#
# The output directory gets coverage.xml, in the SonarQube generic format with
# repository paths. A failed test fails the script, the report is still written.
set -euo pipefail

IMAGE=${1:?usage: tests/coverage.sh <image> <output directory>}
OUT=${2:?usage: tests/coverage.sh <image> <output directory>}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
COVERAGE_IMAGE="${IMAGE}-coverage"

mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
DUMPS="$OUT/dumps"
mkdir -p "$DUMPS"
# www-data and root write the dumps from the containers.
chmod 777 "$DUMPS"

# shellcheck disable=SC2329 # invoked by the trap
cleanup() {
    docker run --rm --user 0 -v "$DUMPS:/coverage" --entrypoint sh "$COVERAGE_IMAGE" -c 'rm -f /coverage/*' || true
    rmdir "$DUMPS" 2> /dev/null || true
}
trap cleanup EXIT

# The last FROM of the Dockerfile is the runtime base of the image.
base=$(awk '$1 == "FROM" { base = $2 } END { print base }' "$ROOT/Dockerfile")
docker build -q -t "$COVERAGE_IMAGE" --build-arg IMAGE="$IMAGE" --build-arg BASE="$base" "$ROOT/tests/coverage" > /dev/null

rc=0
TESTLINK_COVERAGE_DIR="$DUMPS" "$ROOT/tests/integration/test-integration.sh" "$COVERAGE_IMAGE" || rc=$?

echo ""
echo "--- Coverage ---"
docker run --rm -v "$DUMPS:/coverage:ro" -v "$ROOT/tests/coverage/merge.php:/merge.php:ro" \
    --entrypoint php "$COVERAGE_IMAGE" -d auto_prepend_file= -d pcov.enabled=0 /merge.php > "$OUT/coverage.xml"
echo "Report: $OUT/coverage.xml"
exit "$rc"
