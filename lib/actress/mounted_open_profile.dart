import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'actress_generic_db.dart';

/// 挂载库「打开档案」层（2026-12-04 演员库本地数据库免重载批，
/// 与凡人侧同设计对齐，见 hongmeng_fanqie_base/
/// ACTRESS_LOCALDB_PERSIST.md 对表）：
///
/// 两层落盘，分工不混——
/// - 登记层（原有，不动）：[MountedLibraryStore] 存「有哪些库」
///   （path/name/sizeBytes/mountedAtMs），管不用重新选文件；
/// - 档案层（本文件）：存「打开成果」——文件戳（大小＋修改
///   时间）、探结构认出的结构映射、分类/总数缓存。管下次打
///   开不用重新加载：戳全对上就按档案直连，零探结构、零全
///   表统计。
///
/// 档案层全部方法失败吞错降级：读不到档案＝当没打开过、走
/// 探结构老路，绝不因档案坏了挡住打开库。

/// 一份挂载库的打开档案（按 path 分条）。
class MountedOpenProfile {
  const MountedOpenProfile({
    required this.path,
    required this.sizeBytes,
    required this.mtimeMs,
    required this.mapping,
    required this.relations,
    required this.useRowId,
    required this.categories,
    required this.totalCount,
    required this.savedAtMs,
  });

  /// 挂载库文件路径（与登记层的 path 同键）。
  final String path;

  /// 文件戳：打开那一刻 stat 的大小与修改时间（毫秒）。
  final int sizeBytes;
  final int mtimeMs;

  /// 结构映射：探结构认出的作品表映射（表名/角色→列名/
  /// 全列名/id 列）。
  final GenericDbTableMapping mapping;

  /// 副表关系（播放地址/封面在副表时按它取）。
  final List<GenericDbRelation> relations;

  /// 作品表无 id 列时是否用 rowid 当行键（探结构时验过）。
  final bool useRowId;

  /// 打开成果·分类（名＋计数）：null＝还没数过；空表＝数过
  /// 且没分类。两者不许混——混了下次打开就分不清「直接用」
  /// 还是「还要数一次」。
  final List<({String name, int count})>? categories;

  /// 打开成果·总数：null＝还没数过。
  final int? totalCount;

  /// 档案写入时刻（毫秒）。
  final int savedAtMs;

  /// 戳判定：大小与修改时间都与当前 stat 相同才算对上。
  bool stampMatches({required int sizeBytes, required int mtimeMs}) =>
      this.sizeBytes == sizeBytes && this.mtimeMs == mtimeMs;

  /// 回写打开成果（分类/总数现算出来时补全档案）：只填不清空，
  /// 没传的沿用档案里已有的。
  MountedOpenProfile withResults({
    List<({String name, int count})>? categories,
    int? totalCount,
    required int savedAtMs,
  }) => MountedOpenProfile(
    path: path,
    sizeBytes: sizeBytes,
    mtimeMs: mtimeMs,
    mapping: mapping,
    relations: relations,
    useRowId: useRowId,
    categories: categories ?? this.categories,
    totalCount: totalCount ?? this.totalCount,
    savedAtMs: savedAtMs,
  );

  Map<String, dynamic> toJson() => {
    'path': path,
    'sizeBytes': sizeBytes,
    'mtimeMs': mtimeMs,
    'mapping': {
      'table': mapping.table,
      'columns': {
        for (final e in mapping.columns.entries) e.key.name: e.value,
      },
      'allColumns': mapping.allColumns,
      'idColumn': mapping.idColumn,
    },
    'relations': [
      for (final r in relations)
        {
          'table': r.table,
          'foreignKey': r.foreignKey,
          'primaryKey': r.primaryKey,
          'columns': {
            for (final e in r.columns.entries) e.key.name: e.value,
          },
        },
    ],
    'useRowId': useRowId,
    'categories': categories == null
        ? null
        : [
            for (final c in categories!)
              {'name': c.name, 'count': c.count},
          ],
    'totalCount': totalCount,
    'savedAtMs': savedAtMs,
  };

