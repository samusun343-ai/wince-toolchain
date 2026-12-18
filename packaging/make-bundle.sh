#!/bin/sh
# make-bundle.sh -- repackage a CI artifact into the final
# wince-rust toolchain bundle (CeGCC-style single prefix).
#
# Input : CI artifact tarball/zip, or an unpacked directory holding
#         rust-stage1/ + llvm-toolchain/ (optionally under bundle/).
# Output: <out>/wince-rust-toolchain-<version>-x86_64-unknown-linux-gnu/
#         and, unless --no-tarball, a .tar.xz (or .tar.gz) of it
#         plus a .sha256 file.
#
# Final layout (single prefix; rustc/clang find their libraries
# relative to bin/, so no environment variables are required):
#   bin/            rustc cargo clang clang++ lld ld.lld llvm-*
#                   wince-kit-integrate
#   lib/            librustc_driver-*.so, libssl/libcrypto (cargo),
#                   clang/ resource headers,
#                   rustlib/<target>/lib (std for WinCE + host)
#   sysroot/armv5te-unknown-wince/{include,lib,device,share}
#   share/wince-rust/{VERSION,MANIFEST.txt,LICENSES.md,licenses/,
#                     USAGE.md,samples/,env.sh}
#   README.md
#
# The generated SDK is NOT part of the bundle.  sysroot/.../device/
# holds only the minimal ordinal .def/.lib the crt/libc themselves
# reference (see device/README.txt); a full generated SDK is
# integrated locally with wince-kit-integrate.
#
# Usage:
#   sh make-bundle.sh --artifact PATH --out DIR
#       [--version X.Y.Z] [--compress xz|gz|none] [--no-strip]
#       [--no-tarball] [--licenses-dir DIR]
set -eu

ARTIFACT="" OUT="" VERSION="" COMPRESS=xz STRIP=1 TARBALL=1 LICENSES_DIR=""
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
while [ $# -gt 0 ]; do
  case "$1" in
    --artifact) ARTIFACT=$2; shift 2;;
    --out) OUT=$2; shift 2;;
    --version) VERSION=$2; shift 2;;
    --compress) COMPRESS=$2; shift 2;;
    --no-strip) STRIP=0; shift;;
    --no-tarball) TARBALL=0; shift;;
    --licenses-dir) LICENSES_DIR=$2; shift 2;;
    *) echo "unknown argument: $1" >&2; exit 2;;
  esac
done
[ -n "$ARTIFACT" ] && [ -n "$OUT" ] || {
  echo "usage: make-bundle.sh --artifact PATH --out DIR [options]" >&2; exit 2; }
[ -e "$ARTIFACT" ] || { echo "artifact not found: $ARTIFACT" >&2; exit 1; }
mkdir -p "$OUT"
OUT=$(CDPATH= cd -- "$OUT" && pwd)
WORK=$(mktemp -d "$OUT/.make-bundle.XXXXXX")
trap 'rm -rf "$WORK"' EXIT INT TERM

# --- unpack input ---------------------------------------------------
SRC=""
case "$ARTIFACT" in
  *.tar.gz|*.tgz) mkdir -p "$WORK/unpack"; tar --no-same-owner -xzf "$ARTIFACT" -C "$WORK/unpack"; SRC=$WORK/unpack;;
  *.tar.xz)       mkdir -p "$WORK/unpack"; tar --no-same-owner -xJf "$ARTIFACT" -C "$WORK/unpack"; SRC=$WORK/unpack;;
  *.zip)          mkdir -p "$WORK/unpack"; (cd "$WORK/unpack" && unzip -q "$ARTIFACT"); SRC=$WORK/unpack;;
  *)              SRC=$ARTIFACT;;
esac
# Accept <dir>, <dir>/bundle, or a tarball whose top level is bundle/.
for cand in "$SRC" "$SRC/bundle"; do
  if [ -d "$cand/rust-stage1/bin" ] && [ -d "$cand/llvm-toolchain/bin" ]; then
    SRC=$cand; break
  fi
done
[ -d "$SRC/rust-stage1/bin" ] && [ -d "$SRC/llvm-toolchain/bin" ] || {
  echo "error: $ARTIFACT does not contain rust-stage1/ + llvm-toolchain/" >&2; exit 1; }
SRC=$(CDPATH= cd -- "$SRC" && pwd)
echo "input: $SRC"

RUSTC_VER=$("$SRC/rust-stage1/bin/rustc" --version | awk '{print $2}')
CLANG_VER=$("$SRC/llvm-toolchain/bin/clang" --version | head -1)
[ -n "$VERSION" ] || VERSION=$RUSTC_VER
NAME="wince-rust-toolchain-$VERSION-x86_64-unknown-linux-gnu"
PREFIX="$OUT/$NAME"
[ ! -e "$PREFIX" ] || { echo "error: $PREFIX exists; remove it first" >&2; exit 1; }
mkdir -p "$PREFIX/bin" "$PREFIX/lib" "$PREFIX/sysroot" \
         "$PREFIX/share/wince-rust/licenses" "$PREFIX/share/wince-rust/samples"

