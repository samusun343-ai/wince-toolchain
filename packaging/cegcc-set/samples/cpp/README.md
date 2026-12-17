# cpp sample (C++ + w32api + libc++)

Window + STL containers + exceptions + RTTI, using only the
bundled w32api headers/import libraries and the sysroot libc++
(no generated SDK).  Writes `\Storage Card\RESULT-CPP.TXT`
(`pass=1` on success) and exits.

```sh
. /path/to/wince-toolchain-*/share/wince-toolchain/env.sh
clang++ --target=armv5te-unknown-wince -fuse-ld=lld \
  --sysroot="$WINCE_SYSROOT" \
  -I"$WINCE_W32API/include" -std=c++17 \
  main.cpp -mwindows \
  -L"$WINCE_W32API/lib" -lcoredll \
  -o cpp.exe
```
