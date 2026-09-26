# Escapes arbitrary text for safe use as a sed `s///` REPLACEMENT string.
# Sourced by ci/build-image.sh's "wifi" group and by
# ci/tests/wifi-escape.test.sh - kept in its own file so the test can exercise
# it without pulling in the rest of build-image.sh (network, pmbootstrap,
# secrets).
#
# Three separate substitutions, not one bracket expression (`[\/&]`):
# backslash has no special meaning inside a POSIX bracket expression, so
# `[\/&]` also matches a literal backslash and would double-escape the
# backslashes the first substitution just inserted. Found by testing this
# against a backslash-containing value before trusting it, not by
# inspection - a byte-exact round-trip check is what caught it (see
# ci/tests/wifi-escape.test.sh). `/` uses `|` as this sed's own delimiter so
# the literal `/` being escaped can't be confused with the command's field
# separator.
escape_for_sed_replacement() {
	printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/&/\\\&/g' -e 's|/|\\/|g'
}
