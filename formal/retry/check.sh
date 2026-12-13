#!/usr/bin/env bash
set -euo pipefail

jar=$(realpath "${TLA2TOOLS:?공식 v1.7.4 tla2tools.jar 경로를 지정하세요}")
sha=936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88
printf '%s  %s\n' "$sha" "$jar" | sha256sum -c -

cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp Retry.tla Retry.cfg Recovery.cfg WithoutUnique.cfg "$work/"
cd "$work"

check() {
    local config=$1 expected=${2:-} status=0
    echo "=== $config ==="
    java -XX:+UseParallelGC -Xmx128m -cp "$jar" tlc2.TLC -workers 1 \
        -config "$config.cfg" Retry > "$config.log" 2>&1 || status=$?
    cat "$config.log"
    if [[ -z "$expected" ]]; then
        [[ $status == 0 ]] && grep -Fq 'Model checking completed. No error' "$config.log"
    else
        [[ $status == 12 ]] && grep -Fq "Invariant $expected is violated." "$config.log"
    fi
}

check Retry
check Recovery NoRecovery
check WithoutUnique NoDuplicates
