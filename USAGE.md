# WinCE ツールチェーン 使い方（最初から全部）

LLVM（clang/LLD）＋Rust（rustc/cargo）＋w32api（Win32ヘッダと
import lib）を1つのprefixにまとめた、ビルド済み一式です。
tarballを展開してPATHを通せば、C / C++ / RustのWinCE向け
プログラムがそのまま組めます。ツール名は素の
`clang` / `clang++` / `lld` / `rustc` / `cargo` 等です。

生成SDK（デバイスのemmc.imgから生成するinclude/def）は
同梱されません。各自が自分のemmc.imgからsdk-generatorで
生成し、`wince-kit-integrate` でローカルに組み込みます
（任意。下記5章）。生成物は手元にだけ置き、配布しません。
w32apiと生成SDKは並行する選択肢です。ヘッダはどちらか一方を
使い、同じコンパイルに両方のincludeパスを入れないでください
（同名ヘッダ `windows.h` 等が衝突します）。

対応: ホスト x86_64 Linux、ターゲット `armv5te-unknown-wince`
（ARMv5TE、soft-float、wchar_t 2バイト、COFF/PE、subsystem
WINDOWS_CE_GUI、panic=unwind＝EHABI、TLS＝emutls、
atomic CAS＝ロックベース）。この束そのもののQEMU・実機での
実行確認はまだ行っていません（下記「検証状況」）。

## 0. 中身と構成

```
<prefix>/
  bin/    clang clang++ lld ld.lld llvm-{ar,dlltool,nm,objdump,
          ranlib,readobj,config,rc,cvtres,objcopy,strip} rustc cargo wince-kit-integrate
  lib/    rustc/cargoのライブラリ、clangリソースヘッダ、
          rustlib/<target>/lib（WinCE向けcore/alloc/std＋ホスト用）
  sysroot/armv5te-unknown-wince/
          include/ lib/     LLVM libc / libc++ / crt（Itanium ABI）
          w32api/include/   w32apiヘッダ（256件）
          w32api/lib/       w32api import lib（lib<name>.a）
          w32api/def/       import libの生成元.def（libce由来）
          device/           crt/libc自身が参照する最小ordinal
                            def/libのみ（生成SDKではない）
  sysroot/armv5te-unknown-wince-msvc/
          include/ lib/ device/   MSVC ABI用sysroot
  share/wince-toolchain/
          VERSION MANIFEST.txt LICENSES.md THIRD-PARTY-LICENSES.md
          licenses/ USAGE.md env.sh samples/
  README.md（この文書）
```

版の組み合わせは `share/wince-toolchain/VERSION` に実値で
記録されています（LLVM / rustc / cargo / w32apiの版と出所）。

| | 最小構成（束のみ） | フル構成（＋生成SDK） |
|---|---|---|
| 入れるもの | ツールチェーンtarballのみ | tarball＋sdk-generator＋自分のemmc.img |
| C / C++ | clang＋sysroot（libc/libc++）＋w32apiヘッダ/import libでWin32 GUI・winsock等 | 最小構成の全部＋生成ヘッダ/ordinal import libでデバイス全モジュールAPI |
| Rust | std一式（io/fs/thread/sync/net/time/process/env）、cargo build一発、cdylib（DLL）生成 | 最小構成の全部＋生成バインディングでデバイス全モジュールAPIへFFI |
| importの形 | w32api経由は名前import。crt/libc内部はsysroot同梱の最小ordinal集合 | 生成SDK経由はordinal import（デバイス専用） |

まず最小構成でサンプルがビルドできることを確認し、デバイス
固有APIやordinal importが要るようになったらフル構成へ
進むのがおすすめです。

## 1. 事前準備（入手・展開・PATH）

前提: x86_64 Linux（glibc 2.39以降で実測。cargo用の
libssl/libcryptoは同梱済みでrpath解決するため、ホストの
OpenSSL版には依存しません）。展開に約1.2GB、tarballは
数百MBです。python3（`wince-kit-integrate` 用）。

