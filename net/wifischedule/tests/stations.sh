#!/bin/sh
set -eu
base=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)

stations() {
	ucode -L "$base/tests/fixtures/*.uc" -D "scenario=$1" \
		"$base/net/usr/share/wifischedule/stations.uc" "${2:-}"
}

result=$(stations empty)
test -z "$result"
for failure in enumeration stations interrupted; do
	status=0
	stations "$failure" || status=$?
	test "$status" = 1
done

result=$(stations clients 'aa:00:00:00:00:01')
test "$result" = 'radio1: AA:00:00:00:00:02'
result=$(stations clients 'AA:00:00:00:00:01 aa:00:00:00:00:02')
test -z "$result"
echo 'station enumeration, lookup failures, empty results and exclusions passed'
