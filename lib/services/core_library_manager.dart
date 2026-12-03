import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:file_selector/file_selector.dart';
import 'package:ffi/ffi.dart';
import 'package:path_provider/path_provider.dart';

import '../src/rust/core_interface.dart';
import '../src/rust/frb_generated.dart';
import '../src/rust/frb_generated_upstream.dart';
import 'core_library_binary.dart';
import 'moyi_transport.dart';

/// The fingerprint registry: every FRB content hash this shell knows how
/// to drive, mapped to the interface surface that speaks it. Both values
/// are read from the generated bindings themselves, so the registry can
/// never drift from the bindings it gates. A core reporting any other
/// hash is rejected as incompatible — the registry is the whole list.
///
/// The self-developed core is the main line; the upstream core is a
/// compatibility option (user ruling, 2026-12-03).
///
/// This map is the registry's FRB species only. The second species —
/// the Moyi FFI core (Huoyi Go core, [CoreInterfaceKind.moyi]) — has
/// no FRB hash to key on, so it is registered by symbol gate plus
/// dynamic handshake in [CoreLibraryManager.checkMoyiCoreContract]
/// instead. One registry, two species; the fingerprint gate above is
/// unchanged.
Map<int, CoreInterfaceKind> get knownCoreInterfaces => {
  // This generated getter is the shell's own FRB contract authority.
  // ignore: invalid_use_of_internal_member, invalid_use_of_protected_member
  RustLib.instance.rustContentHash: CoreInterfaceKind.bundled,
  // ignore: invalid_use_of_internal_member, invalid_use_of_protected_member
  UpstreamRustLib.instance.rustContentHash: CoreInterfaceKind.upstream,
};

enum CoreLibrarySource { bundled, imported }

enum CoreLibraryImportFailure {
  unsupportedPlatform,
  formatMismatch,
  architectureMismatch,
  incompleteFile,
  loadRejected,
  incompatible,
  macOSPolicy,
  fileAccess,
  permission,
}

class CoreLibraryImportException implements Exception {
  const CoreLibraryImportException(this.failure, {this.detail});

  final CoreLibraryImportFailure failure;

  /// Optional specific Chinese reason behind a taxonomy failure (e.g.
  /// the exact missing symbols of a Moyi core, or the core's own
  /// handshake error). [message] stays the taxonomy wording; callers
  /// with a richer surface (the transform gateway) may prefer [detail].
  final String? detail;

  String get message => switch (failure) {
    CoreLibraryImportFailure.unsupportedPlatform => '当前平台不支持导入核心库',
    CoreLibraryImportFailure.formatMismatch => '核心库格式与当前平台不匹配',
    CoreLibraryImportFailure.architectureMismatch => '核心库架构与本机不匹配',
    CoreLibraryImportFailure.incompleteFile => '核心库文件不完整或头部损坏',
    CoreLibraryImportFailure.loadRejected => '系统无法加载该核心库',
    CoreLibraryImportFailure.incompatible => '核心接口与当前 App 不兼容',
    CoreLibraryImportFailure.macOSPolicy => 'macOS 系统策略拒绝加载该核心库；未修改系统签名设置',
    CoreLibraryImportFailure.fileAccess => '无法读取或复制核心库文件',
    CoreLibraryImportFailure.permission => '无法将核心库设为只读',
  };

  @override
  String toString() => message;
}

class CoreLibraryImportResult {
  const CoreLibraryImportResult(
    this.fileName, {
    required this.interfaceKind,
    required this.pendingRestart,
  });

  final String fileName;

  /// The interface surface the imported core speaks, as recorded in the
  /// journal at import time.
  final CoreInterfaceKind interfaceKind;

  /// Whether the import differs from the core this process is running, so
  /// it only takes effect on a later launch.
  final bool pendingRestart;
}

class CoreLibraryState {
  const CoreLibraryState({
    this.source = CoreLibrarySource.bundled,
    this.activeSource = CoreLibrarySource.bundled,
    this.version,
    this.importedFileName,
    this.importedDisplayName,
    this.importedInterface,
    this.pendingRestart = false,
    this.recoveryNotice = false,
  });

