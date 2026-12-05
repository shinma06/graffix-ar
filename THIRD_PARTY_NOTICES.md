# 第三者ソフトウェア

`scripts/pdd/` の 4 ファイルは pdd-kit v1.0.0（commit `216c2d497bc20c30356ea6ea21b927f45cf4ece6`）から収録した。プロジェクト固有の設定・変異・証明意図は `docs/pdd/` にある。[配布元](https://github.com/shinma06/pdd-kit/tree/v1.0.0)

MIT License

Copyright (c) 2026 The pdd-kit authors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

## Rust クレート

下表は `core/Cargo.lock` に固定した外部クレート（ビルド・テスト・ターゲット固有の依存を含む）と、各版の Cargo マニフェストのライセンス表記。`/` は旧形式の選択表記。クレート名のリンクから該当版の配布物を参照できる。

| クレート | バージョン | ライセンス |
|---|---|---|
| [ahash](https://crates.io/crates/ahash/0.8.16) | 0.8.16 | `MIT OR Apache-2.0` |
| [anstyle](https://crates.io/crates/anstyle/1.0.14) | 1.0.14 | `MIT OR Apache-2.0` |
| [anyhow](https://crates.io/crates/anyhow/1.0.104) | 1.0.104 | `MIT OR Apache-2.0` |
| [ascii](https://crates.io/crates/ascii/1.1.0) | 1.1.0 | `Apache-2.0 OR MIT` |
| [askama](https://crates.io/crates/askama/0.16.1) | 0.16.1 | `MIT OR Apache-2.0` |
| [askama_derive](https://crates.io/crates/askama_derive/0.16.1) | 0.16.1 | `MIT OR Apache-2.0` |
| [askama_macros](https://crates.io/crates/askama_macros/0.16.1) | 0.16.1 | `MIT OR Apache-2.0` |
| [askama_parser](https://crates.io/crates/askama_parser/0.16.1) | 0.16.1 | `MIT OR Apache-2.0` |
| [autocfg](https://crates.io/crates/autocfg/1.5.1) | 1.5.1 | `Apache-2.0 OR MIT` |
| [basic-toml](https://crates.io/crates/basic-toml/0.1.10) | 0.1.10 | `MIT OR Apache-2.0` |
| [bitflags](https://crates.io/crates/bitflags/2.13.2) | 2.13.2 | `MIT OR Apache-2.0` |
| [bumpalo](https://crates.io/crates/bumpalo/3.20.4) | 3.20.4 | `MIT OR Apache-2.0` |
| [bytes](https://crates.io/crates/bytes/1.12.1) | 1.12.1 | `MIT` |
| [camino](https://crates.io/crates/camino/1.2.6) | 1.2.6 | `MIT OR Apache-2.0` |
| [cargo-platform](https://crates.io/crates/cargo-platform/0.3.3) | 0.3.3 | `MIT OR Apache-2.0` |
| [cargo_metadata](https://crates.io/crates/cargo_metadata/0.23.1) | 0.23.1 | `MIT` |
| [cfg-if](https://crates.io/crates/cfg-if/1.0.5) | 1.0.5 | `MIT OR Apache-2.0` |
| [chacha20](https://crates.io/crates/chacha20/0.10.2) | 0.10.2 | `MIT OR Apache-2.0` |
| [choice](https://crates.io/crates/choice/0.0.2) | 0.0.2 | `MIT` |
| [chunked_transfer](https://crates.io/crates/chunked_transfer/1.5.0) | 1.5.0 | `MIT OR Apache-2.0` |
| [clap](https://crates.io/crates/clap/4.6.7) | 4.6.7 | `MIT OR Apache-2.0` |
| [clap_builder](https://crates.io/crates/clap_builder/4.6.7) | 4.6.7 | `MIT OR Apache-2.0` |
| [clap_derive](https://crates.io/crates/clap_derive/4.6.7) | 4.6.7 | `MIT OR Apache-2.0` |
| [clap_lex](https://crates.io/crates/clap_lex/1.1.1) | 1.1.1 | `MIT OR Apache-2.0` |
| [convert_case](https://crates.io/crates/convert_case/0.4.0) | 0.4.0 | `MIT` |
| [core_detect](https://crates.io/crates/core_detect/1.0.0) | 1.0.0 | `MIT/Apache-2.0` |
| [cpufeatures](https://crates.io/crates/cpufeatures/0.3.1) | 0.3.1 | `MIT OR Apache-2.0` |
| [crossbeam-utils](https://crates.io/crates/crossbeam-utils/0.8.23) | 0.8.23 | `MIT OR Apache-2.0` |
| [dashmap](https://crates.io/crates/dashmap/6.2.1) | 6.2.1 | `MIT` |
| [equivalent](https://crates.io/crates/equivalent/1.0.3) | 1.0.3 | `Apache-2.0 OR MIT` |
| [errno](https://crates.io/crates/errno/0.3.15) | 0.3.15 | `MIT OR Apache-2.0` |
| [fastrand](https://crates.io/crates/fastrand/2.5.0) | 2.5.0 | `Apache-2.0 OR MIT` |
| [fs-err](https://crates.io/crates/fs-err/3.3.2) | 3.3.2 | `MIT OR Apache-2.0` |
| [getrandom](https://crates.io/crates/getrandom/0.3.4) | 0.3.4 | `MIT OR Apache-2.0` |
| [getrandom](https://crates.io/crates/getrandom/0.4.3) | 0.4.3 | `MIT OR Apache-2.0` |
| [glob](https://crates.io/crates/glob/0.3.4) | 0.3.4 | `MIT OR Apache-2.0` |
| [goblin](https://crates.io/crates/goblin/0.8.2) | 0.8.2 | `MIT` |
| [hashbrown](https://crates.io/crates/hashbrown/0.14.5) | 0.14.5 | `MIT OR Apache-2.0` |
| [hashbrown](https://crates.io/crates/hashbrown/0.17.1) | 0.17.1 | `MIT OR Apache-2.0` |
| [heck](https://crates.io/crates/heck/0.5.0) | 0.5.0 | `MIT OR Apache-2.0` |
| [httpdate](https://crates.io/crates/httpdate/1.0.3) | 1.0.3 | `MIT OR Apache-2.0` |
| [id-set](https://crates.io/crates/id-set/0.2.2) | 0.2.2 | `MIT/Apache-2.0` |
| [indexmap](https://crates.io/crates/indexmap/2.14.2) | 2.14.2 | `Apache-2.0 OR MIT` |
| [itoa](https://crates.io/crates/itoa/1.0.19) | 1.0.19 | `MIT OR Apache-2.0` |
| [js-sys](https://crates.io/crates/js-sys/0.3.107) | 0.3.107 | `MIT OR Apache-2.0` |
| [libc](https://crates.io/crates/libc/0.2.191) | 0.2.191 | `MIT OR Apache-2.0` |
| [linux-raw-sys](https://crates.io/crates/linux-raw-sys/0.12.1) | 0.12.1 | `Apache-2.0 WITH LLVM-exception OR Apache-2.0 OR MIT` |
| [lock_api](https://crates.io/crates/lock_api/0.4.14) | 0.4.14 | `MIT OR Apache-2.0` |
| [log](https://crates.io/crates/log/0.4.35) | 0.4.35 | `MIT OR Apache-2.0` |
| [memchr](https://crates.io/crates/memchr/2.8.3) | 2.8.3 | `Unlicense OR MIT` |
| [minimal-lexical](https://crates.io/crates/minimal-lexical/0.2.1) | 0.2.1 | `MIT/Apache-2.0` |
| [nohash-hasher](https://crates.io/crates/nohash-hasher/0.2.0) | 0.2.0 | `Apache-2.0 OR MIT` |
| [nom](https://crates.io/crates/nom/7.1.3) | 7.1.3 | `MIT` |
| [num-traits](https://crates.io/crates/num-traits/0.2.19) | 0.2.19 | `MIT OR Apache-2.0` |
| [once_cell](https://crates.io/crates/once_cell/1.21.4) | 1.21.4 | `MIT OR Apache-2.0` |
| [parking_lot](https://crates.io/crates/parking_lot/0.12.5) | 0.12.5 | `MIT OR Apache-2.0` |
| [parking_lot_core](https://crates.io/crates/parking_lot_core/0.9.12) | 0.9.12 | `MIT OR Apache-2.0` |
| [percent-encoding](https://crates.io/crates/percent-encoding/2.3.2) | 2.3.2 | `MIT OR Apache-2.0` |
| [plain](https://crates.io/crates/plain/0.2.3) | 0.2.3 | `MIT/Apache-2.0` |
| [ppv-lite86](https://crates.io/crates/ppv-lite86/0.2.21) | 0.2.21 | `MIT OR Apache-2.0` |
| [proc-macro2](https://crates.io/crates/proc-macro2/1.0.107) | 1.0.107 | `MIT OR Apache-2.0` |
| [proptest](https://crates.io/crates/proptest/1.12.0) | 1.12.0 | `MIT OR Apache-2.0` |
| [quote](https://crates.io/crates/quote/1.0.47) | 1.0.47 | `MIT OR Apache-2.0` |
| [r-efi](https://crates.io/crates/r-efi/5.3.0) | 5.3.0 | `MIT OR Apache-2.0 OR LGPL-2.1-or-later` |
| [r-efi](https://crates.io/crates/r-efi/6.0.0) | 6.0.0 | `MIT OR Apache-2.0 OR LGPL-2.1-or-later` |
| [rand](https://crates.io/crates/rand/0.9.5) | 0.9.5 | `MIT OR Apache-2.0` |
| [rand](https://crates.io/crates/rand/0.10.4) | 0.10.4 | `MIT OR Apache-2.0` |
| [rand_chacha](https://crates.io/crates/rand_chacha/0.9.0) | 0.9.0 | `MIT OR Apache-2.0` |
| [rand_core](https://crates.io/crates/rand_core/0.9.5) | 0.9.5 | `MIT OR Apache-2.0` |
| [rand_core](https://crates.io/crates/rand_core/0.10.1) | 0.10.1 | `MIT OR Apache-2.0` |
| [rand_xorshift](https://crates.io/crates/rand_xorshift/0.5.0) | 0.5.0 | `MIT OR Apache-2.0` |
| [redox_syscall](https://crates.io/crates/redox_syscall/0.5.18) | 0.5.18 | `MIT` |
| [regex-syntax](https://crates.io/crates/regex-syntax/0.8.12) | 0.8.12 | `MIT OR Apache-2.0` |
| [rustc-hash](https://crates.io/crates/rustc-hash/2.1.3) | 2.1.3 | `Apache-2.0 OR MIT` |
| [rustix](https://crates.io/crates/rustix/1.1.6) | 1.1.6 | `Apache-2.0 WITH LLVM-exception OR Apache-2.0 OR MIT` |
| [rustversion](https://crates.io/crates/rustversion/1.0.23) | 1.0.23 | `MIT OR Apache-2.0` |
| [scopeguard](https://crates.io/crates/scopeguard/1.2.0) | 1.2.0 | `MIT OR Apache-2.0` |
| [scroll](https://crates.io/crates/scroll/0.12.0) | 0.12.0 | `MIT` |
| [scroll_derive](https://crates.io/crates/scroll_derive/0.12.1) | 0.12.1 | `MIT` |
| [semver](https://crates.io/crates/semver/1.0.28) | 1.0.28 | `MIT OR Apache-2.0` |
| [serde](https://crates.io/crates/serde/1.0.229) | 1.0.229 | `MIT OR Apache-2.0` |
| [serde_core](https://crates.io/crates/serde_core/1.0.229) | 1.0.229 | `MIT OR Apache-2.0` |
| [serde_derive](https://crates.io/crates/serde_derive/1.0.229) | 1.0.229 | `MIT OR Apache-2.0` |
| [serde_json](https://crates.io/crates/serde_json/1.0.154) | 1.0.154 | `MIT OR Apache-2.0` |
| [serde_spanned](https://crates.io/crates/serde_spanned/1.1.3) | 1.1.3 | `MIT OR Apache-2.0` |
| [siphasher](https://crates.io/crates/siphasher/1.0.4) | 1.0.4 | `MIT OR Apache-2.0` |
| [smallvec](https://crates.io/crates/smallvec/1.16.6) | 1.16.6 | `MIT OR Apache-2.0` |
| [smawk](https://crates.io/crates/smawk/0.3.3) | 0.3.3 | `MIT` |
| [stateright](https://crates.io/crates/stateright/0.31.0) | 0.31.0 | `MIT` |
| [static_assertions](https://crates.io/crates/static_assertions/1.1.0) | 1.1.0 | `MIT OR Apache-2.0` |
| [strsim](https://crates.io/crates/strsim/0.11.1) | 0.11.1 | `MIT` |
| [syn](https://crates.io/crates/syn/2.0.119) | 2.0.119 | `MIT OR Apache-2.0` |
| [syn](https://crates.io/crates/syn/3.0.10) | 3.0.10 | `MIT OR Apache-2.0` |
| [synstructure](https://crates.io/crates/synstructure/0.13.2) | 0.13.2 | `MIT` |
| [tempfile](https://crates.io/crates/tempfile/3.27.0) | 3.27.0 | `MIT OR Apache-2.0` |
| [textwrap](https://crates.io/crates/textwrap/0.16.4) | 0.16.4 | `MIT` |
| [thiserror](https://crates.io/crates/thiserror/2.0.21) | 2.0.21 | `MIT OR Apache-2.0` |
| [thiserror-impl](https://crates.io/crates/thiserror-impl/2.0.21) | 2.0.21 | `MIT OR Apache-2.0` |
| [tiny_http](https://crates.io/crates/tiny_http/0.12.0) | 0.12.0 | `MIT OR Apache-2.0` |
| [toml](https://crates.io/crates/toml/1.2.1+spec-1.1.0) | 1.2.1+spec-1.1.0 | `MIT OR Apache-2.0` |
| [toml_datetime](https://crates.io/crates/toml_datetime/1.1.3+spec-1.1.0) | 1.1.3+spec-1.1.0 | `MIT OR Apache-2.0` |
| [toml_parser](https://crates.io/crates/toml_parser/1.1.5+spec-1.1.0) | 1.1.5+spec-1.1.0 | `MIT OR Apache-2.0` |
| [toml_writer](https://crates.io/crates/toml_writer/1.2.0+spec-1.1.0) | 1.2.0+spec-1.1.0 | `MIT OR Apache-2.0` |
| [unarray](https://crates.io/crates/unarray/0.1.4) | 0.1.4 | `MIT OR Apache-2.0` |
| [unicode-ident](https://crates.io/crates/unicode-ident/1.0.27) | 1.0.27 | `(MIT OR Apache-2.0) AND Unicode-3.0` |
| [unicode-width](https://crates.io/crates/unicode-width/0.2.3) | 0.2.3 | `MIT OR Apache-2.0` |
| [uniffi](https://crates.io/crates/uniffi/0.32.2) | 0.32.2 | `MPL-2.0` |
| [uniffi_bindgen](https://crates.io/crates/uniffi_bindgen/0.32.2) | 0.32.2 | `MPL-2.0` |
| [uniffi_core](https://crates.io/crates/uniffi_core/0.32.2) | 0.32.2 | `MPL-2.0` |
| [uniffi_internal_macros](https://crates.io/crates/uniffi_internal_macros/0.32.2) | 0.32.2 | `MPL-2.0` |
| [uniffi_macros](https://crates.io/crates/uniffi_macros/0.32.2) | 0.32.2 | `MPL-2.0` |
| [uniffi_meta](https://crates.io/crates/uniffi_meta/0.32.2) | 0.32.2 | `MPL-2.0` |
| [uniffi_pipeline](https://crates.io/crates/uniffi_pipeline/0.32.2) | 0.32.2 | `MPL-2.0` |
| [uniffi_udl](https://crates.io/crates/uniffi_udl/0.32.2) | 0.32.2 | `MPL-2.0` |
| [version_check](https://crates.io/crates/version_check/0.9.5) | 0.9.5 | `MIT/Apache-2.0` |
| [verus_builtin](https://crates.io/crates/verus_builtin/0.0.0-2026-11-22-0344) | 0.0.0-2026-11-22-0344 | `MIT` |
| [verus_builtin_macros](https://crates.io/crates/verus_builtin_macros/0.0.0-2026-11-22-0344) | 0.0.0-2026-11-22-0344 | `MIT` |
| [verus_prettyplease](https://crates.io/crates/verus_prettyplease/0.0.0-2026-11-01-0251) | 0.0.0-2026-11-01-0251 | `MIT OR Apache-2.0` |
| [verus_state_machines_macros](https://crates.io/crates/verus_state_machines_macros/0.0.0-2026-11-29-0413) | 0.0.0-2026-11-29-0413 | `MIT` |
| [verus_syn](https://crates.io/crates/verus_syn/0.0.0-2026-11-01-0251) | 0.0.0-2026-11-01-0251 | `MIT OR Apache-2.0` |
| [vstd](https://crates.io/crates/vstd/0.0.0-2026-11-29-0413) | 0.0.0-2026-11-29-0413 | `MIT` |
| [wasip2](https://crates.io/crates/wasip2/1.0.4+wasi-0.2.12) | 1.0.4+wasi-0.2.12 | `Apache-2.0 WITH LLVM-exception OR Apache-2.0 OR MIT` |
| [wasm-bindgen](https://crates.io/crates/wasm-bindgen/0.2.130) | 0.2.130 | `MIT OR Apache-2.0` |
| [wasm-bindgen-macro](https://crates.io/crates/wasm-bindgen-macro/0.2.130) | 0.2.130 | `MIT OR Apache-2.0` |
| [wasm-bindgen-macro-support](https://crates.io/crates/wasm-bindgen-macro-support/0.2.130) | 0.2.130 | `MIT OR Apache-2.0` |
| [wasm-bindgen-shared](https://crates.io/crates/wasm-bindgen-shared/0.2.130) | 0.2.130 | `MIT OR Apache-2.0` |
| [weedle2](https://crates.io/crates/weedle2/5.0.0) | 5.0.0 | `MIT` |
| [windows-link](https://crates.io/crates/windows-link/0.2.1) | 0.2.1 | `MIT OR Apache-2.0` |
| [windows-sys](https://crates.io/crates/windows-sys/0.61.2) | 0.61.2 | `MIT OR Apache-2.0` |
| [winnow](https://crates.io/crates/winnow/1.0.5) | 1.0.5 | `MIT` |
| [wit-bindgen](https://crates.io/crates/wit-bindgen/0.57.1) | 0.57.1 | `Apache-2.0 WITH LLVM-exception OR Apache-2.0 OR MIT` |
| [zerocopy](https://crates.io/crates/zerocopy/0.8.66) | 0.8.66 | `BSD-2-Clause OR Apache-2.0 OR MIT` |
| [zerocopy-derive](https://crates.io/crates/zerocopy-derive/0.8.66) | 0.8.66 | `BSD-2-Clause OR Apache-2.0 OR MIT` |
| [zmij](https://crates.io/crates/zmij/1.0.23) | 1.0.23 | `MIT` |