```sh
# Releaseからtarballと.sha256を入手して展開する
#   https://github.com/samusun343-ai/wince-toolchain/releases
# （置き場所は任意。パスに空白を入れない）
mkdir -p ~/wince-toolchain && cd ~/wince-toolchain
tar -xJf /path/to/wince-toolchain-1.100.1-dev-x86_64-unknown-linux-gnu.tar.xz
# チェックサム確認（.sha256が一緒に配布される場合。tarballと同じ場所で）
sha256sum -c wince-toolchain-*.tar.xz.sha256

# PATHを通す（どちらか一方）
. ~/wince-toolchain/wince-toolchain-*/share/wince-toolchain/env.sh
# または恒久的に:
#   export WINCE_TOOLCHAIN="$HOME/wince-toolchain/wince-toolchain-1.100.1-dev-x86_64-unknown-linux-gnu"
#   export PATH="$WINCE_TOOLCHAIN/bin:$PATH"
#   export WINCE_SYSROOT="$WINCE_TOOLCHAIN/sysroot/armv5te-unknown-wince"
#   export WINCE_W32API="$WINCE_SYSROOT/w32api"
```

env.shは `WINCE_TOOLCHAIN` / `WINCE_SYSROOT` / `WINCE_W32API`
とPATHだけを設定します（bash / zshでsourceしてください）。rustc/clangは自分の `bin/` からの
相対位置でライブラリ・sysrootを見つけるため、他の環境変数は
要りません。移動したらenv.shを読み直してください
（プロジェクト側の `.cargo/config.toml` は絶対パスなので、
移動後は組み込みコマンドを再実行します。下記4章）。

### 検証（ここで全部確認する）

```sh
clang --version             # clang 23.1.7
clang++ --version
ld.lld --version            # LLD 23.1.7
rustc --version --verbose   # 1.100.1-dev / LLVM 23.1.7 / host x86_64-unknown-linux-gnu
cargo --version             # cargo 1.100.1-dev
rustc --print target-list | grep wince   # armv5te-unknown-wince
cat "$WINCE_TOOLCHAIN/share/wince-toolchain/VERSION"
ls "$WINCE_W32API/include/windows.h" "$WINCE_W32API/lib/libcoredll.a"
```

## 2. C（w32api）でビルド

同梱サンプル `share/wince-toolchain/samples/c-gui`
（w32apiの `windows.h` / `commctrl.h` / `winsock2.h` /
`tchar.h`、窓を開いて結果ファイルを書いて終了）:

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

要点:

- `-I"$WINCE_W32API/include"` を付けるとw32apiヘッダが
  sysrootの最小 `windows.h` より先に読まれます。付けなければ
  sysroot側の最小面（libc中心）になります。
- `-L"$WINCE_W32API/lib"` ＋ `-l<name>` がw32api import lib
  です（`libcoredll.a` / `libcommctrl.a` / `libws2.a` /
  `libwinsock.a` / `libole32.a` / `libaygshell.a` 等）。
  デスクトップ名の別名として `libuser32.a` / `libgdi32.a` /
  `libkernel32.a` / `libadvapi32.a`（実体はcoredll）、
  `libcomctl32.a`（commctrl）、`libcomdlg32.a`（commdlg）、
  `libws2_32.a`（ws2＋IPv6定数）も置いてあります。
  GUID定数用に `libuuid.a` / `libshell32.a`、
  `liblargeint.a` もあります。
- w32api import lib経由の結び付きは名前importです
  （`.def` にordinalが無いため）。実測ではcoredll/commctrl/ws2
  の名前importがQEMU上の端末イメージで解決し、GUIアプリが
  動いています。ただし全DLL・全関数で名前輸出がある保証は
  ありません。ordinal importが要る場合は生成SDKのlibを
  先に `-L` してください（5章。ヘッダはw32apiのままでも、
  生成ヘッダでも構いませんが、混ぜないこと）。
