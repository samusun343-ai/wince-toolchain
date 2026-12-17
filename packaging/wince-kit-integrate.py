#!/usr/bin/env python3
"""wince-kit-integrate: integrate a locally generated WinCE SDK kit
(include/ + def/) into the wince-rust toolchain, locally.

What it does (all output stays on this machine; nothing is uploaded
and the generated SDK is never copied into the toolchain bundle):

  1. import libraries: def/<module>.def -> <out>/lib/<module>.lib
     via the bundled llvm-dlltool (-m arm), ordinal imports preserved.
  2. Rust FFI bindings: include/<module>.h prototypes ->
     <out>/bindings/ , a cargo crate `wince-kit` with one module per
     DLL behind a cargo feature of the same (sanitized) name.
     Types are the kit's inferred types mapped mechanically
     (DWORD=u32, LPVOID=*mut c_void, ...); unknown types fall back
     to u32 / *mut c_void and are counted in kit.json.  The original
     C prototype is kept as a doc comment.  Kernel-space declarations
     (WINCE_KIT_KERNEL_DECL) become #[deprecated] in Rust.
  3. cargo configuration: with --project DIR, writes
     DIR/.cargo/config.toml (linker = bundled clang driver,
     -fuse-ld=lld, --sysroot=<bundle sysroot>, -L native=<out>/lib)
     and prints the Cargo.toml dependency line to add.

Without --sdk it only writes the cargo configuration (std-only
projects need no generated SDK).

Usage:
  wince-kit-integrate --toolchain PREFIX --sdk KITDIR --out OUTDIR \
      [--project DIR] [--modules coredll,ws2|all] [--force]
  wince-kit-integrate --toolchain PREFIX --project DIR [--force]

PREFIX is the unpacked bundle root (the directory containing bin/).
It may be omitted if this script lives in PREFIX/bin/ or the
environment variable WINCE_TOOLCHAIN is set.
"""
import argparse
import concurrent.futures
import hashlib
import json
import os
import re
import subprocess
import sys
from pathlib import Path

TARGET = "armv5te-unknown-wince"

# C type (as emitted by the kit generator) -> Rust type.
# Pointer-ness and const-ness are handled separately; entries here are
# the pointee / scalar mapping.  wchar_t is 2 bytes on this target.
SCALAR = {
    "void": "()",
    "char": "c_char", "signed char": "i8", "unsigned char": "u8",
    "short": "i16", "unsigned short": "u16",
    "int": "c_int", "unsigned int": "c_uint", "unsigned": "c_uint",
    "long": "c_long", "unsigned long": "c_ulong",
    "long long": "i64", "unsigned long long": "u64",
    "float": "f32", "double": "f64",
    "DWORD": "u32", "BOOL": "i32", "BYTE": "u8", "WORD": "u16",
    "WCHAR": "u16", "CHAR": "c_char", "UINT": "c_uint", "INT": "c_int",
    "LONG": "c_long", "ULONG": "c_ulong", "SHORT": "i16",
    "USHORT": "u16", "HANDLE": "*mut c_void", "HMODULE": "*mut c_void",
    "HWND": "*mut c_void", "HINSTANCE": "*mut c_void",
    "HDC": "*mut c_void", "HICON": "*mut c_void", "HMENU": "*mut c_void",
    "HCURSOR": "*mut c_void", "HBRUSH": "*mut c_void",
    "HFONT": "*mut c_void", "HBITMAP": "*mut c_void",
    "WPARAM": "usize", "LPARAM": "isize", "LRESULT": "isize",
    "SIZE_T": "usize", "size_t": "usize", "LPVOID": "*mut c_void",
    "LPCVOID": "*const c_void", "PVOID": "*mut c_void",
    "LPSTR": "*mut c_char", "LPCSTR": "*const c_char",
    "LPWSTR": "*mut u16", "LPCWSTR": "*const u16",
    "LPTSTR": "*mut u16", "LPCTSTR": "*const u16",
    "LPDWORD": "*mut u32", "LPBOOL": "*mut i32", "LPBYTE": "*mut u8",
    "LPWORD": "*mut u16", "PUCHAR": "*mut u8", "PULONG": "*mut c_ulong",
    "PDWORD": "*mut u32", "PBOOL": "*mut i32",
}
RUST_KEYWORDS = {
    "as", "async", "await", "break", "const", "continue", "crate",
    "dyn", "else", "enum", "extern", "false", "fn", "for", "if",
    "impl", "in", "let", "loop", "match", "mod", "move", "mut",
    "pub", "ref", "return", "self", "Self", "static", "struct",
    "super", "trait", "true", "type", "unsafe", "use", "where",
    "while",
}
IDENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
RUNTIME_SYMBOLS = {
    "memset", "memcpy", "memmove", "memcmp", "strlen", "strcmp",
    "strcpy", "malloc", "free", "calloc", "realloc", "abort",
}


