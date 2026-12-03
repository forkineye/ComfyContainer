#!/bin/sh
# Tests for scripts/detect-engine.sh — no external runner needed.
# Run from anywhere: sh tests/test_detect-engine.sh
set -eu

REPO_ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$REPO_ROOT/scripts/detect-engine.sh"

TMPDIR="$(mktemp -d)"
trap 'rm -rf "$TMPDIR"' EXIT
BIN="$TMPDIR/bin"
mkdir -p "$BIN"

# Stub engines: empty executables on PATH are enough — the script only checks
# existence via `command -v`.
for engine in podman docker; do
    printf '#!/bin/sh\n' > "$BIN/$engine"
    chmod +x "$BIN/$engine"
done

failures=0

check_exit() { # name expected_code actual_code
    if [ "$2" = "$3" ]; then
        echo "ok   - $1"
    else
        echo "FAIL - $1 (expected exit $2, got $3)"
        failures=$((failures + 1))
    fi
}

check_output() { # name expected actual
    if [ "$2" = "$3" ]; then
        echo "ok   - $1"
    else
        echo "FAIL - $1 (expected [$2], got [$3])"
        failures=$((failures + 1))
    fi
}

run() { # name expected_exit expected_output -- args...
    name="$1"; expected_exit="$2"; expected_output="$3"; shift 3
    out="$(PATH="$BIN" "$SCRIPT" "$@" 2>&1)" && code=0 || code=$?
    check_exit "$name exit" "$expected_exit" "$code"
    check_output "$name output" "$expected_output" "$out"
}

# podman present -> preferred
run "podman present" 0 "podman"
run "podman present --compose" 0 "podman compose" --compose

# remove podman -> docker fallback
rm "$BIN/podman"
run "docker fallback" 0 "docker"
run "docker fallback --compose" 0 "docker compose" --compose

# neither -> error exit 1
rm "$BIN/docker"
run "no engine" 1 "error: no container engine found (install podman, preferred, or docker)"

# unknown arg -> usage exit 2
run "unknown arg" 2 "usage: $SCRIPT [--compose]" --bogus

echo
if [ "$failures" -gt 0 ]; then
    echo "$failures failure(s)"
    exit 1
fi
echo "all detect-engine tests passed"
