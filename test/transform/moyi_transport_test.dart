import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/moyi_transport.dart';
import 'package:fqapp/services/transform/moyi_core_client.dart';

/// Moyi 传输真夹具实拉：gcc 编的协议夹具 .so（tool/transform_fixtures/
/// moyi_fixture.c，说真信封协议），走生产 FFI 真开库——同步路、
/// 隔离区异步路、网关客户端三层都验。
void main() {
  final fixture = File('test/transform/fixtures/libmoyi_fixture.so');
  final silentFixture = File(
    'test/transform/fixtures/libmoyi_silent_fixture.so',
  );

  setUpAll(() {
    expect(fixture.existsSync(), isTrue, reason: '火蚁协议夹具 .so 缺失');
    expect(silentFixture.existsSync(), isTrue, reason: '哑火夹具 .so 缺失');
  });

  test('同步路：coreInfo 动态握手回构建号与站源形态', () {
    final info = MoyiTransport(fixture.path).coreInfoSync();
    expect(info.build, 64);
    expect(info.allSources, isTrue);
  });

  test('同步路：业务动作往返（echo）', () {
    final data = MoyiTransport(fixture.path).requestSync('echo');
    expect(data['echo'], isTrue);
  });

  test('同步路：芯回 ok:false 时抛中文原话与错误码', () {
    expect(
      () => MoyiTransport(fixture.path).requestSync('fail'),
      throwsA(
        isA<MoyiCoreException>()
            .having((e) => e.message, 'message', '夹具业务失败')
            .having((e) => e.code, 'code', 'fixture_fail'),
      ),
    );
  });

  test('同步路：未知动作回芯的中文错误', () {
    expect(
      () => MoyiTransport(fixture.path).requestSync('noSuchAction'),
      throwsA(
        isA<MoyiCoreException>().having(
          (e) => e.message,
          'message',
          '未知动作',
        ),
      ),
    );
  });

  test('同步路：库文件不存在报中文加载失败', () {
    expect(
      () => MoyiTransport('test/transform/fixtures/nope.so').coreInfoSync(),
      throwsA(
        isA<MoyiCoreException>().having(
          (e) => e.message,
          'message',
          contains('无法加载'),
        ),
      ),
    );
  });

  test('异步路（隔离区）：initialize 握手回版本与构建号', () async {
    final session = await MoyiTransport(
      fixture.path,
    ).initialize(directory: '/tmp/moyi-fixture');
    expect(session.version, '0.2.19');
    expect(session.coreBuild, 64);
    expect(session.allSources, isTrue);
    expect(session.standalone, isTrue);
  });

  test('哑火夹具：符号在但握手回错，传输层如实抛芯原话', () {
    expect(
      () => MoyiTransport(silentFixture.path).coreInfoSync(),
      throwsA(
        isA<MoyiCoreException>().having(
          (e) => e.message,
          'message',
          contains('应用核心尚未就绪'),
        ),
      ),
    );
  });

  test('网关客户端：未握手不许裸调业务，握手后可调且形态校验生效', () async {
    final client = MoyiCoreClient(path: fixture.path);
    expect(client.isReady, isFalse);
    expect(
      () => client.call('echo'),
      throwsA(isA<MoyiCoreException>()),
    );
    final session = await client.initialize(
      directory: '/tmp/moyi-fixture',
      expectAllSources: true,
    );
    expect(session.coreBuild, 64);
    expect(client.isReady, isTrue);
    expect((await client.call('echo'))['echo'], isTrue);

    final mismatched = MoyiCoreClient(path: fixture.path);
    await expectLater(
      mismatched.initialize(
        directory: '/tmp/moyi-fixture',
        expectAllSources: false,
      ),
      throwsA(
        isA<MoyiCoreException>().having(
          (e) => e.message,
          'message',
          contains('站源版本不一致'),
        ),
      ),
    );
    expect(mismatched.isReady, isFalse);
  });
}