def rust_ident(name):
    if name in RUST_KEYWORDS:
        return "r#" + name
    return name


def map_type(ctype, stats):
    """Map one C type string to a Rust type string."""
    t = " ".join(ctype.strip().split())
    if t in SCALAR:
        return SCALAR[t]
    # Pointer types: "const X *", "X *", "void *", ...
    m = re.match(r"^(const\s+)?(.+?)\s*\*$", t)
    if m:
        const, base = m.group(1), m.group(2).strip()
        inner = SCALAR.get(base)
        if inner is None or inner.startswith("*"):
            inner = "c_void"
            if base not in ("void",):
                stats["unknown_pointee"] += 1
        if inner == "()":
            inner = "c_void"
        return ("*const " if const else "*mut ") + inner
    if t.startswith("const "):
        return map_type(t[6:], stats)
    # Heuristics for kit typedefs not in the table: LP*/P*/H* handles
    # and pointers are pointer-sized; everything else is a DWORD-sized
    # scalar in the generated kit's type surface.
    if re.match(r"^(LP|P|H)[A-Z]", t):
        stats["heuristic_pointer"] += 1
        return "*mut c_void"
    stats["unknown_scalar"] += 1
    return "u32"


def parse_header(path):
    """Yield (kind, name, ret, params, kernel, comment) per declaration.

    kind is 'fn' or 'data'.  Only the generator's one-line
    `extern ...;` form is parsed; anything else is counted skipped.
    """
    decls, skipped = [], 0
    pending_comment = ""
    for raw in path.read_text(errors="replace").splitlines():
        line = raw.strip()
        if line.startswith("/* INFERRED") or line.startswith("/* UNKNOWN"):
            pending_comment = line.strip("/* ").rstrip("*/").strip()
            continue
        if not line.startswith("extern ") or not line.endswith(";"):
            continue
        body = line[len("extern "):-1].strip()
        kernel = "WINCE_KIT_KERNEL_DECL" in body
        body = body.replace("WINCE_KIT_KERNEL_DECL", "").strip()
        # Data export: `unsigned char Name[]`
        m = re.match(r"^(.+?)\s+([A-Za-z_][A-Za-z0-9_]*)\[\]$", body)
        if m:
            decls.append(("data", m.group(2), m.group(1), [], kernel,
                          pending_comment))
            pending_comment = ""
            continue
        m = re.match(r"^(.+?)\s*([A-Za-z_][A-Za-z0-9_]*)\s*\((.*)\)$", body)
        if not m:
            skipped += 1
            pending_comment = ""
            continue
        ret, name, params = m.group(1).strip(), m.group(2), m.group(3).strip()
        plist = []
        if params and params != "void":
            for p in params.split(","):
                p = p.strip()
                if p == "...":
                    plist.append(("...", "..."))
                    continue
                pm = re.match(r"^(.+?)\s+([A-Za-z_][A-Za-z0-9_]*)$", p)
                if pm:
                    plist.append((pm.group(2), pm.group(1).strip()))
                elif re.match(r"^(.+?)\s*\*$", p):
                    plist.append(("", p))
                else:
                    plist.append(("", p))
        decls.append(("fn", name, ret, plist, kernel, pending_comment))
        pending_comment = ""
    return decls, skipped


def parse_def(path):
    """Return (library_name, [(name, ordinal_or_None, noname)])."""
    library, exports = None, []
    in_exports = False
    for raw in path.read_text(errors="replace").splitlines():
        line = raw.strip()
        if not line or line.startswith(";"):
            continue
        if line.upper().startswith("LIBRARY"):
            library = line.split(None, 1)[1].strip().strip('"')
            continue
        if line.upper() == "EXPORTS":
            in_exports = True
            continue
        if not in_exports:
            continue
        parts = line.split()
        name = parts[0].split("=")[0]
        ordinal, noname = None, False
        for tok in parts[1:]:
            if tok.startswith("@"):
                try:
                    ordinal = int(tok[1:])
                except ValueError:
                    pass
            elif tok.upper() == "NONAME":
                noname = True
        exports.append((name, ordinal, noname))
    return library, exports