  final CoreLibrarySource source;
  final CoreLibrarySource activeSource;
  final String? version;
  final String? importedFileName;

  /// 核心名称（给人看的显示名）：市场下载导入时由市场条目的 `name`
  /// 字段同源写进日记（与变身包清单的 [TransformPackManifest.name]
  /// 同一口径），设置-核心库页与市场卡显示同一个名字；文件选择器
  /// 手动导入没有市场名，此值为 null，页面回退到来源标签。
  final String? importedDisplayName;

  /// Interface attribution of the selected import （自研（主）/上游（兼容）);
  /// null while the bundled core is selected.
  final CoreInterfaceKind? importedInterface;
  final bool pendingRestart;
  final bool recoveryNotice;

  bool get hasImportedCore => importedFileName != null;
  String get sourceLabel => switch (source) {
    CoreLibrarySource.bundled => '内置核心',
    CoreLibrarySource.imported => '导入核心',
  };
  String get activeSourceLabel => switch (activeSource) {
    CoreLibrarySource.bundled => '内置核心',
    CoreLibrarySource.imported => '导入核心',
  };
}

/// Owns the selected core file and its startup recovery journal.
///
/// The selected import only becomes the active runtime after a fresh App
/// process starts. This keeps FRB and desktop media on the same library for
/// the entire lifetime of a process.
///
/// The platform matrix matches the upstream design (Android, Windows,
/// Linux, macOS; iOS is static-linked and unsupported). The
/// [targetOverride] constructor seam only exists so tests can exercise a
/// chosen target on a host of a different platform.
class CoreLibraryManager {
  CoreLibraryManager({
    Future<Directory> Function()? supportDirectory,
    @visibleForTesting this._targetOverride,
  }) : _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;

  static final _defaultInstance = CoreLibraryManager();
  static CoreLibraryManager _instance = _defaultInstance;

  static CoreLibraryManager get instance => _instance;

  @visibleForTesting
  static void setInstanceForTest(CoreLibraryManager? value) {
    _instance = value ?? _defaultInstance;
  }

  static const _stateFileName = 'core_library.json';
  static const _androidRestartChannel = MethodChannel('fqapp/core_restart');

  final Future<Directory> Function() _supportDirectory;
  final CoreLibraryTarget? _targetOverride;
  final ValueNotifier<CoreLibraryState> state = ValueNotifier(
    const CoreLibraryState(),
  );

  Future<void>? _initializing;
  Directory? _backendDirectory;
  String? _activeImportedPath;
  String? _activeImportedFileName;
  bool _startupUsesImportedCore = false;
  bool _initialized = false;

  CoreLibraryState get currentState => state.value;
  String? get activeImportedPath => _activeImportedPath;
  bool get startupUsesImportedCore => _startupUsesImportedCore;

  /// The interface surface of the core this process is starting with: the
  /// staged import's recorded attribution, or the bundled surface when the
  /// bundled core is in use. The runtime initializer copies this into
  /// [CoreInterface.active] before initializing a binding.
  CoreInterfaceKind get startupInterfaceKind => _startupUsesImportedCore
      ? currentState.importedInterface ?? CoreInterfaceKind.bundled
      : CoreInterfaceKind.bundled;

  /// Resolves the one desktop library path shared by FRB and media FFI.
  ///
  /// The process's runtime selection is frozen at startup. A newly staged
  /// import must not make desktop media load a different library while FRB is
  /// still using the bundled core.
  String resolveDesktopLibraryPath(String bundledPath) =>
      currentState.importedInterface == CoreInterfaceKind.moyi
      ? bundledPath
      : _activeImportedPath ?? bundledPath;

  /// The managed file for a journaled import name, for callers that
  /// staged an import through this manager and need its on-disk path
  /// (the transform gateway reports it as the staged kernel path).
  /// A selected Moyi core is not an FRB library, so the desktop path
  /// resolution above never hands its path to FRB or desktop media.
  Future<File> managedCoreFile(String fileName) => _managedFile(fileName);