- WinCEはUnicodeのみです。w32api側で `UNICODE` / `_UNICODE`
  と `_WIN32_IE=0x0600` が既定で有効になります
  （`W32API_NO_UNICODE_DEFAULT` で解除可）。`__CEGCC__` は
  定義しないでください（`windows.h` が `winsock2.h` を
  自動includeしなくなります）。
- 入口は `-mwindows` で `WinMain(HINSTANCE,HINSTANCE,LPWSTR,int)`、
  無ければ `main(int,char**)`（argvはUTF-8化）です。
  subsystemはどちらもWINDOWS_CE_GUI（6.0）です。
- ヘッダがあることは、そのDLLが対象デバイスに存在すること
  を意味しません（例: `aygshell.h` はコンパイルできても、
  デバイスにaygshellが無ければ起動しません）。
- clangは `-mwin32` / `-mthreads` を受け付けます
  （CeGCC系ビルドスクリプトの互換用。pthreadはlibcに内蔵）。
  リソースコンパイルは `llvm-rc` が使えます。

w32apiを使わない素のCも同じsysrootで組めます。

```sh
clang --target=armv5te-unknown-wince -fuse-ld=lld \
  --sysroot="$WINCE_SYSROOT" hello.c -o hello.exe
```

## 3. C++でビルド

同梱サンプル `share/wince-toolchain/samples/cpp`
（w32api＋libc++、例外/RTTI/STL、窓を開いて結果ファイルを
書いて終了）:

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

libc++ / libc++abi / libunwindはsysrootに静的ライブラリで
入っており、例外・RTTI・STL・filesystem・threadが使えます。
MSVC ABIで組みたい場合はsysrootを
`$WINCE_TOOLCHAIN/sysroot/armv5te-unknown-wince-msvc` に
切り替えます（w32apiはItanium sysroot側にだけ置いてあり、
MSVC sysrootとの組み合わせは未検証です）。

## 4. Rustでビルド

同梱サンプル `share/wince-toolchain/samples/hello-std`
（stdのみ、生成SDK不要）:

```sh
cp -a "$WINCE_TOOLCHAIN/share/wince-toolchain/samples/hello-std" ~/hello-std
cd ~/hello-std
wince-kit-integrate --project .     # .cargo/config.toml を書く（linker/sysroot）
cargo build --release               # targetはconfigで既定化済み
ls target/armv5te-unknown-wince/release/hello-std.exe
```

自分のプロジェクトでも同じです。`cargo new` して
`wince-kit-integrate --project .` を1回実行すれば、
`.cargo/config.toml` に次が書かれ、以後は
`cargo build --release` だけでWinCE向けexeが出ます
（build script・proc-macroもホスト用に通常どおり動きます）。

```toml
[target.armv5te-unknown-wince]
linker = "<prefix>/bin/clang"
rustflags = ["-C", "link-arg=-fuse-ld=lld",
             "-C", "link-arg=--sysroot=<prefix>/sysroot/armv5te-unknown-wince"]
[build]
target = "armv5te-unknown-wince"
```

DLLは通常のcdylibです。ordinal exportが要る場合は `.def` を
link-argで渡します（名前exportが既定）。

```sh
# Cargo.toml: [lib] crate-type = ["cdylib"]
# .def 例: LIBRARY mydll / EXPORTS / my_func @1
RUSTFLAGS="-C link-arg=/path/to/mydll.def" cargo build --release
```

Rustからw32apiのimport libを直接リンクすることもできます
（`#[link(name = "coredll")]` 等＋ `-L` をrustflagsへ）。
ただし型宣言は自分で書く必要があります。デバイス全APIの
型付きバインディングが要る場合は生成SDK経由（5章）です。

## 5. フル構成: 生成SDKの組み込み（任意）

### 5.1 sdk-generatorで自分のemmcからSDKを生成する

sdk-generatorは別配布です（ライセンス・依存の関係で
同梱しません）。事前準備として、フル構成のanalyzeには
RetDec（PATHに置く）、clang、mtools、Rustが要ります。
手順の骨子:

