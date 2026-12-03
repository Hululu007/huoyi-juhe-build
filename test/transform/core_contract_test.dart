import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/transform/core_contract.dart';
import 'package:fqapp/services/transform/huoyi_pack.dart';
import 'package:fqapp/services/transform/transform_pack.dart';

/// 真夹具对拍：gcc 编的两颗宿主架构 .so（tool/transform_fixtures），
/// 走生产 FFI 探针真开库验符号门/指纹门——不是假探针。
void main() {
  final moyiFixture = File('test/transform/fixtures/libmoyi_fixture.so');
  final frbFixture = File('test/transform/fixtures/libfrb_fixture.so');
  final inspector = CoreContractInspector();

  setUpAll(() {
    expect(moyiFixture.existsSync(), isTrue, reason: '火蚁夹具 .so 缺失');
    expect(frbFixture.existsSync(), isTrue, reason: 'FRB 夹具 .so 缺失');
  });

  test('火蚁芯：符号齐全对号通过，归属火蚁 FFI 芯', () {
    final result = inspector.verify(
      moyiFixture.path,
      huoyiPackManifest.kernel,
    );
    expect(result.protocol, TransformKernelProtocol.moyiFfi);
    expect(result.attribution, '火蚁（FFI 芯）');
  });

  test('火蚁芯拿 FRB 规格验：缺 FRB 符号被拒', () {
    expect(
      () => inspector.verify(moyiFixture.path, builtinPackManifest.kernel),
      throwsA(
        isA<TransformCoreException>().having(
          (e) => e.message,
          'message',
          contains('不兼容'),
        ),
      ),
    );
  });

  test('自研 FRB 芯：指纹 107169241 对号，归属自研（主）', () {
    final result = inspector.verify(
      frbFixture.path,
      builtinPackManifest.kernel,
    );
    expect(result.frbContentHash, 107169241);
    expect(result.attribution, '自研（主）');
  });

  test('FRB 芯拿火蚁规格验：缺 MoyiRequest 符号被拒并点名', () {
    expect(
      () => inspector.verify(frbFixture.path, huoyiPackManifest.kernel),
      throwsA(
        isA<TransformCoreException>().having(
          (e) => e.message,
          'message',
          contains('MoyiRequest'),
        ),
      ),
    );
  });

  test('清单声明指纹与芯自报不符被拒', () {
    const wrongSpec = TransformKernelSpec(
      protocol: TransformKernelProtocol.frb,
      libraryFileName: 'libfrb_fixture.so',
      frbContentHash: 424242,
    );
    expect(
      () => inspector.verify(frbFixture.path, wrongSpec),
      throwsA(
        isA<TransformCoreException>().having(
          (e) => e.message,
          'message',
          contains('指纹对不上'),
        ),
      ),
    );
  });
}
