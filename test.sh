#!/bin/sh
# Runs the package's tests with coverage: ./test.sh [binx test arguments]
#
# A real MySQL in Docker on 127.0.0.1:26406 (DB_IMAGE picks another
# version, or MariaDB); ./test.sh --all runs them on MySQL 8.0, 8.4 and 9
# and MariaDB 10.6, 10.11, 11.4 and 11.8, one after the other.
set -eu
cd "$(dirname "$0")"

if [ "${1:-}" = "--all" ]; then
  shift
  for image in mysql:8.0 mysql:8.4 mysql:9 mariadb:10.6 mariadb:10.11 mariadb:11.4 mariadb:11.8; do
    echo "== $image"
    DB_IMAGE=$image ./test.sh "$@" || exit 1
  done
  exit 0
fi

image=${DB_IMAGE:-mysql:8.4}
name=binx-queue-mysql-test
docker rm -fv "$name" >/dev/null 2>&1 || true

# The same settings for MySQL's image and MariaDB's.
docker run -d --name "$name" -p 127.0.0.1:26406:3306 \
  -e MYSQL_ROOT_PASSWORD=root -e MYSQL_DATABASE=shop -e MYSQL_USER=binx -e MYSQL_PASSWORD=secret \
  -e MARIADB_ROOT_PASSWORD=root -e MARIADB_DATABASE=shop -e MARIADB_USER=binx -e MARIADB_PASSWORD=secret \
  "$image" >/dev/null

# KEEP=1 leaves the server running afterwards, to run single test files.
if [ -z "${KEEP:-}" ]; then
  trap 'docker rm -fv "$name" >/dev/null 2>&1' EXIT
fi

# Ready when the test user logs in over TCP (the image's first start runs
# a temporary server on a socket only).
i=0
until docker exec "$name" sh -c 'command -v mysql >/dev/null && c=mysql || c=mariadb; $c -h127.0.0.1 -ubinx -psecret -e "select 1" shop >/dev/null 2>&1'; do
  i=$((i + 1)); [ "$i" -gt 240 ] && { docker logs "$name"; exit 1; }
  sleep 0.5
done

binx test --coverage --min 100 --timeout 60 "$@"