  factory MountedOpenProfile.fromJson(Map<String, dynamic> json) {
    final mappingJson = json['mapping'] as Map<String, dynamic>;
    final relationsJson = json['relations'] as List? ?? const [];
    final categoriesJson = json['categories'];
    return MountedOpenProfile(
      path: (json['path'] as String?) ?? '',
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      mtimeMs: (json['mtimeMs'] as num?)?.toInt() ?? 0,
      mapping: GenericDbTableMapping(
        table: (mappingJson['table'] as String?) ?? '',
        columns: _rolesFromJson(mappingJson['columns']),
        allColumns: [
          for (final c in (mappingJson['allColumns'] as List?) ?? const [])
            c.toString(),
        ],
        idColumn: mappingJson['idColumn'] as String?,
      ),
      relations: [
        for (final r in relationsJson)
          if (r is Map<String, dynamic>)
            GenericDbRelation(
              table: (r['table'] as String?) ?? '',
              foreignKey: (r['foreignKey'] as String?) ?? '',
              primaryKey: (r['primaryKey'] as String?) ?? '',
              columns: _rolesFromJson(r['columns']),
            ),
      ],
      useRowId: json['useRowId'] == true,
      categories: categoriesJson is List
          ? [
              for (final c in categoriesJson)
                if (c is Map)
                  (
                    name: c['name']?.toString() ?? '',
                    count: (c['count'] as num?)?.toInt() ?? 0,
                  ),
            ]
          : null,
      totalCount: (json['totalCount'] as num?)?.toInt(),
      savedAtMs: (json['savedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 角色→列名映射的 JSON 读回：角色名对不上现行枚举的跳过
/// （档案来自旧版时不整份作废）。
Map<GenericDbRole, String> _rolesFromJson(Object? raw) {
  final out = <GenericDbRole, String>{};
  if (raw is Map) {
    final byName = GenericDbRole.values.asNameMap();
    for (final e in raw.entries) {
      final role = byName[e.key.toString()];
      final column = e.value?.toString() ?? '';
      if (role != null && column.isNotEmpty) out[role] = column;
    }
  }
  return out;
}

/// 打开档案存储：一个 JSON 文件落应用文档目录，按 path 分条。
/// 无内存缓存——每次读直读盘（小文件），保证读取器与管理页
/// 两处看到同一份真相，不会一处清了档案另一处还拿着旧的。
class MountedOpenProfileStore {
  MountedOpenProfileStore({Future<Directory> Function()? directoryResolver})
    : _directoryResolver = directoryResolver ?? _defaultDirectory;

  static final MountedOpenProfileStore instance = MountedOpenProfileStore();

  static Future<Directory> _defaultDirectory() =>
      getApplicationDocumentsDirectory();

  final Future<Directory> Function() _directoryResolver;

  Future<File> _file() async {
    final dir = await _directoryResolver();
    return File(p.join(dir.path, 'mounted_open_profiles.json'));
  }

  /// 读全部档案（按 path 分条）。文件不在/坏了回空——当没
  /// 打开过处理，绝不抛错挡功能。
  Future<Map<String, MountedOpenProfile>> loadAll() async {
    try {
      final file = await _file();
      if (!await file.exists()) return {};
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return {};
      final out = <String, MountedOpenProfile>{};
      for (final entry in decoded.entries) {
        final raw = entry.value;
        if (raw is! Map<String, dynamic>) continue;
        try {
          final profile = MountedOpenProfile.fromJson(raw);
          if (profile.path.isNotEmpty) out[entry.key] = profile;
        } catch (_) {
          // 单条坏了只丢单条，不连累其他库的档案。
        }
      }
      return out;
    } catch (_) {
      return {};
    }
  }

  Future<MountedOpenProfile?> read(String path) async =>
      (await loadAll())[path];

  Future<void> save(MountedOpenProfile profile) async {
    try {
      final all = await loadAll();
      all[profile.path] = profile;
      await _writeAll(all);
    } catch (_) {
      // 落不下不挡功能：本次打开照常，下次再探一次。
    }
  }

  Future<void> remove(String path) async {
    try {
      final all = await loadAll();
      if (all.remove(path) != null) await _writeAll(all);
    } catch (_) {
      // 清不掉不挡功能：戳判定还会再挡一次。
    }
  }

  Future<void> _writeAll(Map<String, MountedOpenProfile> all) async {
    final file = await _file();
    await file.writeAsString(
      jsonEncode({
        for (final e in all.entries) e.key: e.value.toJson(),
      }),
    );
  }
}

/// 挂载库逐份打开状态（页面明示用，三态不许混）。
enum MountedOpenState {
  /// 登记在＋文件在＋档案在且戳对上：下次打开直接接上。
  openedBefore,

  /// 登记在＋文件在，但无档案或戳对不上：打开要探一次。
  notOpenedYet,

  /// 登记在但文件已不在：已回到未打开状态。
  fileMissing,
}

/// 三态的用户可见文案（与凡人侧同口径）。
String mountedOpenStateLabel(MountedOpenState state) => switch (state) {
  MountedOpenState.openedBefore => '已打开过 · 下次直接接上，不用重新加载',
  MountedOpenState.notOpenedYet => '还没打开过',
  MountedOpenState.fileMissing => '文件找不到了 · 已回到未打开状态',
};

/// 判定一份挂载库的打开状态：文件不在时同步清掉它的档案
/// （失效绝不静默假装还在），回 [MountedOpenState.fileMissing]。
Future<MountedOpenState> resolveMountedOpenState(
  String path, {
  MountedOpenProfileStore? store,
}) async {
  final s = store ?? MountedOpenProfileStore.instance;
  final file = File(path);
  if (!file.existsSync()) {
    await s.remove(path);
    return MountedOpenState.fileMissing;
  }
  final profile = await s.read(path);
  if (profile == null) return MountedOpenState.notOpenedYet;
  try {
    final stat = file.statSync();
    if (profile.stampMatches(
      sizeBytes: stat.size,
      mtimeMs: stat.modified.millisecondsSinceEpoch,
    )) {
      return MountedOpenState.openedBefore;
    }
  } catch (_) {
    // stat 读不出按没打开过处理，打开时再如实报错。
  }
  return MountedOpenState.notOpenedYet;
}
