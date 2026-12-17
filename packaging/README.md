# 梱包スクリプト

Releaseのtarballを作るためのスクリプトです。

- `make-cegcc-set.sh` — 既存のwince-rust束tarball＋w32api
  フォークcheckoutから、統合セット（LLVM＋Rust＋w32api、
  単一prefix）を生成します。生成SDK混入ガード、互換ツール
  別名なしガード、ライセンス本文必須チェック、サンプル
  リンクsmokeを内蔵しています。

  ```sh
  sh make-cegcc-set.sh --bundle <wince-rust束tar.xz> \
    --w32api <w32apiフォークcheckout> --out <出力dir>
  ```

  入力のwince-rust束は、RustフォークのCI artifactを
  `make-bundle.sh` で再梱包したものです。CI artifact
  （rust-stage1＋llvm-toolchain）が手元に無いと、この
  リポジトリだけからはtarballを再現できません。
  w32apiフォークは
  [samusun343-ai/w32api](https://github.com/samusun343-ai/w32api)
  の `wip` ブランチです。

- `make-bundle.sh` — CI artifact（tarball/zip/展開dir）から
  wince-rust束（rustc/cargo/clang/LLD/sysroot/std）を
  再梱包します。入力artifactが必要です。

- `wince-kit-integrate.py` — 束の `bin/wince-kit-integrate`
  の実体です。生成SDK（各自がemmc.imgからローカル生成）を
  import lib＋Rustバインディングとして組み込みます。
  python3のみ依存。

- `cegcc-set/` — 束に入るUSAGE/LICENSES/サンプルと、
  展開後検証スクリプト `verify-cegcc-set.sh` です。
  `make-cegcc-set.sh` はこのディレクトリを素材として
  読みます（スクリプトと同じ場所に置いてください）。

生成SDK（include/def）とsdk-generatorは、この梱包には
含まれません。
