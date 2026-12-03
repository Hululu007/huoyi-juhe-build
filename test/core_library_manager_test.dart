import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/core_library_binary.dart';
import 'package:fqapp/services/core_library_manager.dart';
import 'package:fqapp/src/rust/core_interface.dart';

/// The shell's own FRB content hash (frb_generated.dart) — the main line.
const _shellHash = 107169241;

/// The upstream prebuilt core's FRB content hash. Registered as the
/// compatibility surface: accepted, attributed upstream, and driven
/// through its own binding at runtime.
const _upstreamHash = -284957787;

/// A fingerprint in neither registry entry: must still be rejected.
const _unknownHash = 424242;

void main() {
  late Directory support;
  late Directory fixtureDir;
  var nativeFixturesReady = false;
  late File goodCore;
  late File upstreamCore;
  late File unknownCore;

  setUpAll(() async {
    fixtureDir = await Directory.systemTemp.createTemp('core-fixtures-');
    final source = File('${fixtureDir.path}/fixture.c');
    await source.writeAsString('''
int frb_get_rust_content_hash(void) { return HASH_VALUE; }
void frb_dart_fn_deliver_output(void) {}
void fq_desktop_media_open(void) {}
void fq_desktop_media_free(void) {}
void fq_desktop_media_close(void) {}
''');
    Future<bool> compile(String name, int hash) async {
      final output = '${fixtureDir.path}/$name';
      final result = await Process.run('cc', [
        '-shared',
        '-fPIC',
        '-DHASH_VALUE=$hash',
        '-o',
        output,
        source.path,
      ]);
      return result.exitCode == 0 && File(output).existsSync();
    }

    if (Platform.isLinux) {
      nativeFixturesReady =
          await compile('good.so', _shellHash) &&
          await compile('upstream.so', _upstreamHash) &&
          await compile('unknown.so', _unknownHash);
      goodCore = File('${fixtureDir.path}/good.so');
      upstreamCore = File('${fixtureDir.path}/upstream.so');
      unknownCore = File('${fixtureDir.path}/unknown.so');
    }
  });

  tearDownAll(() async {
    if (await fixtureDir.exists()) {
      await fixtureDir.delete(recursive: true);
    }
  });

  setUp(() async {
    support = await Directory.systemTemp.createTemp('core-library-manager-');
  });

  tearDown(() async {
    if (await support.exists()) {
      await support.delete(recursive: true);
    }
  });

  CoreLibraryManager managerFor(CoreLibraryTarget target) => CoreLibraryManager(
    supportDirectory: () async => support,
    targetOverride: target,
  );

  Future<Directory> backendDir() =>
      Directory('${support.path}/backend').create(recursive: true);

  Future<void> writeJournal(
    Map<String, Object?> journal, {
    String? fileContent,
  }) async {
    final backend = await backendDir();
    if (fileContent != null) {
      await File('${backend.path}/imported-core.so').writeAsString(fileContent);
    }
    await File(
      '${backend.path}/core_library.json',
    ).writeAsString(jsonEncode(journal));
  }

  test('a staged import is selected for the next start', () async {
    await writeJournal({
      'selected': true,
      'attempting': false,
      'importedFile': 'imported-core.so',
    }, fileContent: 'candidate');
    final manager = managerFor(CoreLibraryTarget.linuxX64);

    await manager.prepareForStartup();

    expect(manager.startupUsesImportedCore, isTrue);
    expect(
      manager.activeImportedPath,
      '${support.path}/backend/imported-core.so',
    );
    final journal =
        jsonDecode(
              await File(
                '${support.path}/backend/core_library.json',
              ).readAsString(),
            )
            as Map<String, dynamic>;
    expect(journal['attempting'], isTrue);
  });

  test('a staged upstream import selects the upstream surface', () async {
    await writeJournal({
      'selected': true,
      'attempting': false,
      'importedFile': 'imported-core.so',
      'interface': 'upstream',
    }, fileContent: 'candidate');
    final manager = managerFor(CoreLibraryTarget.linuxX64);

    await manager.prepareForStartup();

    expect(manager.startupUsesImportedCore, isTrue);
    expect(manager.startupInterfaceKind, CoreInterfaceKind.upstream);
    expect(manager.currentState.importedInterface, CoreInterfaceKind.upstream);
  });

  test('an attempting journal rolls the import back before startup', () async {
    await writeJournal({
      'selected': true,
      'attempting': true,
      'importedFile': 'imported-core.so',
    }, fileContent: 'candidate');
    final manager = managerFor(CoreLibraryTarget.linuxX64);

    await manager.prepareForStartup();

    expect(manager.startupUsesImportedCore, isFalse);
    expect(manager.currentState.source, CoreLibrarySource.bundled);
    await expectLater(manager.takeRecoveryNotice(), completion(isTrue));
    await expectLater(manager.takeRecoveryNotice(), completion(isFalse));
    expect(
      await File('${support.path}/backend/imported-core.so').exists(),
      isFalse,
    );
  });

  test('restoring the bundled core clears the journal and the file', () async {
    await writeJournal({
      'selected': true,
      'attempting': false,
      'importedFile': 'imported-core.so',
    }, fileContent: 'candidate');
    final manager = managerFor(CoreLibraryTarget.linuxX64);
    await manager.refreshState();
    expect(manager.currentState.source, CoreLibrarySource.imported);

    await manager.restoreBundledCore();

    expect(manager.currentState.source, CoreLibrarySource.bundled);
    expect(
      await File('${support.path}/backend/imported-core.so').exists(),
      isFalse,
    );
    // The journal itself stays, cleared: nothing is selected any more.
    final journal =
        jsonDecode(
              await File(
                '${support.path}/backend/core_library.json',
              ).readAsString(),
            )
            as Map<String, dynamic>;
    expect(journal['selected'], isFalse);
    expect(journal['importedFile'], isNull);
  });

  group('import chain (native fixtures)', () {
    test('an unknown fingerprint is rejected by the registry gate', () async {
      if (!nativeFixturesReady) {
        markTestSkipped('cc unavailable or not on Linux');
        return;
      }
      final manager = managerFor(CoreLibraryTarget.linuxX64);

      await expectLater(
        manager.importCoreFile(XFile(unknownCore.path)),
        throwsA(
          isA<CoreLibraryImportException>().having(
            (error) => error.failure,
            'failure',
            CoreLibraryImportFailure.incompatible,
          ),
        ),
      );

      expect(manager.currentState.source, CoreLibrarySource.bundled);
      final backend = Directory('${support.path}/backend');
      final leftovers = await backend
          .list()
          .where((entity) => entity.path.contains('core-import-'))
          .toList();
      expect(leftovers, isEmpty);
    });

    test(
      'the upstream fingerprint imports as the compatibility interface',
      () async {
        if (!nativeFixturesReady) {
          markTestSkipped('cc unavailable or not on Linux');
          return;
        }
        final manager = managerFor(CoreLibraryTarget.linuxX64);

        final result = await manager.importCoreFile(XFile(upstreamCore.path));

        expect(result.interfaceKind, CoreInterfaceKind.upstream);
        expect(
          manager.currentState.importedInterface,
          CoreInterfaceKind.upstream,
        );
        final journal =
            jsonDecode(
                  await File(
                    '${support.path}/backend/core_library.json',
                  ).readAsString(),
                )
                as Map<String, dynamic>;
        expect(journal['interface'], 'upstream');
      },
    );

    test('the shell hash imports through the whole chain', () async {
      if (!nativeFixturesReady) {
        markTestSkipped('cc unavailable or not on Linux');
        return;
      }
      final manager = managerFor(CoreLibraryTarget.linuxX64);

      final result = await manager.importCoreFile(XFile(goodCore.path));

      expect(result.pendingRestart, isTrue);
      expect(manager.currentState.source, CoreLibrarySource.imported);
      final imported = File('${support.path}/backend/${result.fileName}');
      expect(await imported.exists(), isTrue);
      // The staged core is locked read-only so nothing can rewrite it.
      expect(FileStat.statSync(imported.path).mode & 0x1ff, 0x124);
      // The market path shares this exact entry and journal.
      expect(manager.currentState.importedFileName, result.fileName);
    });

    test('a downloaded core imports through the shared entry', () async {
      if (!nativeFixturesReady) {
        markTestSkipped('cc unavailable or not on Linux');
        return;
      }
      final manager = managerFor(CoreLibraryTarget.linuxX64);

      final result = await manager.importDownloadedCore(goodCore);

      expect(result.fileName, startsWith('core-import-'));
      expect(manager.currentState.source, CoreLibrarySource.imported);
    });

    test('the pre-flight contract check shares the registry gate', () async {
      if (!nativeFixturesReady) {
        markTestSkipped('cc unavailable or not on Linux');
        return;
      }
      final manager = managerFor(CoreLibraryTarget.linuxX64);

      expect(
        manager.checkCoreContract(goodCore.path),
        CoreInterfaceKind.bundled,
      );
      expect(
        manager.checkCoreContract(upstreamCore.path),
        CoreInterfaceKind.upstream,
      );
      expect(
        () => manager.checkCoreContract(unknownCore.path),
        throwsA(
          isA<CoreLibraryImportException>().having(
            (error) => error.failure,
            'failure',
            CoreLibraryImportFailure.incompatible,
          ),
        ),
      );
    });

    test('a text file stops at the format gate', () async {
      final text = File('${fixtureDir.path}/not-a-core.so');
      await text.writeAsString('definitely not a shared library');
      final manager = managerFor(CoreLibraryTarget.linuxX64);

      await expectLater(
        manager.importCoreFile(XFile(text.path)),
        throwsA(
          isA<CoreLibraryImportException>().having(
            (error) => error.failure,
            'failure',
            CoreLibraryImportFailure.formatMismatch,
          ),
        ),
      );
      expect(manager.currentState.source, CoreLibrarySource.bundled);
    });

    test('an x86_64 core stops at the architecture gate for arm64', () async {
      if (!nativeFixturesReady) {
        markTestSkipped('cc unavailable or not on Linux');
        return;
      }
      final manager = managerFor(CoreLibraryTarget.androidArm64);

      await expectLater(
        manager.importCoreFile(XFile(goodCore.path)),
        throwsA(
          isA<CoreLibraryImportException>().having(
            (error) => error.failure,
            'failure',
            CoreLibraryImportFailure.architectureMismatch,
          ),
        ),
      );
      expect(manager.currentState.source, CoreLibrarySource.bundled);
    });
  });
}
