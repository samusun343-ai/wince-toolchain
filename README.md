# wince-toolchain

Windows CE（ARMv5TE）向けの、ビルド済みツールチェーン一式です。
CeGCCの配布と同じ形で、tarballを1つ展開してPATHを通せば、
C / C++ / RustのWinCE向けプログラムがそのまま組めます。

中身は3つのWinCE対応フォークの組み合わせです。

- **LLVM 23.1.7** — clang / clang++ / LLD / llvm-{ar,dlltool,nm,
  objdump,ranlib,readobj,config,rc,cvtres,objcopy,strip}。WinCEターゲット
  `armv5te-unknown-wince`（ARMv5TE、soft-float、wchar_t 2バイト、
  COFF/PE、subsystem WINDOWS_CE_GUI）と、sysroot
  （LLVM libc / libc++ / libc++abi / libunwind / crt。
  Itanium ABI用とMSVC ABI用の2つ）
- **Rust 1.100.1-dev** — rustc / cargo と、WinCE向け
  core/alloc/std（panic=unwind＝EHABI、TLS＝emutls）。
  `cargo build --release` 一発でWinCE向けexe、cdylib（DLL）も生成可
- **w32api** — Win32ヘッダ256件とimport lib 69件
  （CeGCC系譜のMinGW w32apiをLLVM対応に書き換えたフォーク）。
  `windows.h` 等でWin32 GUI・winsock等が書けます

ツール名は素の `clang` / `lld` / `rustc` / `cargo` 等です
（CeGCC互換のツール別名はありません）。

対応ホストは x86_64 Linux です。

## 入手と使い方（最初から全部）

### 1. 入手・展開・PATH

前提: x86_64 Linux（glibc 2.39以降で実測。cargo用の
libssl/libcryptoは同梱済みでrpath解決するため、ホストの
OpenSSL版には依存しません）。展開に約1.2GB。python3
（`wince-kit-integrate` 用）。

