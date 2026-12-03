/// The FRB interface surfaces this shell can drive.
///
/// The shell's own core is the main line ([bundled]: developed in-tree,
/// shipped by default, the only core the future market channel lists). The
/// upstream novel-sound core is a compatibility option ([upstream]): an
/// imported upstream core is driven through its own generated binding
/// (frb_generated_upstream.dart) because its dispatch numbering differs
/// from this tree's from the first egress insertion point on. The two
/// bindings must never be mixed within one core.
///
/// Which surface is live is decided once per process, at runtime init,
/// from the core selection journal (see CoreLibraryManager): [active] is
/// written by the transport's default runtime initializer before the
/// binding is initialized, and every call in api.dart dispatches on it.
enum CoreInterfaceKind {
  /// This tree's own core (FRB content hash 107169241, 11 bridge
  /// functions including the two egress-proxy functions).
  bundled,

  /// The upstream novel-sound core (FRB content hash -284957787, 9 bridge
  /// functions; no egress-proxy functions — calls to them degrade
  /// explicitly, see api.dart).
  upstream,
}

extension CoreInterfaceKindLabel on CoreInterfaceKind {
  /// User-facing attribution, primary line first: the self-developed core
  /// is the main line, the upstream core is the compatibility option.
  String get label => switch (this) {
    CoreInterfaceKind.bundled => '自研（主）',
    CoreInterfaceKind.upstream => '上游（兼容）',
  };
}

/// Process-wide record of which interface surface the running core speaks.
abstract final class CoreInterface {
  /// The surface selected for this process. Bundled unless the runtime
  /// initializer staged an imported upstream core.
  static CoreInterfaceKind active = CoreInterfaceKind.bundled;

  static bool get usesUpstream => active == CoreInterfaceKind.upstream;
}
