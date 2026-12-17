# Third-party components in the WinCE toolchain bundle

Inventory by bundled path. License texts are in `licenses/` next to
this file (see `LICENSES.md` for the summary NOTICE). Versions are
the ones recorded in `VERSION` next to this file: rustc/cargo
1.100.1-dev (rust-lang/rust 1.100.1 base + WinCE target), LLVM
23.1.7 (llvm-project fork + WinCE target), OpenSSL 3.5.5,
w32api (samusun343-ai/w32api fork, branch wip; exact revision
in `VERSION`).

## Host binaries and libraries

| Bundled path | Component | License | Text |
|---|---|---|---|
| `bin/rustc`, `lib/librustc_driver-*.so` | Rust compiler (fork) + third-party crates | MIT OR Apache-2.0; per-crate notices | `licenses/RUST-*`, `licenses/RUST-COPYRIGHT.html`, `licenses/spdx/` |
| `bin/cargo` | Cargo (fork) + third-party crates, incl. statically linked libgit2, libcurl, libssh2, nghttp2, SQLite, zlib (via `libgit2-sys`, `curl-sys`, `libssh2-sys`, `libnghttp2-sys`, `libsqlite3-sys`, `libz-sys`, `openssl-sys` crates) | MIT OR Apache-2.0; per-crate/native notices | `licenses/RUST-*`, `licenses/RUST-COPYRIGHT.html`, `licenses/spdx/` |
| `bin/clang`, `bin/clang++`, `lib/clang/23/include/` | Clang (fork) + LLVM | Apache-2.0 WITH LLVM-exception | `licenses/LLVM-CLANG-LICENSE.TXT`, `licenses/LLVM-LICENSE.TXT` |
| `bin/lld`, `bin/ld.lld` | LLD (fork) + LLVM | Apache-2.0 WITH LLVM-exception | `licenses/LLVM-LLD-LICENSE.TXT`, `licenses/LLVM-LICENSE.TXT` |
| `bin/llvm-ar`, `bin/llvm-dlltool`, `bin/llvm-ranlib`, `bin/llvm-config`, `bin/llvm-nm`, `bin/llvm-objdump`, `bin/llvm-readobj`, `lib/libLLVM*.a` | LLVM tools/libraries (fork); BLAKE3 inside libLLVMSupport | Apache-2.0 WITH LLVM-exception; BLAKE3 CC0-1.0 OR Apache-2.0 | `licenses/LLVM-LICENSE.TXT`, `licenses/LLVM-CREDITS.TXT`, `licenses/BLAKE3-LICENSE.txt` |
| `lib/libssl.so.3`, `lib/libcrypto.so.3` | OpenSSL 3.5.5 (unmodified, for cargo) | Apache-2.0; Copyright (c) 1998-2026 The OpenSSL Project Authors, Copyright (c) 1995-1998 Eric A. Young, Tim J. Hudson | `licenses/OPENSSL-LICENSE.txt` |
| `bin/wince-kit-integrate`, `share/wince-toolchain/samples/` | This project | MIT OR Apache-2.0 | `licenses/RUST-LICENSE-MIT`, `licenses/RUST-LICENSE-APACHE` |

Dynamically linked host libraries (glibc, libstdc++, libgcc_s,
zlib, zstd) are not redistributed in this bundle.

## Rust standard library (`lib/rustlib/*/lib/`)

core/alloc/std/test/proc_macro/panic_abort/panic_unwind/unwind/
sysroot and the workspace shims are part of the Rust fork
(MIT OR Apache-2.0). The third-party crates shipped as rlibs for
both `armv5te-unknown-wince` and `x86_64-unknown-linux-gnu` are:
addr2line, adler2, cfg_if, compiler_builtins, getopts, gimli,
hashbrown, libc, memchr, miniz_oxide, object, rustc_demangle,
rustc_literal_escaper, std_detect (stdarch). backtrace is linked
into libstd. Their per-crate notices are in
`licenses/RUST-COPYRIGHT-library.html` (and
`licenses/RUST-COPYRIGHT.html`); SPDX texts in `licenses/spdx/`.
Unicode data in core is Unicode-3.0 (`licenses/spdx/Unicode-3.0.txt`).

## WinCE sysroots (`sysroot/armv5te-unknown-wince{,-msvc}/`)

