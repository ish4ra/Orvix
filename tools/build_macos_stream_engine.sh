#!/usr/bin/env bash
# Builds the macOS Free P2P engine for the architecture of this machine.
#
#   tools/build_macos_stream_engine.sh <output directory>
#
# The engine is the upstream stream server at a pinned commit, prepared by
# tools/patch_macos_stream_engine.py, linked statically against libtorrent
# and OpenSSL so that it depends only on macOS itself. The result is
# <output directory>/orvix-stream-server plus BUILD_INFO.txt.
#
# Everything the engine is built from is pinned here, by version and SHA-256:
# the stream server, libtorrent, the Boost headers and OpenSSL. CI caches the
# engine under a hash of this file, so changing any pin rebuilds it.
#
# Nothing comes from Homebrew. On Intel Macs Homebrew has no bottles for
# these formulae, so `brew install boost openssl@3 cmake pkg-config` built
# eight of them from source (cmake, boost, icu4c, openssl and more) and took
# about 55 of the 90 minutes the CI job may run. libtorrent 2.0 needs only
# Boost's headers, and OpenSSL is built here for the target architecture and
# the oldest supported macOS. cmake and pkg-config come from the machine.
#
# A universal engine is made by building on an Apple Silicon and an Intel
# machine and joining the two with lipo (tools/bundle_macos_stream_engine.sh).
set -euo pipefail

if [ $# -ne 1 ]; then
  echo "usage: $0 <output directory>" >&2
  exit 2
fi
out=$1
here=$(cd "$(dirname "$0")" && pwd)
work=${ORVIX_ENGINE_WORK:-${RUNNER_TEMP:-/tmp}/orvix-stream-engine}
arch=$(uname -m)

STREAM_SERVER_REPO=https://github.com/stremio-native/stream-server.git
STREAM_SERVER_TAG=v0.1.8
STREAM_SERVER_COMMIT=4f29c489ee38820f80166267ebc71538bf50e63d
LIBTORRENT_VERSION=2.0.11
LIBTORRENT_SHA256=f0db58580f4f29ade6cc40fa4ba80e2c9a70c90265cd77332d3cdec37ecf1e6d
# Oldest macOS the engine is built to run on.
export MACOSX_DEPLOYMENT_TARGET=11.0

BOOST_VERSION=1.92.0
BOOST_SHA256=ea7b982002cc9dfbe59b0b217b206f470dc75f3de0bb2973d844118934d82411
OPENSSL_VERSION=3.5.10
OPENSSL_SHA256=809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03

case "$arch" in
  arm64) openssl_target=darwin64-arm64-cc ;;
  x86_64) openssl_target=darwin64-x86_64-cc ;;
  *) echo "unsupported architecture: $arch" >&2; exit 1 ;;
esac
jobs=$(sysctl -n hw.ncpu 2>/dev/null || echo 4)

# verify_sha256 <file> <expected sha256>: fails, and deletes the file, unless
# its SHA-256 is exactly the expected one. Nothing is unpacked before this.
verify_sha256() {
  local file=$1 expected=$2 actual
  actual=$(shasum -a 256 "$file" | awk '{print $1}')
  if [ "$actual" != "$expected" ]; then
    echo "SHA-256 mismatch for $(basename "$file"): expected $expected, got $actual." >&2
    rm -f "$file"
    return 1
  fi
  echo "$(basename "$file"): SHA-256 verified."
}

# fetch_verified <url> <file> <expected sha256>
fetch_verified() {
  curl -fL --retry 3 --retry-delay 5 -o "$2" "$1"
  verify_sha256 "$2" "$3"
}

for tool in cmake pkg-config cargo clang perl; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "$tool is required to build the engine and was not found." >&2
    exit 1
  }
done
echo "cmake: $(cmake --version | head -n 1)"

rm -rf "$work"
mkdir -p "$work" "$out"

# Boost, headers only. libtorrent 2.0 uses no compiled Boost library.
boost="$work/boost"
fetch_verified \
  "https://github.com/boostorg/boost/releases/download/boost-$BOOST_VERSION/boost-$BOOST_VERSION-b2-nodocs.tar.xz" \
  "$work/boost.tar.xz" "$BOOST_SHA256"
mkdir -p "$boost/include"
tar -xJf "$work/boost.tar.xz" -C "$boost/include" --strip-components=1 "boost-$BOOST_VERSION/boost"
test -f "$boost/include/boost/version.hpp"
rm -f "$work/boost.tar.xz"

# OpenSSL, static only, for this architecture and the oldest supported macOS.
# With no shared libraries to choose from, neither libtorrent nor Rust can
# link against a .dylib that a Mac without the build tools would lack.
ssl="$work/openssl"
fetch_verified \
  "https://github.com/openssl/openssl/releases/download/openssl-$OPENSSL_VERSION/openssl-$OPENSSL_VERSION.tar.gz" \
  "$work/openssl.tar.gz" "$OPENSSL_SHA256"
