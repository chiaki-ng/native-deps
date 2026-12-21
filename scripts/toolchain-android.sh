#!/usr/bin/env bash

toolchain_architectures() { printf '%s\n' aarch64; }

toolchain_check_config() {
  jq -e '.config.toolchain | (.image | type) == "string" and (.ndk | type) == "string" and (.ndk_archive | type) == "string"
           and (.ndk_sha1 | type) == "string" and (.api | type) == "number"
           and (.packages | type) == "array" and (.packages | all(type == "string"))' \
    "$(_manifest_json)" >/dev/null || die "config/$PLATFORM.toml: [toolchain] needs string image, ndk, ndk_archive and ndk_sha1, a numeric api and a packages list"
}

toolchain_ndk_root() { printf '%s/out/ndk/%s' "$ROOT" "$(config_get '.config.toolchain.ndk')"; }

toolchain_llvm() { printf '%s/toolchains/llvm/prebuilt/linux-x86_64' "$ANDROID_NDK_ROOT"; }

toolchain_id() {
  printf 'ndk %s api %s clang %s cmake %s meson %s' \
    "$(sed -n 's/^Pkg.Revision *= *//p' "$ANDROID_NDK_ROOT/source.properties" 2>/dev/null)" \
    "$(config_get '.config.toolchain.api')" \
    "$("$(toolchain_llvm)/bin/clang" -dumpversion 2>/dev/null)" \
    "$(cmake --version 2>/dev/null | sed -n '1s/^cmake version //p')" "$(meson --version 2>/dev/null)"
}

toolchain_fetch_ndk() {
  local root=$1 archive sha1 zip
  archive=$(config_get '.config.toolchain.ndk_archive')
  sha1=$(config_get '.config.toolchain.ndk_sha1')
  zip="$ROOT/out/ndk/$archive"
  mkdir -p "$ROOT/out/ndk"
  if [ ! -f "$zip" ] || [ "$(sha1sum "$zip" | cut -d' ' -f1)" != "$sha1" ]; then
    log "fetching $archive"
    download "$zip" "https://dl.google.com/android/repository/$archive"
  fi
  [ "$(sha1sum "$zip" | cut -d' ' -f1)" = "$sha1" ] || die "$archive does not match its pinned sha1"
  rm -rf "$root" "$ROOT/out/ndk/unpacked"
  unzip -q "$zip" -d "$ROOT/out/ndk/unpacked"
  mv "$ROOT/out/ndk/unpacked"/android-ndk-* "$root"
  rm -rf "$ROOT/out/ndk/unpacked"
}

toolchain_vulkan_pkgconfig() {
  local directory="$ROOT/out/ndk/pkgconfig" sysroot version
  sysroot="$(toolchain_llvm)/sysroot"
  version=$(sed -n 's/^#define VK_HEADER_VERSION_COMPLETE VK_MAKE_API_VERSION(0, *\([0-9]*\), *\([0-9]*\), VK_HEADER_VERSION)/\1.\2/p' \
    "$sysroot/usr/include/vulkan/vulkan_core.h").$(sed -n 's/^#define VK_HEADER_VERSION \([0-9]*\)$/\1/p' "$sysroot/usr/include/vulkan/vulkan_core.h")
  mkdir -p "$directory"
  printf 'Name: Vulkan-Loader\nDescription: The Android system Vulkan loader\nVersion: %s\nLibs: -lvulkan\n' "$version" \
    >"$directory/vulkan.pc"
  printf '%s' "$directory"
}

toolchain_setup() {
  local tool api
  [ "$(uname -s)" = Linux ] && [ "$(uname -m)" = x86_64 ] \
    || die "android builds cross-compile from Linux x86_64, inside $(config_get '.config.toolchain.image')"
  [ "$ARCH" = aarch64 ] || die "android builds target aarch64 only"
  for tool in make cmake ninja meson pkg-config python3 perl patch git unzip sha1sum gcc; do need "$tool"; done
  ANDROID_NDK_ROOT=$(toolchain_ndk_root)
  [ -f "$ANDROID_NDK_ROOT/source.properties" ] || toolchain_fetch_ndk "$ANDROID_NDK_ROOT"
  export ANDROID_NDK_ROOT
  export PATH="$(toolchain_llvm)/bin:$PATH"
  api=$(config_get '.config.toolchain.api')

  MIN=$api
  SDK_NAME=""
  SDK_PATH="$(toolchain_llvm)/sysroot"
  MIN_FLAG="-D__ANDROID_API__"
  CC="$(toolchain_llvm)/bin/aarch64-linux-android$api-clang"
  CXX="$(toolchain_llvm)/bin/aarch64-linux-android$api-clang++"
  AR="$(toolchain_llvm)/bin/llvm-ar"
  STRIP="$(toolchain_llvm)/bin/llvm-strip"
  export AR STRIP
  MESON_SYSTEM=android
  MESON_CPU_FAMILY=aarch64
  ARCH_FLAGS="-fPIC"
  ARCH_LDFLAGS=""
  HOST_TRIPLE=aarch64-linux-android
  HOST_PKGCONFIG=$(toolchain_vulkan_pkgconfig)
  OPENSSL_TARGET=android-arm64
  OPENSSL_FLAGS="-D__ANDROID_API__=$api"
}

toolchain_cross() { return 0; }

toolchain_cmake_args() {
  printf -- '-G Ninja -DCMAKE_TOOLCHAIN_FILE=%s/build/cmake/android.toolchain.cmake -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-%s -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH' \
    "$ANDROID_NDK_ROOT" "$(config_get '.config.toolchain.api')"
}

toolchain_meson_args() { :; }

toolchain_dep_cppflags() { printf -- '-I%s' "$1"; }

toolchain_dep_ldflags() { printf -- '-L%s' "$1"; }

toolchain_release_notes() {
  local pools=$1
  echo "| Container | \`$(config_get '.config.toolchain.image')\` |"
  echo "| NDK | $(config_get '.config.toolchain.ndk') |"
  echo "| Android API | $(config_get '.config.toolchain.api') |"
  echo "| Toolchain | $(for i in "$pools"/*/BUILD-INFO "$pools"/*/*/BUILD-INFO "$pools"/*/*/*/BUILD-INFO; do [ -f "$i" ] && jq -r '.toolchain' "$i"; done | sort -u | paste -s -d';' - | sed 's/;/<br>/g') |"
}
