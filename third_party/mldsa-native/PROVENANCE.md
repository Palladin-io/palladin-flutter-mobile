# mldsa-native

Vendored from [pq-code-package/mldsa-native](https://github.com/pq-code-package/mldsa-native)
tag `v2.1.0`, commit `c9999d77599a9f0f0281ad745ad59a83f177b22c`.

`LICENSE` and every file under `mldsa/` are byte-identical to that commit.
Two backends that no Palladin target compiles are omitted:
`mldsa/src/native/rv32im/` (RISC-V 32) and `mldsa/src/fips202/native/armv81m/`
(Armv8.1-M MVE). `mldsa_native_asm.S` includes them only for those
architectures.

Library code is licensed under Apache-2.0 OR ISC OR MIT (see `LICENSE`).

`hook/build.dart` compiles `mldsa_native.c` and `mldsa_native_asm.S` with
`MLD_CONFIG_PARAMETER_SET=65`, `MLD_CONFIG_NO_RANDOMIZED_API` and both native
backends. The AArch64 assembly (HOL-Light proofs) is used on arm64 iOS,
Android and macOS; x86_64 without AVX2 and 32-bit Arm use the C code (CBMC
proofs). `native/mldsa65/palladin_mldsa65.c` is the only Palladin C code.

SHA-256 over `shasum -a 256` of the sorted file list
(`find mldsa LICENSE -type f | LC_ALL=C sort | xargs shasum -a 256 | shasum -a 256`):
`514c3a3cf183bf0de8218d49c8d5c1e847782af3721bb2a80604bfd58e224b70`

To update: check out the new tag, copy `LICENSE` and `mldsa/` without the two
omitted directories, update this file, the version in
`tool/generate_third_party_notices.dart` and regenerate the notices.
