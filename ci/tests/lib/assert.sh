# Minimal assertion helpers shared by ci/tests/*.test.sh. No framework
# dependency on purpose - everything else in ci/ is plain POSIX/bash, and a
# handful of tests don't justify a new tool.
#
# Sourced, not executed. Each test file:
#   . "$(dirname "$0")/lib/assert.sh"
#   assert_eq "$got" "$want" "description"
#   ...
#   assert_report   # prints the summary and exits non-zero if anything failed
_assert_pass=0
_assert_fail=0

assert_eq() {
	got="$1" want="$2" desc="$3"
	if [ "$got" = "$want" ]; then
		echo "  PASS: $desc"
		_assert_pass=$((_assert_pass + 1))
	else
		echo "  FAIL: $desc"
		echo "        got:  [$got]"
		echo "        want: [$want]"
		_assert_fail=$((_assert_fail + 1))
	fi
}

# assert_status <expected-exit-code> <description> -- <command...>
# Runs the command; compares its exit code to the expected one.
assert_status() {
	want="$1" desc="$2"
	shift 2
	if [ "$1" = "--" ]; then shift; fi
	out="${TMPDIR:-/tmp}/assert_status.out.$$"
	got=0
	"$@" >"$out" 2>&1 || got=$?
	if [ "$got" = "$want" ]; then
		echo "  PASS: $desc"
		_assert_pass=$((_assert_pass + 1))
	else
		echo "  FAIL: $desc (exit $got, want $want)"
		sed 's/^/        /' "$out"
		_assert_fail=$((_assert_fail + 1))
	fi
	rm -f "$out"
}

assert_report() {
	echo
	echo "$(basename "$0"): $_assert_pass passed, $_assert_fail failed"
	[ "$_assert_fail" -eq 0 ]
}
