#!/bin/sh
# Builds one target into build/: "core-tests" or "overlay".
set -eu
cd "$(dirname "$0")"

case "${1:-}" in
core-tests)
  mkdir -p build
  swiftc -parse-as-library Core.swift tests/CoreTests.swift -o build/core-tests
  ;;
overlay)
  mkdir -p build
  swiftc Core.swift main.swift -o build/overlay
  ;;
*)
  echo "usage: sh build.sh core-tests|overlay" >&2
  exit 2
  ;;
esac
