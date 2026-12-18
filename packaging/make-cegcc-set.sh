#!/bin/sh
# make-cegcc-set.sh -- build the integrated WinCE toolchain set
# (LLVM clang/LLD + Rust rustc/cargo + w32api) as one
# single-prefix tarball, CeGCC-distribution style: unpack, put
# bin/ on PATH, build C / C++ / Rust for armv5te-unknown-wince.
# Tool names stay plain (clang, clang++, lld, rustc, cargo, ...);
# no compatibility tool aliases are added.
#
# Input : the existing wince-rust bundle (tar.xz or unpacked dir)
#         + a w32api fork checkout (include/*.h, libce/*.def,
#         libce/*.c, README.w32api, NOTICE).
# Output: <out>/wince-toolchain-<version>-x86_64-unknown-linux-gnu/
#         and, unless --no-tarball, a .tar.xz (or .tar.gz) of it
#         plus a .sha256 file.  The input bundle is not modified
#         or deleted.
#
# Layout:
#   bin/            clang clang++ lld ld.lld llvm-* rustc cargo
#                   wince-kit-integrate
#   lib/            librustc_driver-*.so, libssl/libcrypto,
#                   clang/ resource headers, rustlib/<target>/lib
#   sysroot/armv5te-unknown-wince/{include,lib,device,share}
#   sysroot/armv5te-unknown-wince/w32api/{include,lib,def}
#                   w32api headers + import libraries generated
#                   here from w32api's own libce/*.def (name
#                   imports; no generated-SDK material)
#   sysroot/armv5te-unknown-wince-msvc/{include,lib,device,share}
#   share/wince-toolchain/{VERSION,MANIFEST.txt,LICENSES.md,
#                     THIRD-PARTY-LICENSES.md,licenses/,USAGE.md,
#                     samples/,env.sh}
#   share/wince-rust -> wince-toolchain (compat symlink)
#   README.md
#
# The generated SDK is NOT part of the set.  sysroot/.../device/
# holds only the minimal ordinal .def/.lib the crt/libc
# themselves reference; a full generated SDK is integrated
# locally with wince-kit-integrate.  w32api and the generated
# SDK are parallel options and are never mixed in one compile.
#
# Usage:
#   sh make-cegcc-set.sh --bundle PATH --w32api DIR --out DIR
#       [--version X.Y.Z] [--compress xz|gz|none] [--no-tarball]
set -eu

BUNDLE="" W32API="" OUT="" VERSION="" COMPRESS=xz TARBALL=1
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SET="$HERE/cegcc-set"
while [ $# -gt 0 ]; do
  case "$1" in
    --bundle) BUNDLE=$2; shift 2;;
    --w32api) W32API=$2; shift 2;;
    --out) OUT=$2; shift 2;;
    --version) VERSION=$2; shift 2;;
    --compress) COMPRESS=$2; shift 2;;
    --no-tarball) TARBALL=0; shift;;
    *) echo "unknown argument: $1" >&2; exit 2;;
  esac
done
[ -n "$BUNDLE" ] && [ -n "$W32API" ] && [ -n "$OUT" ] || {
  echo "usage: make-cegcc-set.sh --bundle PATH --w32api DIR --out DIR [options]" >&2; exit 2; }
[ -e "$BUNDLE" ] || { echo "bundle not found: $BUNDLE" >&2; exit 1; }
[ -f "$W32API/include/windows.h" ] && [ -f "$W32API/libce/coredll.def" ] || {
  echo "error: $W32API does not look like a w32api checkout" >&2; exit 1; }
for f in USAGE.md LICENSES.md THIRD-PARTY-LICENSES.md w32api-README.txt \
         samples/c-gui/main.c samples/cpp/main.cpp; do
  [ -f "$SET/$f" ] || { echo "error: missing $SET/$f" >&2; exit 1; }
done
mkdir -p "$OUT"
OUT=$(CDPATH= cd -- "$OUT" && pwd)
W32API=$(CDPATH= cd -- "$W32API" && pwd)
WORK=$(mktemp -d "$OUT/.make-cegcc-set.XXXXXX")
trap 'rm -rf "$WORK"' EXIT INT TERM

# --- unpack / locate input bundle -----------------------------------
SRC=""
case "$BUNDLE" in
  *.tar.gz|*.tgz) mkdir -p "$WORK/unpack"; tar --no-same-owner -xzf "$BUNDLE" -C "$WORK/unpack"; SRC=$WORK/unpack;;
  *.tar.xz)       mkdir -p "$WORK/unpack"; tar --no-same-owner -xJf "$BUNDLE" -C "$WORK/unpack"; SRC=$WORK/unpack;;
  *)              SRC=$BUNDLE;;
