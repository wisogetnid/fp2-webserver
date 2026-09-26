#!/usr/bin/env bash
# Runs every ci/tests/*.test.sh and reports a summary. No test framework:
# everything else in ci/ is plain POSIX/bash, and a handful of test files
# don't justify a new dependency (see ci/tests/lib/assert.sh).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

total_pass=0
total_fail=0
failed_files=""

for f in *.test.sh; do
	echo "=== $f ==="
	bash "$f"
	status=$?
	if [ "$status" -eq 0 ]; then
		total_pass=$((total_pass + 1))
	else
		total_fail=$((total_fail + 1))
		failed_files="$failed_files $f"
	fi
	echo
done

echo "==================================="
echo "test files: $total_pass passed, $total_fail failed"
if [ "$total_fail" -gt 0 ]; then
	echo "failed:$failed_files"
	exit 1
fi
