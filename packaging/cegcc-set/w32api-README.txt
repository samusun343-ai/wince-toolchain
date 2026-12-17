w32api in this toolchain
========================

Headers and import-library definitions for the Windows CE Win32
API, from the samusun343-ai/w32api fork (branch wip) of
enlyze/w32api, the CeGCC-customised descendant of MinGW w32api
3.13 + patches, with small LLVM-compatibility changes
(tchar.h, WinCE UNICODE/_WIN32_IE defaults; see NOTICE).
Exact revision: share/wince-toolchain/VERSION.

Layout (inside sysroot/armv5te-unknown-wince/):
  w32api/include/  headers (top-level *.h only; the desktop-only
                   GL/, ddk/, directx/ and gdiplus/ subtrees are
                   not bundled)
  w32api/lib/      lib<name>.a import libraries, generated at
                   packaging time from w32api/def/*.def with the
                   bundled llvm-dlltool (-m arm), plus libuuid.a,
                   libshell32.a, liblargeint.a and libws2_32.a
                   built from the libce C sources, plus desktop
                   name aliases (libuser32/libgdi32/libkernel32/
                   libadvapi32 -> coredll, libcomctl32 -> commctrl,
                   libcomdlg32 -> commdlg)
  w32api/def/      the libce/*.def files the import libraries
                   were generated from (w32api material only;
                   no device-generated SDK .def is bundled)

Use:
  clang --target=armv5te-unknown-wince -fuse-ld=lld \
    --sysroot=<prefix>/sysroot/armv5te-unknown-wince \
    -I<prefix>/sysroot/armv5te-unknown-wince/w32api/include \
    app.c -mwindows \
    -L<prefix>/sysroot/armv5te-unknown-wince/w32api/lib \
    -lcommctrl -lws2 -lcoredll -o app.exe
(env.sh exports WINCE_SYSROOT and WINCE_W32API for these paths.)

Notes:
- The .def files carry no ordinals, so these import libraries
  bind by name.  Name imports for coredll/commctrl/ws2 have been
  measured resolving on the QEMU device image; that is not a
  guarantee for every DLL/function on every device.  For ordinal
  imports, put a locally generated SDK's lib directory first in
  the -L order instead.
- w32api headers and generated-SDK headers are parallel options:
  use one include path or the other in a given compile, never
  both (same-named headers shadow each other).
- A header existing does not mean the DLL exists on a given
  device (e.g. aygshell.h compiles, but the device may not
  contain aygshell).
- Do not define __CEGCC__ for this toolchain: windows.h then
  stops auto-including winsock2.h.  The driver predefines
  __WINCE__, UNDER_CE=1 and _WIN32_WCE=0x0600; windef.h defaults
  UNICODE/_UNICODE on (opt out with W32API_NO_UNICODE_DEFAULT)
  and _WIN32_IE to 0x0600.
- License: public domain as declared in README.w32api next to
  this file, with the per-file exceptions listed in NOTICE
  (winsock BSD/DEC portions etc.).  Keep those notices when
  redistributing the files concerned.  No Microsoft SDK, ROM or
  Platform Builder material was used.