  static bool get supportedPlatform {
    try {
      instance._currentTarget();
      return true;
    } on CoreLibraryImportException {
      return false;
    }
  }

  Future<void> refreshState() async {
    if (_initialized) return;
    _publish(await _readState());
  }

  Future<CoreLibraryImportResult?> pickAndImportCore() async {
    final target = _currentTarget();
    final extension = switch (target) {
      CoreLibraryTarget.androidArmv7 ||
      CoreLibraryTarget.androidArm64 ||
      CoreLibraryTarget.linuxX64 => 'so',
      CoreLibraryTarget.windowsX64 => 'dll',
      CoreLibraryTarget.macOSArm64 || CoreLibraryTarget.macOSX64 => 'dylib',
    };
    final selected = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(label: '核心库', extensions: [extension]),
      ],
    );
    if (selected == null) return null;
    return importCoreFile(selected);
  }

  /// Relaunches the app after the user explicitly chose the immediate option.
  /// Android hands off to a native restart process before exiting this process.
  Future<bool> restartNow() async {
    if (Platform.isAndroid) {
      try {
        return await _androidRestartChannel.invokeMethod<bool>('restart') ??
            false;
      } catch (_) {
        return false;
      }
    }
    if (!(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      return false;
    }
    try {
      await Process.start(
        Platform.resolvedExecutable,
        Platform.executableArguments,
        mode: ProcessStartMode.detached,
      );
      await SystemNavigator.pop();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 本机对应的核心产物目标，市场按它挑文件。
  CoreLibraryTarget get currentTarget => _currentTarget();

  /// 市场下载回来的包直接按路径导入，走的是同一条校验链
  /// （上游 12.20 市场换核入口，本线重铺时补回）。
  Future<CoreLibraryImportResult> importCorePath(String path) =>
      importCoreFile(XFile(path));

  /// Copies, validates and stages a core without changing the active runtime.
  /// The settings UI must ask the user whether to restart now or apply it on
  /// the next ordinary launch after this future succeeds.
  ///
  /// [displayName] is the market core name, passed only by the market
  /// download path ([importDownloadedCore]): it is journaled alongside
  /// the import so the settings page and the market card show one and
  /// the same name. A file-picker import passes nothing and clears any
  /// name a previous market import left behind.
  Future<CoreLibraryImportResult> importCoreFile(
    XFile candidate, {
    String? displayName,
  }) => _importCoreFile(
    candidate,
    displayName: displayName,
    verifyContract: _verifyFrbContract,
  );

  /// The one import chain every species goes through: copy → static
  /// binary check → read-only → contract check → journal. Only the
  /// contract check differs per species ([_verifyFrbContract] for FRB
  /// cores, [_verifyMoyiContract] for Moyi FFI cores); there is no
  /// second copy, journal or rollback implementation for any species.
  Future<CoreLibraryImportResult> _importCoreFile(
    XFile candidate, {
    String? displayName,
    required CoreInterfaceKind Function(String path) verifyContract,
  }) async {
    final target = _currentTarget();
    final backend = await _backendDir();
    final extension = switch (target) {
      CoreLibraryTarget.androidArmv7 ||
      CoreLibraryTarget.androidArm64 ||
      CoreLibraryTarget.linuxX64 => 'so',
      CoreLibraryTarget.windowsX64 => 'dll',
      CoreLibraryTarget.macOSArm64 || CoreLibraryTarget.macOSX64 => 'dylib',
    };
    final suffix = DateTime.now().microsecondsSinceEpoch;
    final temporary = File('${backend.path}/core-candidate-$suffix.$extension');
    var readOnly = false;
    try {
      await _copyInto(candidate, temporary);
      final bytes = await temporary.readAsBytes();
      final binary = CoreLibraryBinary.inspect(bytes);
      CoreLibraryBinary.validateTarget(binary, target);
      try {
        await _setReadOnly(temporary, true);
        readOnly = true;
      } catch (_) {
        throw const CoreLibraryImportException(
          CoreLibraryImportFailure.permission,
        );
      }
      final interfaceKind = verifyContract(temporary.path);

      final finalName = 'core-import-$suffix.$extension';
      final finalFile = File('${backend.path}/$finalName');
      await temporary.rename(finalFile.path);
      final saved = await _readState();
      final previousName = saved['importedFile'] as String?;
      saved
        ..['selected'] = true
        ..['attempting'] = false
        ..['importedFile'] = finalName
        ..['importedVersion'] = null
        ..['interface'] = interfaceKind.name
        ..['recoveryNotice'] = false;
      if (displayName != null && displayName.trim().isNotEmpty) {
        saved['importedName'] = displayName.trim();
      } else {
        saved.remove('importedName');
      }
      try {
        await _writeState(saved);
      } catch (_) {
        await _deleteManagedFile(finalName);
        rethrow;
      }
      _publish(saved);
      if (previousName != null && previousName != _activeImportedFileName) {
        await _deleteManagedFile(previousName);
      }
      return CoreLibraryImportResult(
        finalName,
        interfaceKind: interfaceKind,
        pendingRestart: finalName != _activeImportedFileName,
      );
    } on CoreLibraryImportException {
      rethrow;
    } on CoreLibraryBinaryException catch (error) {
      throw CoreLibraryImportException(switch (error.kind) {
        CoreLibraryBinaryError.format =>
          CoreLibraryImportFailure.formatMismatch,
        CoreLibraryBinaryError.architecture =>
          CoreLibraryImportFailure.architectureMismatch,
        CoreLibraryBinaryError.incomplete =>
          CoreLibraryImportFailure.incompleteFile,
      });
    } on FileSystemException {
      throw const CoreLibraryImportException(
        CoreLibraryImportFailure.fileAccess,
      );
    } finally {
      if (await temporary.exists()) {
        if (readOnly) await _setReadOnly(temporary, false);
        await temporary.delete();
      }
    }
  }

  /// Pre-flight contract check for a core file that has not been imported
  /// (e.g. a market download): loads the library once and looks its FRB
  /// content hash up in the fingerprint registry ([knownCoreInterfaces]),
  /// returning the interface surface it speaks and throwing
  /// [CoreLibraryImportException] with the same failure taxonomy as a real
  /// import for an unknown fingerprint. Lets a caller reject an
  /// incompatible core before offering it for import. Shared interface for
  /// the future market path (inventory item C) — see [importDownloadedCore].
  CoreInterfaceKind checkCoreContract(String path) => _verifyFrbContract(path);

  /// Imports a core from an already-downloaded file (e.g. a market
  /// download) through the exact same copy → static check → read-only →
  /// contract check → journal chain as a user-picked file, landing in the
  /// same journal with the same rollback protection. This is the shared
  /// entry the future market path (inventory item C) must use: there is
  /// deliberately no second validation, journal or rollback implementation
  /// for downloads.
  Future<CoreLibraryImportResult> importDownloadedCore(
    File stagedFile, {
    String? displayName,
  }) => importCoreFile(XFile(stagedFile.path), displayName: displayName);

  /// Pre-flight contract check for the registry's second species, the
  /// Moyi FFI core (Huoyi Go core). It has no FRB fingerprint, so the
  /// gate is: the library loads, every [requiredSymbols] entry is
  /// exported, and the core answers the dynamic handshake — the
  /// [handshakeAction] build probe (`coreInfo`, the app_build dynamic
  /// check) must return a well-formed reply with a build number.
  /// Failures throw [CoreLibraryImportException] with the same
  /// taxonomy as an FRB import; [CoreLibraryImportException.detail]
  /// carries the specific Chinese reason (missing symbols by name, or
  /// the core's own handshake error).
  CoreInterfaceKind checkMoyiCoreContract(
    String path, {
    required List<String> requiredSymbols,
    String? handshakeAction,
  }) => _verifyMoyiContract(
    path,
    requiredSymbols: requiredSymbols,
    handshakeAction: handshakeAction,
  );

  /// Imports a Moyi FFI core through the exact same copy → static
  /// check → read-only → contract check → journal chain as an FRB
  /// import (see [_importCoreFile]); only the contract check is the
  /// Moyi species gate. The journal records `interface: moyi`, so the
  /// startup path routes the core to its own transport instead of the
  /// FRB bindings. Used by the transform-pack gateway for the Huoyi
  /// pack's kernel segment; there is no second journal for it.
  Future<CoreLibraryImportResult> importDownloadedMoyiCore(
    File stagedFile, {
    String? displayName,
    required List<String> requiredSymbols,
    String? handshakeAction,
  }) => _importCoreFile(
    XFile(stagedFile.path),
    displayName: displayName,
    verifyContract: (path) => _verifyMoyiContract(
      path,
      requiredSymbols: requiredSymbols,
      handshakeAction: handshakeAction,
    ),
  );

  CoreInterfaceKind _verifyMoyiContract(
    String path, {
    required List<String> requiredSymbols,
    String? handshakeAction,
  }) {
    ffi.DynamicLibrary library;
    try {
      library = ffi.DynamicLibrary.open(path);
    } catch (error) {
      final message = error.toString().toLowerCase();
      if (Platform.isMacOS &&
          (message.contains('code signature') ||
              message.contains('signature invalid') ||
              message.contains('not valid for use') ||
              message.contains('library validation') ||
              message.contains('system policy'))) {
        throw const CoreLibraryImportException(
          CoreLibraryImportFailure.macOSPolicy,
        );
      }
      throw const CoreLibraryImportException(
        CoreLibraryImportFailure.loadRejected,
      );
    }
    // The library handle is deliberately not closed: a Go c-shared
    // runtime cannot be unloaded safely (same rule as the Moyi
    // transport), and the symbol gate only reads the export table.
    final missing = requiredSymbols
        .where((symbol) => !library.providesSymbol(symbol))
        .toList();
    if (missing.isNotEmpty) {
      throw CoreLibraryImportException(
        CoreLibraryImportFailure.incompatible,
        detail: '火蚁芯缺必需符号：${missing.join('、')}',
      );
    }
    // Dynamic handshake: the declared probe action (the pack manifest's
    // handshakeAction; `coreInfo` for the Huoyi pack) must answer with
    // a build number. A core that exports the symbols but does not
    // speak the protocol is rejected here, not at first business call.
    final probe = handshakeAction ?? 'coreInfo';
    try {
      final data = MoyiTransport(path).requestSync(probe);
      if (probe == 'coreInfo' && data['build'] is! num) {
        throw const CoreLibraryImportException(
          CoreLibraryImportFailure.incompatible,
          detail: '火蚁芯握手回包缺少构建号',
        );
      }
    } on MoyiCoreException catch (error) {
      throw CoreLibraryImportException(
        CoreLibraryImportFailure.incompatible,
        detail: '火蚁芯握手失败：${error.message}',
      );
    }
    return CoreInterfaceKind.moyi;
  }

  Future<Directory> _backendDir() async {
    final existing = _backendDirectory;
    if (existing != null) return existing;
    final support = await _supportDirectory();
    final directory = Directory('${support.path}/backend');
    await directory.create(recursive: true);
    return _backendDirectory = directory;
  }

  Future<File> _stateFile() async =>
      File('${(await _backendDir()).path}/$_stateFileName');

  /// Selects and journals the core that will be used by this process.
  ///
  /// A journal left in `attempting` means the previous process did not finish
  /// the backend health check. In that case the import is disabled before the
  /// bundled core is initialized.
  Future<void> prepareForStartup() {
    if (_initialized) return Future<void>.value();
    return _initializing ??= _prepareForStartup().whenComplete(() {
      _initializing = null;
    });
  }

  Future<void> _prepareForStartup() async {
    var saved = await _readState();
    final importedName = saved['importedFile'] as String?;
    final selected = saved['selected'] == true && importedName != null;

    if (selected && saved['attempting'] == true) {
      await _deleteManagedFile(importedName);
      saved = {
        ...saved,
        'selected': false,
        'attempting': false,
        'recoveryNotice': true,
      };
      saved.remove('importedFile');
      await _writeState(saved);
    } else if (selected) {
      final file = await _managedFile(importedName);
      if (await file.exists()) {
        _activeImportedPath = file.path;
        _activeImportedFileName = importedName;
        _startupUsesImportedCore = true;
        saved['attempting'] = true;
        await _writeState(saved);
      } else {
        saved = {
          ...saved,
          'selected': false,
          'attempting': false,
          'recoveryNotice': true,
        };
        saved.remove('importedFile');
        await _writeState(saved);
      }
    }

    _publish(saved);
    _initialized = true;
  }

  /// Stores the reported version after FRB has completed its interface check.
  Future<void> recordVersion(String version) async {
    await prepareForStartup();
    final saved = await _readState();
    saved
      ..['activeFile'] = _activeImportedFileName
      ..['activeVersion'] = version;
    await _writeState(saved);
    _publish(saved);
  }

  /// Selects the bundled core for the next process and removes the staged
  /// import. The active runtime remains fixed for this process.
  Future<void> restoreBundledCore() async {
    final saved = await _readState();
    final importedName = saved['importedFile'] as String?;
    saved
      ..['selected'] = false
      ..['attempting'] = false
      ..remove('importedFile')
      ..remove('importedVersion')
      ..remove('importedName')
      ..['recoveryNotice'] = false;
    await _writeState(saved);
    _publish(saved);
    await _deleteManagedFile(importedName);
  }

  /// Commits the attempted import after the existing backend health check.
  Future<void> markStartupHealthy() async {
    await prepareForStartup();
    if (!_startupUsesImportedCore) return;
    final saved = await _readState();
    saved['attempting'] = false;
    saved['recoveryNotice'] = false;
    await _writeState(saved);
    _publish(saved);
  }

  /// Disables an import after its runtime initialization or health check fails.
  Future<void> rollBackImportedCore() async {
    await prepareForStartup();
    final saved = await _readState();
    final importedName = saved['importedFile'] as String?;
    saved
      ..['selected'] = false
      ..['attempting'] = false
      ..['recoveryNotice'] = true;
    await _writeState(saved);
    await _deleteManagedFile(importedName);
    _activeImportedPath = null;
    _activeImportedFileName = null;
    _startupUsesImportedCore = false;
    _publish(saved);
  }

  /// Returns and clears the one-time notice for a previous failed launch.
  Future<bool> takeRecoveryNotice() async {
    await prepareForStartup();
    final saved = await _readState();
    if (saved['recoveryNotice'] != true) return false;
    saved['recoveryNotice'] = false;
    await _writeState(saved);
    _publish(saved);
    return true;
  }

  Future<Map<String, dynamic>> _readState() async {
    try {
      final file = await _stateFile();
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) {
        final importedFile = decoded['importedFile'];
        final validName =
            importedFile is String &&
            RegExp(r'^[A-Za-z0-9_-]+\.(so|dll|dylib)$').hasMatch(importedFile);
        final activeFile = decoded['activeFile'];
        final validActiveFile =
            activeFile == null ||
            (activeFile is String &&
                RegExp(
                  r'^[A-Za-z0-9_-]+\.(so|dll|dylib)$',
                ).hasMatch(activeFile));
        return <String, dynamic>{
          'selected': decoded['selected'] == true && validName,
          'attempting': decoded['attempting'] == true,
          if (validName) 'importedFile': importedFile,
          if (validActiveFile) 'activeFile': activeFile,
          if (decoded['activeVersion'] is String)
            'activeVersion': decoded['activeVersion'],
          if (decoded['importedVersion'] is String)
            'importedVersion': decoded['importedVersion'],
          if (decoded['importedName'] is String)
            'importedName': decoded['importedName'],
          if (decoded['interface'] is String) 'interface': decoded['interface'],
          'recoveryNotice': decoded['recoveryNotice'] == true,
        };
      }
    } on FileSystemException {
      // First launch or inaccessible app-private state uses the bundled core.
    } on FormatException {
      // A damaged journal must never select an unverified library.
    }
    return <String, dynamic>{'selected': false, 'attempting': false};
  }

  Future<void> _writeState(Map<String, dynamic> saved) async {
    final file = await _stateFile();
    final temporary = File('${file.path}.tmp');
    if (await temporary.exists()) await temporary.delete();
    await temporary.writeAsString(jsonEncode(saved), flush: true);
    await temporary.rename(file.path);
  }

  Future<File> _managedFile(String fileName) async {
    if (fileName.contains('/') || fileName.contains('\\')) {
      throw const FormatException('Invalid imported core path');
    }
    return File('${(await _backendDir()).path}/$fileName');
  }

  Future<void> _deleteManagedFile(String? fileName) async {
    if (fileName == null) return;
    try {
      final file = await _managedFile(fileName);
      if (await file.exists()) {
        try {
          await _setReadOnly(file, false);
        } catch (_) {
          // A currently mapped library can be protected by the OS loader.
        }
        await file.delete();
      }
    } on FileSystemException {
      // A library already mapped by the platform can remain until process exit.
    } on FormatException {
      // Ignore malformed paths from an invalid journal.
    }
  }

  void _publish(Map<String, dynamic> saved) {
    final importedName = saved['selected'] == true
        ? saved['importedFile'] as String?
        : null;
    final activeVersion = saved['activeFile'] == _activeImportedFileName
        ? saved['activeVersion'] as String?
        : null;
    state.value = CoreLibraryState(
      source: importedName == null
          ? CoreLibrarySource.bundled
          : CoreLibrarySource.imported,
      activeSource: _activeImportedFileName == null
          ? CoreLibrarySource.bundled
          : CoreLibrarySource.imported,
      version: activeVersion,
      importedFileName: importedName,
      importedDisplayName: importedName == null
          ? null
          : saved['importedName'] as String?,
      importedInterface: importedName == null
          ? null
          : CoreInterfaceKind.values.asNameMap()[saved['interface']] ??
                CoreInterfaceKind.bundled,
      pendingRestart: importedName != _activeImportedFileName,
      recoveryNotice: saved['recoveryNotice'] == true,
    );
  }

  CoreLibraryTarget _currentTarget() {
    final override = _targetOverride;
    if (override != null) return override;
    if (Platform.isAndroid) {
      return switch (ffi.Abi.current()) {
        ffi.Abi.androidArm => CoreLibraryTarget.androidArmv7,
        ffi.Abi.androidArm64 => CoreLibraryTarget.androidArm64,
        _ => throw const CoreLibraryImportException(
          CoreLibraryImportFailure.unsupportedPlatform,
        ),
      };
    }
    if (Platform.isWindows && ffi.Abi.current() == ffi.Abi.windowsX64) {
      return CoreLibraryTarget.windowsX64;
    }
    if (Platform.isLinux && ffi.Abi.current() == ffi.Abi.linuxX64) {
      return CoreLibraryTarget.linuxX64;
    }
    if (Platform.isMacOS) {
      return switch (ffi.Abi.current()) {
        ffi.Abi.macosArm64 => CoreLibraryTarget.macOSArm64,
        ffi.Abi.macosX64 => CoreLibraryTarget.macOSX64,
        _ => throw const CoreLibraryImportException(
          CoreLibraryImportFailure.unsupportedPlatform,
        ),
      };
    }
    throw const CoreLibraryImportException(
      CoreLibraryImportFailure.unsupportedPlatform,
    );
  }

  Future<void> _copyInto(XFile source, File destination) async {
    final output = destination.openWrite(mode: FileMode.writeOnly);
    try {
      await for (final bytes in source.openRead()) {
        output.add(bytes);
      }
      await output.flush();
    } catch (_) {
      throw const CoreLibraryImportException(
        CoreLibraryImportFailure.fileAccess,
      );
    } finally {
      await output.close();
    }
  }

  CoreInterfaceKind _verifyFrbContract(String path) {
    ffi.DynamicLibrary library;
    try {
      library = ffi.DynamicLibrary.open(path);
    } catch (error) {
      final message = error.toString().toLowerCase();
      if (Platform.isMacOS &&
          (message.contains('code signature') ||
              message.contains('signature invalid') ||
              message.contains('not valid for use') ||
              message.contains('library validation') ||
              message.contains('system policy'))) {
        throw const CoreLibraryImportException(
          CoreLibraryImportFailure.macOSPolicy,
        );
      }
      throw const CoreLibraryImportException(
        CoreLibraryImportFailure.loadRejected,
      );
    }
    try {
      const required = [
        'frb_get_rust_content_hash',
        'frb_dart_fn_deliver_output',
      ];
      if (required.any((symbol) => !library.providesSymbol(symbol))) {
        throw const CoreLibraryImportException(
          CoreLibraryImportFailure.incompatible,
        );
      }
      if ((Platform.isWindows || Platform.isLinux || Platform.isMacOS) &&
          const [
            'fq_desktop_media_open',
            'fq_desktop_media_free',
            'fq_desktop_media_close',
          ].any((symbol) => !library.providesSymbol(symbol))) {
        throw const CoreLibraryImportException(
          CoreLibraryImportFailure.incompatible,
        );
      }
      final getHash = library
          .lookupFunction<ffi.Int32 Function(), int Function()>(
            'frb_get_rust_content_hash',
          );
      final actual = getHash();
      // Fingerprint registry gate: both registered surfaces are accepted
      // and attributed; an unknown fingerprint is rejected with the same
      // Chinese reason as before.
      final kind = knownCoreInterfaces[actual];
      if (kind == null) {
        throw const CoreLibraryImportException(
          CoreLibraryImportFailure.incompatible,
        );
      }
      return kind;
    } on CoreLibraryImportException {
      rethrow;
    } catch (error) {
      if (Platform.isMacOS) {
        final message = error.toString().toLowerCase();
        if (message.contains('code signature') ||
            message.contains('signature invalid') ||
            message.contains('not valid for use') ||
            message.contains('library validation') ||
            message.contains('system policy')) {
          throw const CoreLibraryImportException(
            CoreLibraryImportFailure.macOSPolicy,
          );
        }
      }
      throw const CoreLibraryImportException(
        CoreLibraryImportFailure.incompatible,
      );
    } finally {
      library.close();
    }
  }

  Future<void> _setReadOnly(File file, bool readOnly) async {
    if (Platform.isWindows) {
      final kernel32 = ffi.DynamicLibrary.open('kernel32.dll');
      final getAttributes = kernel32
          .lookupFunction<
            ffi.Uint32 Function(ffi.Pointer<Utf16>),
            int Function(ffi.Pointer<Utf16>)
          >('GetFileAttributesW');
      final setAttributes = kernel32
          .lookupFunction<
            ffi.Int32 Function(ffi.Pointer<Utf16>, ffi.Uint32),
            int Function(ffi.Pointer<Utf16>, int)
          >('SetFileAttributesW');
      final path = file.path.toNativeUtf16();
      try {
        final attributes = getAttributes(path);
        if (attributes == 0xffffffff) {
          throw const FileSystemException('attributes');
        }
        final updated = readOnly ? attributes | 0x1 : attributes & ~0x1;
        if (setAttributes(path, updated) == 0) {
          throw const FileSystemException('attributes');
        }
      } finally {
        calloc.free(path);
        kernel32.close();
      }
      return;
    }
    final chmodLibrary = ffi.DynamicLibrary.open(
      Platform.isAndroid
          ? 'libc.so'
          : Platform.isLinux
          ? 'libc.so.6'
          : 'libSystem.B.dylib',
    );
    final chmod = chmodLibrary
        .lookupFunction<
          ffi.Int32 Function(ffi.Pointer<Utf8>, ffi.Uint32),
          int Function(ffi.Pointer<Utf8>, int)
        >('chmod');
    final path = file.path.toNativeUtf8();
    try {
      if (chmod(path, readOnly ? 0x124 : 0x180) != 0) {
        throw const FileSystemException('chmod');
      }
    } finally {
      calloc.free(path);
      chmodLibrary.close();
    }
  }
}