def feature_name(module):
    return re.sub(r"[^A-Za-z0-9_-]", "-", module).lower()


def gen_module_rs(module, decls, ordinals, stats):
    lines = [
        f"// FFI bindings for `{module}` (generated locally by",
        "// wince-kit-integrate from your generated SDK headers;",
        "// do not redistribute: device-specific).",
        "#[allow(unused_imports)]",
        "use std::ffi::{c_char, c_int, c_long, c_uint, c_ulong, c_void};",
        "",
    ]
    seen = set()
    body = []
    for kind, name, ret, params, kernel, comment in decls:
        if not IDENT.match(name):
            stats["skipped_bad_name"] += 1
            continue
        if name in seen:
            stats["skipped_duplicate"] += 1
            continue
        seen.add(name)
        if comment:
            body.append(f"    /// {comment}")
        if kernel:
            body.append(
                '    #[deprecated(note = "kernel-space module export: '
                'not callable from user mode")]')
            stats["kernel_decls"] += 1
        if kind == "data":
            body.append(f"    pub static {rust_ident(name)}: u8;")
            stats["data"] += 1
            continue
        args = []
        for i, (pname, ptype) in enumerate(params):
            if ptype == "...":
                args.append("...")
                stats["variadic"] += 1
                continue
            aname = pname if IDENT.match(pname or "") else f"a{i}"
            args.append(f"{rust_ident(aname)}: {map_type(ptype, stats)}")
        if name in RUNTIME_SYMBOLS:
            body.append("    #[allow(invalid_runtime_symbol_definitions)]")
        rtype = map_type(ret, stats)
        ret_s = "" if rtype == "()" else f" -> {rtype}"
        body.append(
            f"    pub fn {rust_ident(name)}({', '.join(args)}){ret_s};")
        stats["functions"] += 1
    lines.append('unsafe extern "C" {')
    lines.extend(body)
    lines.append("}")
    # Ordinal constants from the .def (useful for NONAME exports).
    ord_lines = []
    seen_o = set()
    for name, ordinal, _noname in ordinals:
        if ordinal is None or not IDENT.match(name) or name in seen_o:
            continue
        seen_o.add(name)
        ord_lines.append(
            f"    pub const {rust_ident(name)}: u32 = {ordinal};")
    if ord_lines:
        lines += ["", "/// Export ordinals from the generated .def.",
                  "pub mod ordinals {"]
        lines += ord_lines
        lines.append("}")
    return "\n".join(lines) + "\n"


def find_toolchain(arg):
    cands = []
    if arg:
        cands.append(Path(arg))
    if os.environ.get("WINCE_TOOLCHAIN"):
        cands.append(Path(os.environ["WINCE_TOOLCHAIN"]))
    here = Path(__file__).resolve()
    if here.parent.name == "bin":
        cands.append(here.parent.parent)
    for c in cands:
        if (c / "bin" / "clang").exists() or \
           (c / "llvm-toolchain" / "bin" / "clang").exists():
            return c.resolve()
    sys.exit("error: toolchain prefix not found; pass --toolchain PREFIX "
             "(the unpacked bundle root containing bin/)")


def toolchain_paths(prefix):
    """Support both the final bundle layout and a raw CI artifact
    bundle (rust-stage1/ + llvm-toolchain/)."""
    if (prefix / "bin" / "clang").exists():
        return {
            "clang": prefix / "bin" / "clang",
            "dlltool": prefix / "bin" / "llvm-dlltool",
            "sysroot": prefix / "sysroot" / TARGET,
            "layout": "bundle",
        }
    lt = prefix / "llvm-toolchain"
    return {
        "clang": lt / "bin" / "clang",
        "dlltool": lt / "bin" / "llvm-dlltool",
        "sysroot": lt / TARGET,
        "layout": "ci-artifact",
    }


