#!/usr/bin/env bash

set -euo pipefail
cd "$(dirname "$0")"
source ./common.sh

[ $# -eq 1 ] || die "usage: stage-runtime.sh <arch>"
ARCH=$1
toolchain_architectures | grep -qx -- "$ARCH" || die "arch must be one of: $(toolchain_architectures | paste -s -d' ' -)"
need jq
[ -n "$TARGET" ] || TARGET=$(primary_target)
target_exists "$TARGET" || die "unknown target '$TARGET' (not in the targets of config/$PLATFORM.toml)"
files=$(config_get '(.config.toolchain.runtime // [])[]')
[ -n "$files" ] || die "config/$PLATFORM.toml: toolchain.runtime lists no runtime libraries"
dep_exists gcc-runtime && die "config/$PLATFORM.toml: a dependency named gcc-runtime would collide with the staged runtime"
toolchain_setup

PREFIX="$ROOT/out/$(pool_slug "$ARCH" "$TARGET")/pool/gcc-runtime"
rm -rf "$PREFIX"
mkdir -p "$PREFIX/bin"
from=$(toolchain_runtime_dir)
owners=""
for f in $files; do
  [ -f "$from/$f" ] || die "$f not found in $from"
  cp "$from/$f" "$PREFIX/bin/$f"
  owners="$owners$(toolchain_runtime_owner "$from/$f")"$'\n'
done

jq -n \
  --arg arch "$ARCH" \
  --arg target "$TARGET" \
  --arg version "$(gcc -dumpfullversion)" \
  --arg toolchain "$(toolchain_id)" \
  --argjson files "$(printf '%s\n' $files | jq -R . | jq -s .)" \
  --argjson packages "$(printf '%s' "$owners" | sed '/^$/d' | sort -u | jq -R . | jq -s .)" \
  '{name: "gcc-runtime", version: $version, sha256: null, repo: null, ref: null, commit: null,
    patches: [], kind: "toolchain", files: $files, packages: $packages,
    arch: $arch, target: $target, deployment_target: "", toolchain: $toolchain}' \
  >"$PREFIX/BUILD-INFO"
log "staged $(printf '%s\n' $files | wc -l | tr -d ' ') runtime libraries from gcc $(gcc -dumpfullversion) into $PREFIX"