[Releases](https://github.com/samusun343-ai/wince-toolchain/releases)
からtarballと `.sha256` を入手します。

```sh
mkdir -p ~/wince-toolchain && cd ~/wince-toolchain
# Releaseからダウンロードしたtarballをここに置いて展開する
# （置き場所は任意。パスに空白を入れない）
sha256sum -c wince-toolchain-1.100.1-dev-x86_64-unknown-linux-gnu.tar.xz.sha256
tar -xJf wince-toolchain-1.100.1-dev-x86_64-unknown-linux-gnu.tar.xz

# PATHを通す（bash / zshでsource）
. ~/wince-toolchain/wince-toolchain-*/share/wince-toolchain/env.sh
```

env.shは `WINCE_TOOLCHAIN` / `WINCE_SYSROOT` / `WINCE_W32API`
とPATHだけを設定します。rustc/clangは自分の `bin/` からの
相対位置でライブラリ・sysrootを見つけるため、他の環境変数は
要りません。

検証:

```sh
clang --version             # clang 23.1.7
ld.lld --version            # LLD 23.1.7
rustc --version --verbose   # 1.100.1-dev / LLVM 23.1.7
cargo --version             # cargo 1.100.1-dev
rustc --print target-list | grep wince   # armv5te-unknown-wince
cat "$WINCE_TOOLCHAIN/share/wince-toolchain/VERSION"
ls "$WINCE_W32API/include/windows.h" "$WINCE_W32API/lib/libcoredll.a"
```

### 2. C（w32api）でビルド

同梱サンプル `samples/c-gui`（このリポジトリにもあります。
束内では `share/wince-toolchain/samples/c-gui`）:

```sh
cp -a "$WINCE_TOOLCHAIN/share/wince-toolchain/samples/c-gui" ~/c-gui
cd ~/c-gui
clang --target=armv5te-unknown-wince -fuse-ld=lld \
  --sysroot="$WINCE_SYSROOT" \
  -I"$WINCE_W32API/include" \
  main.c -mwindows \
  -L"$WINCE_W32API/lib" -lcommctrl -lws2 -lcoredll \
  -o c-gui.exe
```

w32api import lib経由の結び付きは名前importです。
WinCEはUnicodeのみで、`UNICODE` / `_UNICODE` と
`_WIN32_IE=0x0600` が既定で有効になります。
入口は `-mwindows` で `WinMain`、無ければ `main` です。

### 3. C++でビルド

同梱サンプル `samples/cpp`（w32api＋libc++、例外/RTTI/STL）:

```sh
cp -a "$WINCE_TOOLCHAIN/share/wince-toolchain/samples/cpp" ~/cpp
cd ~/cpp
clang++ --target=armv5te-unknown-wince -fuse-ld=lld \
  --sysroot="$WINCE_SYSROOT" \
  -I"$WINCE_W32API/include" -std=c++17 \
  main.cpp -mwindows \
  -L"$WINCE_W32API/lib" -lcoredll \
  -o cpp.exe
```

### 4. Rustでビルド

同梱サンプル `samples/hello-std`（stdのみ）:

```sh
cp -a "$WINCE_TOOLCHAIN/share/wince-toolchain/samples/hello-std" ~/hello-std
cd ~/hello-std
wince-kit-integrate --project .     # .cargo/config.toml を書く
cargo build --release
ls target/armv5te-unknown-wince/release/hello-std.exe
```

自分のプロジェクトでも、`cargo new` して
`wince-kit-integrate --project .` を1回実行すれば、以後は
`cargo build --release` だけでWinCE向けexeが出ます。

### 5. フル構成（任意）: 生成SDKの組み込み

デバイス固有APIやordinal importが要る場合は、別配布の
[sdk-generator](https://github.com/samusun343-ai/brain-sdk-generator)
で自分のemmc.imgからSDK（include/def）を生成し、
`wince-kit-integrate` でローカルに組み込みます。
生成SDKはこの配布には含まれず、各自のデバイス専用です
（公開・再配布しないでください）。

```sh
# 事前準備: RetDec（PATHに置く）、clang、mtools、Rust
git clone https://github.com/samusun343-ai/brain-sdk-generator
cd brain-sdk-generator && cargo build --release
export PATH="$HOME/opt/bin:$PATH"   # RetDecの置き場所の例
./target/release/wince-analyzer analyze path/to/emmc.img --out kit-run

cd ~/my-app   # cargoプロジェクト
wince-kit-integrate --sdk /path/to/kit-run/kit \
  --out ~/wince-kit-local --project .
```

詳細（生成バインディングの使い方、C/C++から生成ヘッダを
使う形、gui-windowサンプル、困ったとき）は
[USAGE.md](USAGE.md) を参照してください。

## 最小構成とフル構成

| | 最小構成（束のみ） | フル構成（＋生成SDK） |
|---|---|---|
| 入れるもの | ツールチェーンtarballのみ | tarball＋sdk-generator＋自分のemmc.img |
| C / C++ | clang＋sysroot（libc/libc++）＋w32apiでWin32 GUI・winsock等 | 最小構成の全部＋生成ヘッダ/ordinal import libでデバイス全モジュールAPI |
| Rust | std一式、cargo build一発、cdylib生成 | 最小構成の全部＋生成バインディングでデバイス全モジュールAPIへFFI |
| importの形 | w32api経由は名前import | 生成SDK経由はordinal import（デバイス専用） |

w32apiと生成SDKは並行する選択肢です。どちらが正という
上下関係はなく、ヘッダはどちらか一方を使ってください
（同じコンパイルに両方のincludeパスを入れると同名ヘッダが
衝突します）。w32apiヘッダ＋生成SDK ordinal import libの
組み合わせも可能です（[USAGE.md](USAGE.md) 5章）。

## 検証状況

- この束（v1.100.1-dev.3）は、新規に展開した実物で43項目の
  検証（全ツールの起動、clangのビルド元コミット一致、target
  存在、MANIFEST一致、生成SDK混入ガード、C GUI（w32api）/
  C++ / Rust hello-stdのビルドとPE形式・import確認、
  `-mwin32`、POSIX拡張面ヘッダ
  （sys/event.h・mqueue.h・aio.h）の存在とkqueue/mq/aioの
  コンパイル+リンク）に全て合格しています（43/43）。
- この束でビルドしたC GUIサンプル（w32api名前import）は
  QEMU（pw-aj2）で実行し、自己診断8/8・pass=1を確認済みです。
  **実機実行は未確認です。**
- MSVC ABI sysrootとw32apiの組み合わせは未検証です。
- clangは `-mwin32` / `-mthreads` を受け付けます
  （CeGCC系ビルドスクリプトの互換用）。リソースコンパイルは
  `llvm-rc` が使えます。

## ソース

このリポジトリは配布専用です（README/USAGE、ライセンス、
サンプル、梱包スクリプト）。コンパイラ本体のソースは
各フォークにあります。

- LLVM: [samusun343-ai/llvm-project](https://github.com/samusun343-ai/llvm-project)
  （`wince-test` ブランチ）
- Rust: [samusun343-ai/rust](https://github.com/samusun343-ai/rust)
  （`wince` ブランチ）
- w32api: [samusun343-ai/w32api](https://github.com/samusun343-ai/w32api)
  （`wip` ブランチ）
- sdk-generator（別配布、生成SDKは各自ローカル生成）:
  [samusun343-ai/brain-sdk-generator](https://github.com/samusun343-ai/brain-sdk-generator)

版の組み合わせの実値は [VERSION](VERSION) に記録しています。
梱包の再現手順は [packaging/README.md](packaging/README.md)
を参照してください（入力artifactが必要です）。

## ライセンス

各コンポーネントのライセンスは [LICENSES.md](LICENSES.md) と
[THIRD-PARTY-LICENSES.md](THIRD-PARTY-LICENSES.md)、本文は
[licenses/](licenses/) を参照してください。w32apiは
public domain宣言（例外ファイルの表示保持が条件）です。
生成SDKとそこから生成したimport lib・バインディングは
このパッケージのライセンス対象外で、各自のデバイス専用です。
