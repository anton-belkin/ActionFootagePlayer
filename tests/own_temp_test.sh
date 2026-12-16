#!/bin/sh
# tools/run_tests.sh gives each test a temporary folder of its own, empty at its start: what one test leaves in TMPDIR
# (the gyroflow plugin's mpv-gyroflow-1-<n>.glsl from a fake) must not change another's outcome, in this run or a
# later one on the same computer (docs/dev/testing.md). Run by tools/run_tests.sh; alone it fails unless TMPDIR is empty.
fail=0
for v in TMPDIR TEMP TMP; do
    eval "d=\${$v:-}"
    if [ -z "$d" ] || [ ! -d "$d" ]; then echo "FAIL $v is not a folder: '$d'"; fail=1; continue; fi
    if [ -n "$(ls -A "$d")" ]; then echo "FAIL $v ($d) is not empty at the test's start"; fail=1; fi
done
[ "${TMPDIR:-}" = "${TEMP:-}" ] && [ "${TMPDIR:-}" = "${TMP:-}" ] || { echo "FAIL TMPDIR, TEMP and TMP differ"; fail=1; }
[ $fail = 0 ] && echo "own temporary folder: ok"
exit $fail
