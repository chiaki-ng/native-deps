#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ./common.sh

[ $# -eq 1 ] || die "usage: build-tools.sh <dist-dir>"
mkdir -p "$1"
DISTDIR=$(cd "$1" && pwd)
HOST_ARCH=$(uname -m)
WORK="$ROOT/out/tools-$HOST_ARCH"
STAGE="$WORK/stage"
rm -rf "$STAGE" "$WORK/build"
mkdir -p "$STAGE/bin" "$WORK/srcs" "$WORK/build"
need meson
need ninja

names=""
for name in $(all_dep_names); do
  [ "$(dep_get "$name" 'has("host_tool")')" = true ] || continue
  names="$names $name"
  log "building the $name host tool for $HOST_ARCH"
  source=$(fetch_source "$name" "$WORK/srcs")
  srcdir=$(extract "$source" "$WORK/build/$name")
  apply_patches "$name" "$srcdir"
  [ "$(dep_get "$name" '.kind')" = meson ] || die "deps/$name/$PLATFORM.toml: host_tool needs kind meson"
  opts=$(dep_get "$name" '.host_tool.meson_options // {} | to_entries[] | "-D\(.key)=\(.value)"')
  env -u CC -u CXX -u CFLAGS -u CXXFLAGS -u LDFLAGS -u PKG_CONFIG_PATH -u PKG_CONFIG_LIBDIR \
    meson setup "$srcdir/host-build" "$srcdir" --buildtype=release --wrap-mode=nodownload $opts
  meson compile -C "$srcdir/host-build" -j "$(njobs)"
  for bin in $(dep_get "$name" '(.host_tool.binaries // [])[]'); do
    install -m 755 "$(find "$srcdir/host-build" -type f -name "$bin" -perm -u+x | head -1)" "$STAGE/bin/$bin"
  done
  jq -n --arg name "$name" --argjson pin "$(dep_json "$name")" --arg arch "$HOST_ARCH" \
    --arg cc "$(cc -dumpfullversion 2>/dev/null || true)" --arg meson "$(meson --version)" \
    '{name: $name, version: $pin.version, repo: ($pin.repo // null), commit: ($pin.commit // null),
      sha256: ($pin.sha256 // null), binaries: ($pin.host_tool.binaries // []),
      host_arch: $arch, toolchain: "host gcc \($cc) meson \($meson)"}' >"$STAGE/$name.BUILD-INFO"
done
[ -n "$names" ] || die "no dep in config/$PLATFORM.toml has a host_tool table"

(cd "$STAGE" && find bin -type f -print0 | sort -z | xargs -0 sha256sum >SHA256SUMS)
tarball="$DISTDIR/tools-$HOST_ARCH.tar.gz"
tar -C "$STAGE" -czf "$tarball" .
printf '%s  %s\n' "$(hash_file "$tarball")" "$(basename "$tarball")" >"$tarball.sha256"
log "packaged$names into $(basename "$tarball")"
