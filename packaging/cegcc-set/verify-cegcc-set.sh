#!/bin/bash
# verify-cegcc-set.sh -- end-to-end check of a packed WinCE
# toolchain set tarball: fresh extract, env/PATH, tool versions,
# C (w32api GUI) / C++ / Rust hello-std builds using only the
# bundled tools, PE machine/subsystem/import checks, and the
# generated-SDK / compatibility-alias guards.
#
# Usage:
#   bash verify-cegcc-set.sh --tarball PATH --work DIR
# DIR must not exist or be empty; everything happens inside it.
set -eu

TARBALL="" WORK=""
while [ $# -gt 0 ]; do
  case "$1" in
    --tarball) TARBALL=$2; shift 2;;
    --work) WORK=$2; shift 2;;
    *) echo "unknown argument: $1" >&2; exit 2;;
  esac
done
[ -n "$TARBALL" ] && [ -n "$WORK" ] || {
  echo "usage: bash verify-cegcc-set.sh --tarball PATH --work DIR" >&2; exit 2; }
[ -f "$TARBALL" ] || { echo "tarball not found: $TARBALL" >&2; exit 1; }
TARBALL=$(CDPATH= cd -- "$(dirname -- "$TARBALL")" && pwd)/$(basename "$TARBALL")
mkdir -p "$WORK"
WORK=$(CDPATH= cd -- "$WORK" && pwd)
[ -z "$(ls -A "$WORK")" ] || { echo "error: $WORK is not empty" >&2; exit 1; }

pass=0; fail=0
ok()   { pass=$((pass + 1)); echo "ok   $1"; }
ng()   { fail=$((fail + 1)); echo "FAIL $1"; }
check() {  # $1 name, rest: command
  name=$1; shift
  if "$@" >/dev/null 2>&1; then ok "$name"; else ng "$name"; fi
}

echo "tarball: $TARBALL"
echo "bytes: $(stat -c %s "$TARBALL")"
echo "sha256: $(sha256sum "$TARBALL" | awk '{print $1}')"
if [ -f "$TARBALL.sha256" ]; then
  ( cd "$(dirname "$TARBALL")" && sha256sum -c "$(basename "$TARBALL").sha256" )
  ok "sha256 file matches"
fi

mkdir -p "$WORK/extract"
case "$TARBALL" in
  *.tar.xz) tar --no-same-owner -xJf "$TARBALL" -C "$WORK/extract";;
  *.tar.gz) tar --no-same-owner -xzf "$TARBALL" -C "$WORK/extract";;
  *) echo "unknown tarball type: $TARBALL" >&2; exit 2;;