esac
# Accept the prefix itself or a directory holding one prefix.
if [ ! -x "$SRC/bin/rustc" ]; then
  for cand in "$SRC"/*/; do
    if [ -x "${cand}bin/rustc" ] && [ -x "${cand}bin/clang" ]; then
      SRC=${cand%/}; break
    fi
  done
fi
[ -x "$SRC/bin/rustc" ] && [ -x "$SRC/bin/clang" ] || {
  echo "error: $BUNDLE does not contain a toolchain prefix (bin/rustc + bin/clang)" >&2; exit 1; }
SRC=$(CDPATH= cd -- "$SRC" && pwd)
echo "input bundle: $SRC"
echo "input w32api: $W32API"

RUSTC_VER=$("$SRC/bin/rustc" --version | awk '{print $2}')
CLANG_VER=$("$SRC/bin/clang" --version | head -1)
[ -n "$VERSION" ] || VERSION=$RUSTC_VER
NAME="wince-toolchain-$VERSION-x86_64-unknown-linux-gnu"
PREFIX="$OUT/$NAME"
[ ! -e "$PREFIX" ] || { echo "error: $PREFIX exists; remove it first" >&2; exit 1; }
mkdir -p "$PREFIX"

# --- copy (hardlinks preserved: clang/clang++ etc. stay deduped;
#     every file replaced below is rm'ed first so a hardlinked
#     input directory is never modified in place) -------------------
if command -v rsync >/dev/null 2>&1; then
  rsync -aH "$SRC/" "$PREFIX/"
else
  cp -a "$SRC/." "$PREFIX/"
fi

# --- share/wince-rust -> share/wince-toolchain ----------------------
SHARE="$PREFIX/share/wince-toolchain"
if [ -d "$PREFIX/share/wince-rust" ] && [ ! -e "$SHARE" ]; then
  mv "$PREFIX/share/wince-rust" "$SHARE"
  ln -s wince-toolchain "$PREFIX/share/wince-rust"
fi
mkdir -p "$SHARE/licenses" "$SHARE/samples"

replace() {  # $1 src file, $2 dst file (breaks hardlink first)
  rm -f "$2"
  cp "$1" "$2"
}
replace "$SET/USAGE.md" "$PREFIX/README.md"
replace "$SET/USAGE.md" "$SHARE/USAGE.md"
replace "$SET/LICENSES.md" "$SHARE/LICENSES.md"
replace "$SET/THIRD-PARTY-LICENSES.md" "$SHARE/THIRD-PARTY-LICENSES.md"
cp -r "$SET/samples/." "$SHARE/samples/"

rm -f "$SHARE/env.sh"
cat > "$SHARE/env.sh" <<'EOF'
# Source this file to put the WinCE toolchain on PATH:
#   . /path/to/wince-toolchain-*/share/wince-toolchain/env.sh
# (In zsh, source it the same way.)  Nothing else is required:
# rustc/clang locate their libraries relative to bin/.
_wince_root=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE:-$0}")/../.." && pwd)
export WINCE_TOOLCHAIN="$_wince_root"
export WINCE_SYSROOT="$_wince_root/sysroot/armv5te-unknown-wince"
export WINCE_W32API="$WINCE_SYSROOT/w32api"
case ":$PATH:" in
  *":$_wince_root/bin:"*) ;;
  *) export PATH="$_wince_root/bin:$PATH" ;;
esac
unset _wince_root
EOF