```sh
git clone https://github.com/samusun343-ai/brain-sdk-generator && cd brain-sdk-generator
cargo build --release
# RetDecをPATHへ（例: ~/opt/bin/retdec-decompiler がある場合）
export PATH="$HOME/opt/bin:$PATH"
./target/release/wince-analyzer analyze path/to/emmc.img --out kit-run
# 生成キット: kit-run/kit/include/*.h と kit-run/kit/def/*.def
ls kit-run/kit/include | head; ls kit-run/kit/def | head
```

生成キットは自分のデバイス専用です。公開・再配布しないで
ください。

### 5.2 ツールチェーンへ組み込む（ローカル生成）

```sh
cd ~/my-app   # cargoプロジェクト
wince-kit-integrate \
  --sdk /path/to/kit-run/kit \
  --out ~/wince-kit-local \
  --project .
```

これで次がローカルに生成されます（ツールチェーン本体には
何も書き込みません）。

- `~/wince-kit-local/lib/<module>.lib` … 全モジュールの
  import lib（同梱llvm-dlltoolでdefから生成、ordinal import保持）
- `~/wince-kit-local/bindings/` … Rust FFIバインディング
  クレート `wince-kit`。モジュールごとにcargo feature
  （例 `coredll`）。型は生成ヘッダの推論型を機械的に写した
  もの（DWORD=u32、LPVOID=*mut c_void等）で、元の
  Cプロトタイプと推論根拠コメントがdocコメントに残ります。
  カーネル空間の宣言は `#[deprecated]`。可変長・データ輸出・
  ordinal定数（`wince_kit::coredll::ordinals`）含む。
- `~/wince-kit-local/kit.json` … 生成記録（モジュール数、
  関数数、defのsha256等。SDK自体のコピーは含みません）
- `./.cargo/config.toml` … linker/sysrootに加え `-L<out>/lib`

コマンドが最後に表示する依存行を `Cargo.toml` の
`[dependencies]` へ追加します。使うモジュールだけfeatureで
有効化してください（全モジュール有効化はビルドが重く、
同名シンボルの衝突も招きます）。

```toml
[dependencies]
wince-kit = { path = "/home/you/wince-kit-local/bindings", features = ["coredll"] }
```

一部モジュールだけ組み込む場合は `--modules coredll,ws2`。
既存の `.cargo/config.toml` がある場合は上書きせず止まります。
`--force` で上書き（`.bak` を残します）。

### 5.3 デバイスAPIを使う（GUIサンプル）

同梱 `samples/gui-window` は、生成バインディング経由で
WinCE標準コントロール（STATIC/BUTTON）の古典的な窓を
開くサンプルです。

```sh
cp -a "$WINCE_TOOLCHAIN/share/wince-toolchain/samples/gui-window" ~/gui-window
cd ~/gui-window
wince-kit-integrate --sdk /path/to/kit-run/kit --out ~/wince-kit-local \
  --modules coredll --project .
# 表示された wince-kit 依存行で Cargo.toml のプレースホルダを置き換える
cargo build --release
ls target/armv5te-unknown-wince/release/gui-window.exe
```

推論型は本来の署名より粗いことがあります（例:
CreateWindowExWの座標引数がLPVOID/DWORD等）。その場合は
サンプルのようにキャストで合わせてください。型が合わない
こと自体は、生成キット側の推論の確度表示（docコメント）で
判断できます。

C/C++から生成ヘッダを使う場合は、w32apiの `-I` を外して
生成キットのincludeとimport libを足します（混ぜない）。

```sh
clang --target=armv5te-unknown-wince -fuse-ld=lld \
  --sysroot="$WINCE_SYSROOT" \
  -I/path/to/kit-run/kit/include \
  app.c ~/wince-kit-local/lib/coredll.lib -o app.exe
```

w32apiヘッダ＋生成SDK import lib（ordinal）という組み合わせ
も可能です。その場合は `-I"$WINCE_W32API/include"` のまま、
`-L` は生成SDK側を先に置き、`-lcoredll` 等がそちらで
解決されるようにします。

## 6. QEMU / 実機で確認する