mkdir -p "$work/openssl-src"
tar -xzf "$work/openssl.tar.gz" -C "$work/openssl-src" --strip-components=1
(
  cd "$work/openssl-src"
  perl ./Configure "$openssl_target" no-shared no-tests no-docs \
    --prefix="$ssl" --openssldir="$ssl/ssl" --libdir=lib
  make -j"$jobs" build_libs
  make install_dev
)
test -f "$ssl/lib/libssl.a" -a -f "$ssl/lib/libcrypto.a"
if ls "$ssl"/lib/*.dylib >/dev/null 2>&1; then
  echo "OpenSSL was built with shared libraries; the engine must link statically." >&2
  exit 1
fi

# libtorrent, static.
tarball="$work/libtorrent.tar.gz"
curl -fL --retry 3 -o "$tarball" \
  "https://github.com/arvidn/libtorrent/releases/download/v$LIBTORRENT_VERSION/libtorrent-rasterbar-$LIBTORRENT_VERSION.tar.gz"
echo "$LIBTORRENT_SHA256  $tarball" | shasum -a 256 -c -
mkdir -p "$work/libtorrent-src"
tar -xzf "$tarball" -C "$work/libtorrent-src" --strip-components=1
libtorrent="$work/libtorrent"
cmake -S "$work/libtorrent-src" -B "$work/libtorrent-build" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$libtorrent" \
  -DCMAKE_OSX_ARCHITECTURES="$arch" \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
  -DBUILD_SHARED_LIBS=OFF \
  -Dpython-bindings=OFF -Dexamples=OFF -Dtests=OFF -Dtools=OFF \
  -Dencryption=ON \
  -DOPENSSL_ROOT_DIR="$ssl" -DOPENSSL_USE_STATIC_LIBS=ON \
  -DCMAKE_PREFIX_PATH="$ssl" \
  -DCMAKE_POLICY_DEFAULT_CMP0167=OLD \
  -DBOOST_ROOT="$boost" -DBoost_INCLUDE_DIR="$boost/include" \
  -DBoost_NO_SYSTEM_PATHS=ON -DBoost_NO_BOOST_CMAKE=ON
cmake --build "$work/libtorrent-build" --config Release --parallel "$jobs"
cmake --install "$work/libtorrent-build" --config Release
test -f "$libtorrent/lib/pkgconfig/libtorrent-rasterbar.pc"

# The stream server, at the pinned commit.
git clone --depth 1 --branch "$STREAM_SERVER_TAG" "$STREAM_SERVER_REPO" "$work/stream-server"
actual=$(git -C "$work/stream-server" rev-parse HEAD)
if [ "$actual" != "$STREAM_SERVER_COMMIT" ]; then
  echo "stream server $STREAM_SERVER_TAG is at $actual, expected $STREAM_SERVER_COMMIT." >&2
  exit 1
fi
python3 "$here/patch_macos_stream_engine.py" "$work/stream-server"

export PKG_CONFIG_PATH="$libtorrent/lib/pkgconfig:$ssl/lib/pkgconfig"
export LIBTORRENT_RASTERBAR_STATIC=1
export OPENSSL_STATIC=1 OPENSSL_DIR="$ssl"
export CXXFLAGS="-I$boost/include -I$ssl/include ${CXXFLAGS:-}"
export CPPFLAGS="-I$boost/include -I$ssl/include ${CPPFLAGS:-}"
export CPLUS_INCLUDE_PATH="$boost/include:$ssl/include:${CPLUS_INCLUDE_PATH:-}"
export LDFLAGS="-L$libtorrent/lib -L$ssl/lib ${LDFLAGS:-}"
if [ "$arch" = x86_64 ]; then
  # The bundled RAR code asks the compiler which CPU features exist. On Intel
  # that needs clang's runtime library, which Rust's link step leaves out.
  runtime="$(clang -print-resource-dir)/lib/darwin/libclang_rt.osx.a"
  test -f "$runtime" || { echo "clang runtime library not found: $runtime" >&2; exit 1; }
  export RUSTFLAGS="${RUSTFLAGS:-} -C link-arg=$runtime"
fi
(cd "$work/stream-server" && cargo build --release --package server --bin server)

engine="$out/orvix-stream-server"
cp "$work/stream-server/target/release/server" "$engine"
chmod 755 "$engine"

# It must run on a Mac that has nothing but macOS.
if otool -L "$engine" | tail -n +2 | awk '{print $1}' |
  grep -vE '^(/usr/lib/|/System/Library/)' ; then
  echo "The engine depends on the libraries listed above, which are not part of macOS." >&2
  exit 1
fi
built=$(lipo -archs "$engine")
if [ "$built" != "$arch" ]; then
  echo "The engine was built for '$built', expected '$arch'." >&2
  exit 1
fi

{
  echo "stream server: $STREAM_SERVER_TAG ($STREAM_SERVER_COMMIT)"
  echo "libtorrent: $LIBTORRENT_VERSION (static)"
  echo "openssl: $OPENSSL_VERSION (static, sha256 $OPENSSL_SHA256)"
  echo "boost: $BOOST_VERSION (headers only, sha256 $BOOST_SHA256)"
  echo "architecture: $built"
  echo "minimum macOS: $MACOSX_DEPLOYMENT_TARGET"
  echo "built on: $(sw_vers -productName) $(sw_vers -productVersion)"
} > "$out/BUILD_INFO.txt"
cat "$out/BUILD_INFO.txt"
