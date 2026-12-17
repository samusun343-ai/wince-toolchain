# c-gui sample (C + w32api)

Window + commctrl + winsock2 + tchar + events, using only the
bundled w32api headers/import libraries (no generated SDK).
Writes `\Storage Card\RESULT-C-GUI.TXT` (`pass=1` on success)
and exits; no modal dialogs.

```sh
. /path/to/wince-toolchain-*/share/wince-toolchain/env.sh
clang --target=armv5te-unknown-wince -fuse-ld=lld \
  --sysroot="$WINCE_SYSROOT" \
  -I"$WINCE_W32API/include" \
  main.c -mwindows \
  -L"$WINCE_W32API/lib" -lcommctrl -lws2 -lcoredll \
  -o c-gui.exe
```