# --- copy (hardlinks when on the same filesystem: fast, no extra
#     disk until strip breaks the link by rewriting the file) -------
copy_tree() {  # $1 src dir, $2 dst dir
  mkdir -p "$2"
  if command -v rsync >/dev/null 2>&1; then
    # --link-dest hardlinks unchanged files (same filesystem);
    # on a different filesystem rsync falls back to copying.
    # (cp -al chokes on the artifact's dangling rust-src symlink.)
    rsync -a --link-dest="$1" "$1/" "$2/"
  else
    cp -r "$1/." "$2/"
  fi
}
copy_tree "$SRC/rust-stage1/bin" "$PREFIX/bin"
copy_tree "$SRC/llvm-toolchain/bin" "$PREFIX/bin"
# No compatibility tool aliases: the LLVM artifact also ships
# arm-mingw32ce-* / arm-wince-mingw32ce-* names; the bundle keeps
# only the plain tool names (clang, lld, llvm-*, rustc, cargo).
rm -f "$PREFIX"/bin/*mingw32ce*
copy_tree "$SRC/rust-stage1/lib" "$PREFIX/lib"
copy_tree "$SRC/llvm-toolchain/lib" "$PREFIX/lib"
for sys in "$SRC/llvm-toolchain"/armv5te-unknown-wince*; do
  [ -d "$sys" ] || continue
  copy_tree "$sys" "$PREFIX/sysroot/$(basename "$sys")"
done
# rustc source components are empty placeholders in the artifact and
# are not needed to build; drop them so the layout does not promise
# rust-src.  (Re-add from CI if rust-analyzer support is wanted.)
rm -rf "$PREFIX/lib/rustlib/src" "$PREFIX/lib/rustlib/rustc-src"

# --- deduplicate identical multicall binaries via hardlinks ---------
# clang/clang++, lld/ld.lld, llvm-ar/llvm-dlltool ship as separate
# full copies in the artifact (~280 MB).  They dispatch on argv[0],
# so hardlinks are behaviour-identical.
dedup() {  # $1 canonical, rest: names to hardlink to it if identical
  canon=$1; shift
  [ -f "$PREFIX/bin/$canon" ] || return 0
  for other in "$@"; do
    [ -f "$PREFIX/bin/$other" ] || continue
    if cmp -s "$PREFIX/bin/$canon" "$PREFIX/bin/$other"; then
      rm "$PREFIX/bin/$other"
      ln "$PREFIX/bin/$canon" "$PREFIX/bin/$other"
      echo "dedup: bin/$other -> bin/$canon (hardlink)"
    fi
  done
}
dedup clang clang++
dedup lld ld.lld
dedup llvm-ar llvm-dlltool llvm-ranlib
dedup llvm-strip llvm-objcopy

# --- strip host binaries (debug info dominates the size) ------------
# WARNING: GNU strip rewrites in place, so stripping a hardlinked
# copy would modify the input artifact.  Strip each unique inode
# into a temp file, move it over one name, and re-link the other
# names (clang++ etc.) to the stripped file.
if [ "$STRIP" = 1 ] && command -v strip >/dev/null 2>&1; then
  PREFIX="$PREFIX" python3 - <<'PYEOF'
import os, subprocess, sys
from pathlib import Path
prefix = Path(os.environ["PREFIX"])
cands = [p for p in sorted((prefix / "bin").iterdir()) if p.is_file()
         and not p.is_symlink()]
cands += [p for p in sorted((prefix / "lib").glob("*.so*"))
          if p.is_file() and not p.is_symlink()]
by_inode = {}
for p in cands:
    if p.open("rb").read(4) != b"\x7fELF":
        continue
    by_inode.setdefault(p.stat().st_ino, []).append(p)
for names in by_inode.values():
    first, rest = names[0], names[1:]
    tmp = first.with_name(first.name + ".strip-tmp")
    r = subprocess.run(["strip", "--strip-unneeded", "-o", str(tmp),
                        str(first)])
    if r.returncode != 0:
        print(f"strip failed: {first}", file=sys.stderr)
        tmp.unlink(missing_ok=True)
        continue
    tmp.chmod(first.stat().st_mode)
    os.replace(tmp, first)          # breaks link to input artifact
    for other in rest:              # re-link deduped names
        other.unlink()
        os.link(first, other)
print(f"stripped {len(by_inode)} host binaries")
PYEOF
fi

# --- integrator, samples, docs, licenses ----------------------------
cp "$HERE/wince-kit-integrate.py" "$PREFIX/bin/wince-kit-integrate"
chmod +x "$PREFIX/bin/wince-kit-integrate"
cp -r "$HERE/samples/." "$PREFIX/share/wince-rust/samples/"
# The gui-window sample's placeholder dependency path only makes
# sense in this repo; in the bundle it is rewritten by the user
# following USAGE.md, so keep the file but say so in place.
cp "$HERE/LICENSES.md" "$PREFIX/share/wince-rust/LICENSES.md"
cp "$HERE/THIRD-PARTY-LICENSES.md" "$PREFIX/share/wince-rust/THIRD-PARTY-LICENSES.md"
cp -r "$HERE/licenses/." "$PREFIX/share/wince-rust/licenses/"
# License completeness guard: a bundle without these texts must
# not be produced silently (see LICENSES.md / THIRD-PARTY-LICENSES.md).
for req in RUST-LICENSE-MIT RUST-LICENSE-APACHE RUST-COPYRIGHT.html \
           RUST-COPYRIGHT-library.html LLVM-LICENSE.TXT \
           LLVM-CLANG-LICENSE.TXT LLVM-LLD-LICENSE.TXT \
           LLVM-COMPILER-RT-LICENSE.TXT LLVM-LIBUNWIND-LICENSE.TXT \
           LLVM-LIBCXX-LICENSE.TXT LLVM-LIBCXXABI-LICENSE.TXT \
           LLVM-LIBC-LICENSE.TXT BLAKE3-LICENSE.txt \
           OPENSSL-LICENSE.txt spdx/Unicode-3.0.txt; do
  [ -f "$PREFIX/share/wince-rust/licenses/$req" ] || {
    echo "error: missing license text licenses/$req" >&2; exit 1; }
done
if [ -n "$LICENSES_DIR" ]; then
  cp -r "$LICENSES_DIR/." "$PREFIX/share/wince-rust/licenses/"
fi
if [ -f "$HERE/../USAGE.md" ]; then
  cp "$HERE/../USAGE.md" "$PREFIX/share/wince-rust/USAGE.md"
  cp "$HERE/../USAGE.md" "$PREFIX/README.md"
fi

cat > "$PREFIX/share/wince-rust/env.sh" <<'EOF'
# Source this file to put the wince-rust toolchain on PATH:
#   . /path/to/wince-rust-toolchain-*/share/wince-rust/env.sh
# (In zsh, source it the same way.)  Nothing else is required:
# rustc/clang locate their libraries relative to bin/.
_wince_root=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE:-$0}")/../.." && pwd)
export WINCE_TOOLCHAIN="$_wince_root"
case ":$PATH:" in
  *":$_wince_root/bin:"*) ;;
  *) export PATH="$_wince_root/bin:$PATH" ;;