# --- w32api: headers, def, import libraries -------------------------
SYS="$PREFIX/sysroot/armv5te-unknown-wince"
W="$SYS/w32api"
[ ! -e "$W" ] || { echo "error: $W already exists in input bundle" >&2; exit 1; }
mkdir -p "$W/include" "$W/lib" "$W/def"
# Top-level headers only: GL/ (Mesa/SGI), ddk/, directx/ and
# gdiplus/ are desktop surfaces, excluded per w32api NOTICE.
cp "$W32API"/include/*.h "$W/include/"
cp "$W32API"/libce/*.def "$W/def/"
cp "$W32API/README.w32api" "$W/README.w32api"
cp "$W32API/NOTICE" "$W/NOTICE"
cp "$SET/w32api-README.txt" "$W/README.txt"
cp "$W32API/README.w32api" "$SHARE/licenses/w32api-README.w32api"
cp "$W32API/NOTICE" "$SHARE/licenses/w32api-NOTICE"

DLLTOOL="$PREFIX/bin/llvm-dlltool"
AR="$PREFIX/bin/llvm-ar"
CLANG="$PREFIX/bin/clang"
n_def=0
for d in "$W"/def/*.def; do
  base=$(basename "$d" .def)
  lower=$(printf '%s' "$base" | tr 'A-Z' 'a-z')
  "$DLLTOOL" -m arm -d "$d" -l "$W/lib/lib$lower.a"
  n_def=$((n_def + 1))
done
# libce C sources: GUID tables, largeint, shell32 GUIDs, ws2_32
# IPv6 constants (upstream libce/Makefile.in EXTRA_LIBS shape).
mkdir -p "$WORK/obj"
objs_uuid=""
for c in "$W32API"/libce/*-uuid.c "$W32API/libce/devguid.c"; do
  o="$WORK/obj/$(basename "$c" .c).o"
  "$CLANG" --target=armv5te-unknown-wince --sysroot="$SYS" \
    -I"$W/include" -O2 -c "$c" -o "$o"
  objs_uuid="$objs_uuid $o"
done
for name in largeint shell32 ws2_32; do
  "$CLANG" --target=armv5te-unknown-wince --sysroot="$SYS" \
    -I"$W/include" -O2 -c "$W32API/libce/$name.c" \
    -o "$WORK/obj/$name.o"
done
# shellcheck disable=SC2086
"$AR" rc "$W/lib/libuuid.a" $objs_uuid
"$AR" rc "$W/lib/liblargeint.a" "$WORK/obj/largeint.o"
"$AR" rc "$W/lib/libshell32.a" "$WORK/obj/shell32.o"
# libws2_32.a: ws2 import library + the IPv6 constants object,
# so desktop-style -lws2_32 resolves both (upstream libce built
# only the constants object; -lws2 remains available as-is).
"$DLLTOOL" -m arm -d "$W/def/ws2.def" -l "$W/lib/libws2_32.a"
"$AR" r "$W/lib/libws2_32.a" "$WORK/obj/ws2_32.o"
# Desktop-name aliases: on WinCE these APIs live in coredll /
# commctrl / commdlg, so the alias is a copy of that import lib.
for a in user32 gdi32 kernel32 advapi32; do
  cp "$W/lib/libcoredll.a" "$W/lib/lib$a.a"
done
cp "$W/lib/libcommctrl.a" "$W/lib/libcomctl32.a"
cp "$W/lib/libcommdlg.a" "$W/lib/libcomdlg32.a"

n_headers=$(ls "$W"/include/*.h | wc -l)
n_libs=$(ls "$W"/lib/*.a | wc -l)
echo "w32api: headers=$n_headers def=$n_def libs=$n_libs"
for req in include/windows.h include/commctrl.h include/winsock2.h \
           include/tchar.h lib/libcoredll.a lib/libcommctrl.a \
           lib/libws2.a lib/libws2_32.a lib/libuuid.a; do
  [ -f "$W/$req" ] || { echo "error: missing w32api/$req" >&2; exit 1; }
done

# --- version pin + manifest -----------------------------------------
W32API_REV="${W32API_REV:-unknown}"
W32API_TREE="${W32API_TREE:-unknown}"
if [ "$W32API_REV" = unknown ] && git -C "$W32API" rev-parse HEAD >/dev/null 2>&1; then
  W32API_REV=$(git -C "$W32API" rev-parse HEAD)
  W32API_TREE=$(git -C "$W32API" rev-parse 'HEAD^{tree}')
fi
BUNDLE_SHA="n/a (directory input)"
if [ -f "$BUNDLE" ]; then
  BUNDLE_SHA=$(sha256sum "$BUNDLE" | awk '{print $1}')
fi
rm -f "$SHARE/VERSION"
{
  echo "bundle: $NAME"
  echo "rustc: $("$PREFIX/bin/rustc" --version --verbose | tr '\n' ';')"
  echo "cargo: $("$PREFIX/bin/cargo" --version)"
  echo "clang: $CLANG_VER"
  echo "lld: $("$PREFIX/bin/ld.lld" --version | head -1)"
  echo "w32api: samusun343-ai/w32api fork (branch wip), checkout HEAD $W32API_REV, tree $W32API_TREE"
  echo "w32api-content: headers=$n_headers def=$n_def import-libs=$n_libs (sysroot/armv5te-unknown-wince/w32api)"
  echo "target: armv5te-unknown-wince (std included), sysroots: armv5te-unknown-wince + armv5te-unknown-wince-msvc"
  echo "host: x86_64-unknown-linux-gnu"
  echo "input-bundle: $BUNDLE"
  echo "input-bundle-sha256: $BUNDLE_SHA"
  if [ -n "${VERSION_EXTRA:-}" ]; then printf '%s\n' "$VERSION_EXTRA"; fi
  echo "packed: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
} > "$SHARE/VERSION"
cat "$SHARE/VERSION"

# --- guards ----------------------------------------------------------
# 1. Generated SDK must never enter the set: the only .def files
#    allowed are the sysroot device/ minimal set and w32api's own.
bad_defs=$(find "$PREFIX" -name '*.def' \
  | grep -v '/device/def/' | grep -v '/w32api/def/' || true)
if [ -n "$bad_defs" ]; then
  echo "error: unexpected .def outside device/def and w32api/def:" >&2
  echo "$bad_defs" >&2
  exit 1
fi
echo "guard: .def only in device/def ($(find "$PREFIX" -path '*/device/def/*.def' | wc -l)) + w32api/def ($n_def)"
# 2. No compatibility tool aliases: bin/ stays plain tool names.
bad_bin=$(ls "$PREFIX/bin" | grep -E 'mingw32ce|cegcc' || true)
if [ -n "$bad_bin" ]; then
  echo "error: compatibility tool aliases in bin/: $bad_bin" >&2
  exit 1
fi
echo "guard: bin/ has no compatibility aliases ($(ls "$PREFIX/bin" | wc -l) tools)"
# 3. License completeness (input bundle set + w32api).
for req in RUST-LICENSE-MIT RUST-LICENSE-APACHE RUST-COPYRIGHT.html \
           RUST-COPYRIGHT-library.html LLVM-LICENSE.TXT \
           LLVM-CLANG-LICENSE.TXT LLVM-LLD-LICENSE.TXT \
           LLVM-COMPILER-RT-LICENSE.TXT LLVM-LIBUNWIND-LICENSE.TXT \
           LLVM-LIBCXX-LICENSE.TXT LLVM-LIBCXXABI-LICENSE.TXT \
           LLVM-LIBC-LICENSE.TXT BLAKE3-LICENSE.txt \
           OPENSSL-LICENSE.txt spdx/Unicode-3.0.txt \
           w32api-README.w32api w32api-NOTICE; do
  [ -f "$SHARE/licenses/$req" ] || {
    echo "error: missing license text licenses/$req" >&2; exit 1; }
done
echo "guard: license texts present"

rm -f "$SHARE/MANIFEST.txt"
( cd "$PREFIX" && find . \( -type f -o -type l \) | sort ) \
  > "$SHARE/MANIFEST.txt"
echo "files: $(wc -l < "$SHARE/MANIFEST.txt")"
du -sh "$PREFIX"

# --- smoke check the packed prefix -----------------------------------
"$PREFIX/bin/rustc" --version >/dev/null
"$PREFIX/bin/cargo" --version >/dev/null
"$PREFIX/bin/clang" --version >/dev/null
"$PREFIX/bin/clang++" --version >/dev/null
"$PREFIX/bin/ld.lld" --version >/dev/null
"$PREFIX/bin/rustc" --print target-list | grep -qx armv5te-unknown-wince
"$PREFIX/bin/clang" --target=armv5te-unknown-wince -fuse-ld=lld \
  --sysroot="$SYS" -I"$W/include" \
  "$SHARE/samples/c-gui/main.c" -mwindows \
  -L"$W/lib" -lcommctrl -lws2 -lcoredll \
  -o "$WORK/c-gui.exe"
"$PREFIX/bin/clang++" --target=armv5te-unknown-wince -fuse-ld=lld \
  --sysroot="$SYS" -I"$W/include" -std=c++17 \
  "$SHARE/samples/cpp/main.cpp" -mwindows \
  -L"$W/lib" -lcoredll \
  -o "$WORK/cpp.exe"
"$PREFIX/bin/llvm-readobj" --file-headers "$WORK/c-gui.exe" \
  | grep -q 'IMAGE_SUBSYSTEM_WINDOWS_CE_GUI'
"$PREFIX/bin/llvm-readobj" --coff-imports "$WORK/c-gui.exe" \
  | grep -q 'Name: COREDLL.dll'
echo "smoke: rustc/cargo/clang/clang++/lld run, target present, c-gui + cpp samples link (WINDOWS_CE_GUI, COREDLL import)"

# --- tarball ----------------------------------------------------------
if [ "$TARBALL" = 1 ]; then
  case "$COMPRESS" in
    xz) TB="$OUT/$NAME.tar.xz"; tar --owner=0 --group=0 --numeric-owner -I 'xz -3 -T0' -cf "$TB" -C "$OUT" "$NAME";;
    gz) TB="$OUT/$NAME.tar.gz"; tar --owner=0 --group=0 --numeric-owner -czf "$TB" -C "$OUT" "$NAME";;
    none) TB="$OUT/$NAME.tar"; tar --owner=0 --group=0 --numeric-owner -cf "$TB" -C "$OUT" "$NAME";;
    *) echo "unknown --compress: $COMPRESS" >&2; exit 2;;
  esac
  ( cd "$OUT" && sha256sum "$(basename "$TB")" > "$(basename "$TB").sha256" )
  ls -lh "$TB" "$TB.sha256"
fi
echo "bundle: $PREFIX"
