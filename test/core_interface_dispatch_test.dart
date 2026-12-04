import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/src/rust/api_dispatch.dart' as rust;
import 'package:fqapp/src/rust/core_interface.dart';

void main() {
  tearDown(() {
    CoreInterface.active = CoreInterfaceKind.bundled;
  });

  test('attribution labels put the self-developed core first', () {
    expect(CoreInterfaceKind.bundled.label, '自研（主）');
    expect(CoreInterfaceKind.upstream.label, '上游（兼容）');
  });

  test(
    'egress calls degrade explicitly under the upstream interface',
    () async {
      CoreInterface.active = CoreInterfaceKind.upstream;

      // No native call is made: the upstream surface has no egress bridge
      // functions. The setter reports the honest sentinel instead of a
      // fake "ok", and the getter reports no proxy instead of inventing
      // one.
      expect(
        await rust.setEgressProxy(proxyUrl: 'http://127.0.0.1:7890'),
        'unsupported',
      );
      expect(await rust.egressProxy(), '');
    },
  );
}