esac
unset _wince_root
EOF

# --- version pin + manifest -----------------------------------------
# Version combination is fixed by CI; record exactly what was packed
# so a bundle can be traced back to its inputs.
{
  echo "bundle: $NAME"
  echo "rustc: $("$PREFIX/bin/rustc" --version --verbose | tr '\n' ';')"
  echo "cargo: $("$PREFIX/bin/cargo" --version)"
  echo "clang: $CLANG_VER"
  echo "lld: $("$PREFIX/bin/ld.lld" --version | head -1)"
  echo "target: armv5te-unknown-wince (std included)"
  echo "host: x86_64-unknown-linux-gnu"
  echo "input: $ARTIFACT"
  echo "packed: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "strip: $STRIP"
} > "$PREFIX/share/wince-rust/VERSION"
cat "$PREFIX/share/wince-rust/VERSION"

# Guard: the generated SDK must never enter the bundle.  The only
# device/ content allowed is the crt/libc minimal def/lib set.
if find "$PREFIX" -name '*.def' | grep -v '/device/def/' | grep -q .; then
  echo "error: unexpected .def outside sysroot device/:" >&2
  find "$PREFIX" -name '*.def' | grep -v '/device/def/' >&2
  exit 1
fi
( cd "$PREFIX" && find . -type f -o -type l | sort ) \
  > "$PREFIX/share/wince-rust/MANIFEST.txt"
echo "files: $(wc -l < "$PREFIX/share/wince-rust/MANIFEST.txt")"
du -sh "$PREFIX"

# --- smoke check the packed prefix ----------------------------------
"$PREFIX/bin/rustc" --version >/dev/null
"$PREFIX/bin/cargo" --version >/dev/null
"$PREFIX/bin/clang" --version >/dev/null
"$PREFIX/bin/rustc" --print target-list | grep -qx armv5te-unknown-wince
echo "smoke: rustc/cargo/clang run, target armv5te-unknown-wince present"

# --- tarball ----------------------------------------------------------
if [ "$TARBALL" = 1 ]; then
  case "$COMPRESS" in
    # xz -3 -T0: most of the -6 size win at a fraction of the time
    # on few-core machines (measured in packaging-report.md).
    xz) TB="$OUT/$NAME.tar.xz"; tar --owner=0 --group=0 --numeric-owner -I 'xz -3 -T0' -cf "$TB" -C "$OUT" "$NAME";;
    gz) TB="$OUT/$NAME.tar.gz"; tar --owner=0 --group=0 --numeric-owner -czf "$TB" -C "$OUT" "$NAME";;
    none) TB="$OUT/$NAME.tar"; tar --owner=0 --group=0 --numeric-owner -cf "$TB" -C "$OUT" "$NAME";;
    *) echo "unknown --compress: $COMPRESS" >&2; exit 2;;
  esac
  ( cd "$OUT" && sha256sum "$(basename "$TB")" > "$(basename "$TB").sha256" )
  ls -lh "$TB" "$TB.sha256"
fi
echo "bundle: $PREFIX"
