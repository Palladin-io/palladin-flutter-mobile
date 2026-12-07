import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

const _mldsa = 'third_party/mldsa-native/mldsa';

/// Compiles the vendored mldsa-native ML-DSA-65 with its AArch64 assembly
/// backend (C elsewhere) and bundles it as a code asset on every platform.
void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;
    await CBuilder.library(
      name: 'palladin_mldsa65',
      assetName: 'core/crypto/signature/ml_dsa65.dart',
      sources: [
        'native/mldsa65/palladin_mldsa65.c',
        '$_mldsa/mldsa_native.c',
        '$_mldsa/mldsa_native_asm.S',
      ],
      includes: [_mldsa],
      defines: const {
        'MLD_CONFIG_PARAMETER_SET': '65',
        'MLD_CONFIG_NO_RANDOMIZED_API': null,
        'MLD_CONFIG_USE_NATIVE_BACKEND_ARITH': null,
        'MLD_CONFIG_USE_NATIVE_BACKEND_FIPS202': null,
      },
      flags: const ['-fvisibility=hidden'],
    ).run(input: input, output: output);
  });
}