exeは通常のWinCE PEです。実機ではSDカード等へコピーして
起動します。同梱サンプルは結果を
`\Storage Card\RESULT-*.TXT` へ書くので、画面が無くても
成否を確認できます（`pass=1` が成功）。

QEMUで確認する場合も同じで、SDイメージへexeを入れて起動し、
結果ファイルを回収します。本プロジェクトの検証はこの方式
（QEMU pw-aj2、結果ファイル＋スクリーンショット）で行って
います。QEMUハーネス自体はツールチェーンに同梱されません。
実機は未検証です。

注意（契約として明記する意味論のずれ）:

- 壁時計はデバイス時計依存（epochが2002年相当の個体あり）。
  `Instant` の経過時間は正常です。
- パスにドライブ文字・UNCはありません。cwd/envはPOSIX層の
  エミュレーションです。コンソールは無く、stdoutは捕捉前提。
- forkはありません。Rustの `std::process::Command` は
  posix_spawn（CreateProcessW）で代替します。
- 権限・シグナル・ファイルロック等、POSIXとWinCE実態が
  ずれる面は互換層で補正し、補正しきれない差は契約として
  扱います。WinCE本来の意味論は `std::os::wince` 拡張側に
  あります。

## 7. 困ったとき

- `cargo` がlibsslで起動しない → env.shを読み直す。libsslは
  `<prefix>/lib` 同梱でrpath解決するはずです。古いglibcの
  ホストでは起動できない場合があります（glibc 2.39で実測）。
- `windows.h` の中身が想定と違う → `-I"$WINCE_W32API/include"`
  の有無と、生成キットのincludeが混ざっていないか確認。
  ヘッダはw32api・生成SDK・sysroot最小面のどれか1つです。
- リンクで `undefined symbol` → `-L` と `-l` の順序
  （ライブラリは使う側の後ろ）、使うモジュールのfeature
  （生成SDK時）、`.cargo/config.toml` の `-L<kit>/lib` を確認。
- 起動しない／DLLが見つからない → そのDLL・関数が対象
  デバイスに存在するか確認。w32apiヘッダの存在はデバイス側
  の存在を保証しません。名前importで解決しない関数がある
  場合は生成SDKのordinal import libへ切り替えてください。
- ツールチェーンやキットを移動した → env.shを読み直し、
  `wince-kit-integrate` を再実行（configは絶対パス）。
  `--force` が要る場合があります。
- 型のキャストが合わない（生成SDK時）→ バインディングの
  docコメントにある元プロトタイプと推論確度を見る。
- 版の組み合わせを確認したい →
  `share/wince-toolchain/VERSION`。rustc版×LLVM版は固定
  されており、混ぜて使うことは想定していません。

## 8. 検証状況

- この束（v1.100.1-dev.3）は、新規に展開した実物で43項目の
  検証（全ツールの起動、clangのビルド元コミット一致、target
  存在、MANIFEST一致、生成SDK混入ガード、C GUI（w32api）/
  C++ / Rust hello-stdのビルドとPE形式・import確認、
  `-mwin32`、POSIX拡張面ヘッダ
  （sys/event.h・mqueue.h・aio.h）の存在とkqueue/mq/aioの
  コンパイル+リンク）に全て合格しています（43/43）。
- この束でビルドしたC GUIサンプル（w32api名前import）は
  QEMU（pw-aj2）で実行し、自己診断8/8・pass=1を確認済みです。
  実機実行は未確認です。
- MSVC ABI sysrootとw32apiの組み合わせは未検証です。
- clangは `-mwin32` / `-mthreads` を受け付けます
  （CeGCC系ビルドスクリプトの互換用）。リソースコンパイルは
  `llvm-rc` が使えます。

## 9. ライセンス

`share/wince-toolchain/LICENSES.md` と `licenses/` を参照。
w32apiはpublic domain宣言（例外ファイルの表示保持が条件。
`licenses/w32api-README.w32api` と `licenses/w32api-NOTICE`）。
生成SDKとそこから生成したimport lib・バインディングは
このパッケージのライセンス対象外で、各自のデバイス専用です。