| Bundled path | Component | License | Text |
|---|---|---|---|
| `lib/*/libc.a`, `libm.a`, `libdl.a`, `libpthread.a`, `librt.a`, `include/` (C headers, `llvm-libc-*`) | LLVM libc (fork) + sysroot glue | Apache-2.0 WITH LLVM-exception | `licenses/LLVM-LIBC-LICENSE.TXT`, `licenses/LLVM-LICENSE.TXT` |
| `lib/*/libc++.a`, `include/c++/v1/` | libc++ (fork); Unicode tables in `__format/*_table.h` | Apache-2.0 WITH LLVM-exception + MIT-style part; Unicode-3.0 for the tables | `licenses/LLVM-LIBCXX-LICENSE.TXT`, `licenses/LLVM-LIBCXX-CREDITS.TXT`, `licenses/spdx/Unicode-3.0.txt` |
| `lib/*/libc++abi.a` (Itanium sysroot) | libc++abi (fork) | Apache-2.0 WITH LLVM-exception + MIT-style part | `licenses/LLVM-LIBCXXABI-LICENSE.TXT`, `licenses/LLVM-LIBCXXABI-CREDITS.TXT` |
| `lib/*/libunwind.a` | libunwind (fork) | Apache-2.0 WITH LLVM-exception + MIT-style part | `licenses/LLVM-LIBUNWIND-LICENSE.TXT` |
| `lib/*/libclang_rt.builtins.a` | compiler-rt builtins (fork) | Apache-2.0 WITH LLVM-exception + MIT-style part | `licenses/LLVM-COMPILER-RT-LICENSE.TXT`, `licenses/LLVM-COMPILER-RT-CREDITS.TXT` |
| `lib/*/libwince-crt.a`, `libwince-msvc-rt.a` (MSVC sysroot), `include/wince/` | crt/sysroot glue written for this toolchain | Apache-2.0 WITH LLVM-exception | `licenses/LLVM-LICENSE.TXT` |
| `device/def/*.def`, `device/lib/*.lib` | Minimal ordinal entry-point names/numbers the crt/libc reference (device data, not a generated SDK) | — (see `device/README.txt`) | — |
| `share/zoneinfo/` | Empty directory (no tzdata files shipped) | — | — |

## w32api (`sysroot/armv5te-unknown-wince/w32api/`)

| Bundled path | Component | License | Text |
|---|---|---|---|
| `w32api/include/*.h` | w32api headers (fork of enlyze/w32api, CeGCC-customised MinGW w32api 3.13 lineage; `tchar.h` and WinCE defaults added by the fork). Desktop-only `GL/`, `ddk/`, `directx/`, `gdiplus/` subtrees are not bundled. | Public domain (`README.w32api`), except winsock.h/winsock2.h/ws2tcpip.h BSD/DEC portions (notices in the files) | `licenses/w32api-README.w32api`, `licenses/w32api-NOTICE` |
| `w32api/def/*.def` | w32api `libce/*.def` import-library definitions (name imports, no ordinals) | Public domain as above | `licenses/w32api-README.w32api`, `licenses/w32api-NOTICE` |
| `w32api/lib/lib*.a` | Import libraries generated from those `.def` files with the bundled llvm-dlltool at packaging time; `libuuid.a`/`libshell32.a`/`liblargeint.a`/`libws2_32.a` (partly) built from the w32api `libce/*.c` sources; desktop-name aliases are copies of the coredll/commctrl/commdlg import libraries | Public domain as above | `licenses/w32api-README.w32api`, `licenses/w32api-NOTICE` |
| `w32api/README.txt`, `w32api/README.w32api`, `w32api/NOTICE` | Packaging notes + upstream license declaration + fork notice | — | — |

No CeGCC newlib / cegcc.dll material and no generated-SDK
material is included in the w32api subtree.

## Not in the bundle

- Generated SDK (include/def/import libs/Rust bindings): produced
  locally from your own device image by `sdk-generator` +
  `wince-kit-integrate`; not redistributed here.
- `sdk-generator` itself: distributed separately.
- rustdoc, clippy, rustfmt, miri and other upstream Rust tools:
  not shipped, although `licenses/RUST-COPYRIGHT.html` (the
  upstream-generated notice file, reproduced unchanged) lists
  their components as part of the full upstream release.
