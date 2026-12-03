import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/backend_transport.dart';
import 'package:fqapp/services/core_library_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    CoreLibraryManager.setInstanceForTest(null);
    RustBackendTransport.resetRuntimeForTest();
  });

  test(
    'an imported runtime initialization failure retries the bundled core',
    () async {
      final support = await Directory.systemTemp.createTemp(
        'core-runtime-fallback-',
      );
      addTearDown(() async {
        if (await support.exists()) {
          await support.delete(recursive: true);
        }
      });
      final backend = Directory('${support.path}/backend');
      await backend.create(recursive: true);
      await File('${backend.path}/imported-core.so').writeAsString('candidate');
      await File('${backend.path}/core_library.json').writeAsString(
        jsonEncode({
          'selected': true,
          'attempting': false,
          'importedFile': 'imported-core.so',
        }),
      );
      final manager = CoreLibraryManager(supportDirectory: () async => support);
      await manager.prepareForStartup();
      CoreLibraryManager.setInstanceForTest(manager);
      expect(manager.startupUsesImportedCore, isTrue);

      var initialized = false;
      var attempts = 0;
      var resets = 0;
      RustBackendTransport.runtimeInitialized = () => initialized;
      RustBackendTransport.disposeRuntime = () {
        initialized = false;
        resets++;
      };
      RustBackendTransport.runtimeInitializer = () async {
        attempts++;
        initialized = true;
        if (attempts == 1) {
          throw StateError('imported core rejected the shell');
        }
      };

      await RustBackendTransport.ensureRuntime();

      expect(attempts, 2);
      expect(resets, 1);
      expect(manager.currentState.source, CoreLibrarySource.bundled);
      expect(manager.currentState.recoveryNotice, isTrue);
      expect(await File('${backend.path}/imported-core.so').exists(), isFalse);
    },
  );
}