def write_cargo_config(project, paths, kit_lib, force):
    cfg_dir = project / ".cargo"
    cfg = cfg_dir / "config.toml"
    rustflags = [
        '"-C", "link-arg=-fuse-ld=lld"',
        f'"-C", "link-arg=--sysroot={paths["sysroot"]}"',
    ]
    if kit_lib is not None:
        rustflags.append(f'"-C", "link-arg=-L{kit_lib}"')
    content = (
        "# Generated by wince-kit-integrate. Absolute paths: re-run\n"
        "# the integrator after moving the toolchain or the kit.\n"
        f"[target.{TARGET}]\n"
        f'linker = "{paths["clang"]}"\n'
        "rustflags = [" + ", ".join(rustflags) + "]\n"
        "\n[build]\n"
        f'target = "{TARGET}"\n'
    )
    if cfg.exists() and not force:
        if cfg.read_text(errors="replace") == content:
            print(f"cargo config unchanged: {cfg}")
            return cfg
        sys.exit(f"error: {cfg} exists and differs; "
                 "re-run with --force to overwrite (a .bak is kept)")
    cfg_dir.mkdir(parents=True, exist_ok=True)
    if cfg.exists():
        cfg.replace(cfg.with_suffix(".toml.bak"))
    cfg.write_text(content)
    print(f"wrote {cfg}")
    return cfg


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--toolchain", help="unpacked bundle prefix")
    ap.add_argument("--sdk", help="generated SDK kit dir (include/ + def/)")
    ap.add_argument("--out", help="local output dir for lib/ + bindings/")
    ap.add_argument("--project", help="cargo project dir to configure")
    ap.add_argument("--modules", default="all",
                    help="'all' or comma-separated module names")
    ap.add_argument("--force", action="store_true",
                    help="overwrite an existing .cargo/config.toml")
    args = ap.parse_args()

    prefix = find_toolchain(args.toolchain)
    paths = toolchain_paths(prefix)
    for key in ("clang", "dlltool", "sysroot"):
        if not paths[key].exists():
            sys.exit(f"error: {key} not found: {paths[key]}")
    print(f"toolchain: {prefix} ({paths['layout']} layout)")

    kit_lib = None
    manifest = {"target": TARGET, "toolchain": str(prefix),
                "layout": paths["layout"]}
    if args.sdk:
        if not args.out:
            sys.exit("error: --sdk needs --out OUTDIR")
        sdk = Path(args.sdk).resolve()
        out = Path(args.out).resolve()
        inc, defdir = sdk / "include", sdk / "def"
        if not inc.is_dir() or not defdir.is_dir():
            sys.exit(f"error: {sdk} must contain include/ and def/")
        defs = {p.stem: p for p in sorted(defdir.glob("*.def"))
                if p.stem != "ALL"}
        if args.modules == "all":
            modules = sorted(defs)
        else:
            modules = [m.strip() for m in args.modules.split(",") if m.strip()]
            missing = [m for m in modules if m not in defs]
            if missing:
                sys.exit(f"error: no .def for module(s): {missing} "
                         f"(have {len(defs)} modules)")
        (out / "lib").mkdir(parents=True, exist_ok=True)
        (out / "bindings" / "src").mkdir(parents=True, exist_ok=True)
        kit_lib = out / "lib"

        # 1. import libraries (parallel dlltool)
        def make_lib(module):
            lib = out / "lib" / f"{module}.lib"
            r = subprocess.run(
                [str(paths["dlltool"]), "-m", "arm", "-d",
                 str(defs[module]), "-l", str(lib)],
                capture_output=True, text=True)
            return module, r.returncode, (r.stderr or r.stdout).strip()
        failures = []
        with concurrent.futures.ThreadPoolExecutor(max_workers=8) as ex:
            for module, rc, err in ex.map(make_lib, modules):
                if rc != 0:
                    failures.append((module, err[:200]))
        print(f"import libs: {len(modules) - len(failures)}/{len(modules)} "
              f"-> {kit_lib}")
        for module, err in failures:
            print(f"  FAILED {module}: {err}")

        # 2. Rust bindings crate
        stats = {"functions": 0, "data": 0, "variadic": 0,
                 "kernel_decls": 0, "skipped_duplicate": 0,
                 "skipped_bad_name": 0, "unknown_scalar": 0,
                 "unknown_pointee": 0, "heuristic_pointer": 0,
                 "headers_missing": 0, "unparsed_lines": 0}
        lib_rs = [
            "//! Locally generated WinCE SDK FFI bindings (wince-kit).",
            "//! Generated by wince-kit-integrate from a locally",
            "//! generated SDK. Device-specific: do not redistribute.",
            "//! Enable one cargo feature per DLL you use, e.g.",
            '//! `wince-kit = { path = "...", features = ["coredll"] }`.',
            "// Inferred signatures of runtime symbols (memset etc.)",
            "// may differ from the exact runtime signature:",
            "#![allow(invalid_runtime_symbol_definitions)]",
            "",
        ]
        features = []
        build_rs_cases = []
        # Header lookup is case-insensitive (Shlwapi.h vs shlwapi.def)
        # with one known alias: the kit names ws2's header winsock2.h.
        header_by_lower = {p.stem.lower(): p for p in inc.glob("*.h")}
        header_alias = {"ws2": "winsock2"}
        for module in modules:
            feat = feature_name(module)
            features.append(feat)
            header = header_by_lower.get(
                header_alias.get(module, module).lower(),
                inc / f"{module}.h")
            _library, ordinals = parse_def(defs[module])
            if header.exists():
                decls, skipped = parse_header(header)
                stats["unparsed_lines"] += skipped
            else:
                decls = []
                stats["headers_missing"] += 1
            src = gen_module_rs(module, decls, ordinals, stats)
            (out / "bindings" / "src" / f"{feat.replace('-', '_')}.rs") \
                .write_text(src)
            lib_rs.append(f'#[cfg(feature = "{feat}")]')
            lib_rs.append("#[allow(non_snake_case, non_camel_case_types, "
                          "dead_code, deprecated, non_upper_case_globals)]")
            lib_rs.append(
                f'pub mod {feat.replace("-", "_")} '
                f'{{ include!("{feat.replace("-", "_")}.rs"); }}')
            build_rs_cases.append((feat, module))
        (out / "bindings" / "src" / "lib.rs").write_text(
            "\n".join(lib_rs) + "\n")
        feat_lines = "\n".join(f'{f} = []' for f in features)
        (out / "bindings" / "Cargo.toml").write_text(
            "# Generated locally by wince-kit-integrate; device-specific,\n"
            "# do not redistribute.\n"
            "[package]\n"
            'name = "wince-kit"\n'
            'version = "0.1.0"\n'
            'edition = "2021"\n\n'
            "[features]\n"
            "default = []\n" + feat_lines + "\n")
        cases = "\n".join(
            f'    if std::env::var_os("CARGO_FEATURE_{f.upper().replace("-", "_")}").is_some() '
            f'{{ println!("cargo:rustc-link-lib={m}"); }}'
            for f, m in build_rs_cases)
        (out / "bindings" / "build.rs").write_text(
            "// Link the import library of each enabled module.\n"
            "// The search path (-L<kit>/lib) comes from the project's\n"
            "// .cargo/config.toml written by wince-kit-integrate.\n"
            "fn main() {\n" + cases + "\n}\n")
        print(f"bindings: {stats['functions']} functions, "
              f"{stats['data']} data, {stats['variadic']} variadic, "
              f"{stats['kernel_decls']} kernel-deprecated "
              f"in {len(modules)} modules -> {out / 'bindings'}")

        # Provenance manifest (hashes of the SDK inputs, no SDK copy).
        def sha(p):
            return hashlib.sha256(p.read_bytes()).hexdigest()
        manifest.update({
            "sdk": str(sdk), "out": str(out), "modules": modules,
            "import_lib_failures": [m for m, _ in failures],
            "binding_stats": stats,
            "def_sha256": {m: sha(defs[m]) for m in modules},
        })
        (out / "kit.json").write_text(json.dumps(manifest, indent=1) + "\n")
        print(f"manifest: {out / 'kit.json'}")
        if failures:
            print("warning: some import libraries failed (see above)")

    if args.project:
        project = Path(args.project).resolve()
        if not (project / "Cargo.toml").exists():
            sys.exit(f"error: {project}/Cargo.toml not found")
        write_cargo_config(project, paths, kit_lib, args.force)
        if kit_lib is not None:
            feats = modules if args.modules != "all" else ["coredll"]
            feat_s = ", ".join(f'"{feature_name(m)}"' for m in feats)
            print("add to Cargo.toml [dependencies]:")
            print(f'  wince-kit = {{ path = "{Path(args.out).resolve()}/bindings", '
                  f"features = [{feat_s}] }}")
    if not args.sdk and not args.project:
        ap.error("nothing to do: pass --sdk/--out and/or --project")
    return 0


if __name__ == "__main__":
    sys.exit(main())