esac
PREFIX=""
for cand in "$WORK/extract"/*/; do
  [ -x "${cand}bin/clang" ] && PREFIX=${cand%/} && break
done
[ -n "$PREFIX" ] || { echo "error: no prefix in tarball" >&2; exit 1; }
echo "prefix: $PREFIX"
echo "files: $(find "$PREFIX" \( -type f -o -type l \) | wc -l)"
du -sh "$PREFIX"
cat "$PREFIX/share/wince-toolchain/VERSION"

# env / PATH
# shellcheck disable=SC1091
. "$PREFIX/share/wince-toolchain/env.sh"
[ "$WINCE_TOOLCHAIN" = "$PREFIX" ] && ok "env.sh WINCE_TOOLCHAIN" || ng "env.sh WINCE_TOOLCHAIN"
command -v clang >/dev/null && [ "$(command -v clang)" = "$PREFIX/bin/clang" ] \
  && ok "PATH clang" || ng "PATH clang"

for tool in clang clang++ ld.lld llvm-ar llvm-nm \
            llvm-objdump llvm-ranlib llvm-readobj llvm-config \
            llvm-strip llvm-objcopy rustc cargo; do
  check "$tool --version" "$tool" --version
done
check "lld -flavor gnu --version" lld -flavor gnu --version
check "llvm-rc present" test -x "$PREFIX/bin/llvm-rc"
check "llvm-cvtres present" test -x "$PREFIX/bin/llvm-cvtres"
if [ -n "${EXPECT_LLVM_SHA:-}" ]; then
  check "clang built from $EXPECT_LLVM_SHA" sh -c \
    "clang --version | head -1 | grep -q '$EXPECT_LLVM_SHA'"
fi
# POSIX extension surface (os::wince/POSIX complete implementation):
# headers that were absent before must exist and link.
for h in sys/event.h mqueue.h aio.h; do
  check "sysroot header $h" test -f "$WINCE_SYSROOT/include/$h"
done
cat > "$WORK/posix-probe.c" <<'EOF'
#include <sys/event.h>
#include <mqueue.h>
#include <aio.h>
int main(void){ struct kevent ev; (void)ev;
  return (kqueue()<0)+(mq_open("/x",0)==(mqd_t)-1)+(aio_read(0)!=0); }
EOF
check "POSIX kqueue/mq/aio compiles+links" \
  clang --target=armv5te-unknown-wince -fuse-ld=lld \
  --sysroot="$WINCE_SYSROOT" "$WORK/posix-probe.c" \
  -o "$WORK/posix-probe.exe"
printf 'int main(void){return 0;}\n' > "$WORK/mwin32.c"
check "clang -mwin32 -mthreads compiles+links" \
  clang --target=armv5te-unknown-wince -fuse-ld=lld \
  --sysroot="$WINCE_SYSROOT" -mwin32 -mthreads \
  "$WORK/mwin32.c" -o "$WORK/mwin32.exe"
# llvm-dlltool has no --version; prove it runs by generating a lib.
printf 'LIBRARY X\nEXPORTS\nFoo\n' > "$WORK/x.def"
check "llvm-dlltool generates import lib" \
  llvm-dlltool -m arm -d "$WORK/x.def" -l "$WORK/libx.a"
clang --version | head -1
rustc --version --verbose | head -6
cargo --version
if rustc --print target-list | grep -qx armv5te-unknown-wince; then
  ok "rustc target armv5te-unknown-wince"
else
  ng "rustc target armv5te-unknown-wince"
fi
ls "$PREFIX/bin"

# guards
bad_bin=$(ls "$PREFIX/bin" | grep -E 'mingw32ce|cegcc' || true)
[ -z "$bad_bin" ] && ok "no compatibility tool aliases in bin/" \
  || ng "no compatibility tool aliases in bin/ ($bad_bin)"
n_device_def=$(find "$PREFIX" -path '*/device/def/*.def' | wc -l)
n_w32api_def=$(find "$PREFIX" -path '*/w32api/def/*.def' | wc -l)
n_other_def=$(find "$PREFIX" -name '*.def' \
  | grep -v '/device/def/' | grep -v '/w32api/def/' | wc -l)
echo "def: device=$n_device_def w32api=$n_w32api_def other=$n_other_def"
[ "$n_other_def" -eq 0 ] && ok "no generated-SDK .def (only device minimal + w32api)" \
  || ng "no generated-SDK .def (other=$n_other_def)"
n_headers=$(ls "$WINCE_W32API"/include/*.h | wc -l)
n_libs=$(ls "$WINCE_W32API"/lib/*.a | wc -l)
echo "w32api: headers=$n_headers libs=$n_libs"
[ -f "$WINCE_W32API/include/windows.h" ] && ok "w32api windows.h" || ng "w32api windows.h"
# manifest vs actual file count
n_manifest=$(wc -l < "$PREFIX/share/wince-toolchain/MANIFEST.txt")
n_actual=$(find "$PREFIX" \( -type f -o -type l \) | wc -l)
echo "manifest=$n_manifest actual=$n_actual"
[ "$n_manifest" -eq "$n_actual" ] && ok "MANIFEST count matches" || ng "MANIFEST count matches"

pe_check() {  # $1 exe, $2 label
  exe=$1; label=$2
  echo "-- $label: $exe ($(stat -c %s "$exe") bytes)"
  llvm-readobj --file-headers "$exe" \
    | grep -E 'Machine:|Subsystem:' | sed 's/^ */  /'
  llvm-readobj --coff-imports "$exe" | grep -E '^  Name:' | sed 's/^ */  import /'
  echo "  import symbols: $(llvm-readobj --coff-imports "$exe" | grep -c 'Symbol:')"
  check "$label machine THUMB" sh -c \
    "llvm-readobj --file-headers '$exe' | grep -q IMAGE_FILE_MACHINE_THUMB"
  check "$label subsystem WINDOWS_CE_GUI" sh -c \
    "llvm-readobj --file-headers '$exe' | grep -q IMAGE_SUBSYSTEM_WINDOWS_CE_GUI"
}

# C GUI (w32api only)
mkdir -p "$WORK/build"
cp -r "$PREFIX/share/wince-toolchain/samples/c-gui" "$WORK/build/c-gui"
( cd "$WORK/build/c-gui" && clang --target=armv5te-unknown-wince \
    -fuse-ld=lld --sysroot="$WINCE_SYSROOT" \
    -I"$WINCE_W32API/include" main.c -mwindows \
    -L"$WINCE_W32API/lib" -lcommctrl -lws2 -lcoredll -o c-gui.exe )
ok "C GUI sample builds (w32api only)"
pe_check "$WORK/build/c-gui/c-gui.exe" "c-gui"
check "c-gui imports COREDLL.dll" sh -c \
  "llvm-readobj --coff-imports '$WORK/build/c-gui/c-gui.exe' | grep -q 'Name: COREDLL.dll'"
check "c-gui imports COMMCTRL.dll" sh -c \
  "llvm-readobj --coff-imports '$WORK/build/c-gui/c-gui.exe' | grep -q 'Name: COMMCTRL.dll'"
check "c-gui imports WS2.dll" sh -c \
  "llvm-readobj --coff-imports '$WORK/build/c-gui/c-gui.exe' | grep -q 'Name: WS2.dll'"

# C++ (w32api + libc++)
cp -r "$PREFIX/share/wince-toolchain/samples/cpp" "$WORK/build/cpp"
( cd "$WORK/build/cpp" && clang++ --target=armv5te-unknown-wince \
    -fuse-ld=lld --sysroot="$WINCE_SYSROOT" \
    -I"$WINCE_W32API/include" -std=c++17 main.cpp -mwindows \
    -L"$WINCE_W32API/lib" -lcoredll -o cpp.exe )
ok "C++ sample builds (w32api + libc++)"
pe_check "$WORK/build/cpp/cpp.exe" "cpp"

# Rust hello-std (std only)
cp -r "$PREFIX/share/wince-toolchain/samples/hello-std" "$WORK/build/hello-std"
( cd "$WORK/build/hello-std" \
  && CARGO_HOME="$WORK/cargo-home" wince-kit-integrate --project . \
  && CARGO_HOME="$WORK/cargo-home" cargo build --release --offline )
ok "Rust hello-std builds (cargo, std only)"
pe_check "$WORK/build/hello-std/target/armv5te-unknown-wince/release/hello-std.exe" "hello-std"

echo "verify: pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
