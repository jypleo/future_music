import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/audio_quality.dart';
import '../core/models/music.dart';
import '../core/models/music_platform.dart';
import '../core/models/music_source.dart';
import '../core/sources/lx_runtime.dart';
import '../core/storage/playback_store.dart';

typedef SourceRuntimeFactory = Future<MusicSourceRuntime> Function(
  SourceScript,
);

class MusicSourceController {
  MusicSourceController({
    required this.store,
    SourceScript? script,
    List<MusicSourceEntry> bundledSources = const [],
    SourceRuntimeFactory? createRuntime,
    this.beforeChange,
  }) : createRuntime = createRuntime ?? LxRuntime.load,
       _defaultScript = script,
       _bundledSources = List.unmodifiable([
         if (script != null)
           MusicSourceEntry(id: 'builtin', name: script.name, script: script),
         ...bundledSources,
       ]),
       _installedBuiltinIds = {
         if (script != null) 'builtin',
         ...bundledSources.map((e) => e.id),
       },
       _entries = [
         if (script != null)
           MusicSourceEntry(id: 'builtin', name: script.name, script: script),
         ...bundledSources,
       ],
       _selectedId = script != null
           ? 'builtin'
           : bundledSources.firstOrNull?.id;
  final PlaybackStore store;
  final SourceRuntimeFactory createRuntime;
  final SourceScript? _defaultScript;
  final List<MusicSourceEntry> _bundledSources;
  Set<String> _installedBuiltinIds;
  Future<void> Function()? beforeChange;
  List<MusicSourceEntry> _entries;
  List<MusicSourceEntry> get entries => List.unmodifiable(_entries);
  int get missingBundledCount => _bundledSources
      .where(
        (b) => !_entries.any(
          (e) => e.id == b.id || e.script.script == b.script.script,
        ),
      )
      .length;

  /// 将打包在应用内但当前列表中缺失的内置音源重新恢复。
  Future<void> restoreBundledSources() => _write(() async {
    final missing = _bundledSources
        .where(
          (b) => !_entries.any(
            (e) => e.id == b.id || e.script.script == b.script.script,
          ),
        )
        .toList();
    if (missing.isEmpty) return;
    final next = [..._entries];
    for (final entry in missing) {
      if (next.length >= 20) break;
      next.add(entry);
      _installedBuiltinIds.add(entry.id);
    }
    final nextSelected = _selectedId ?? next.firstOrNull?.id;
    await store.write(
      _encode(next, nextSelected, _platformEnabled, autoSwitch),
    );
    _entries = next;
    _selectedId = nextSelected;
    _notify();
  });
  String? _selectedId;
  String? get selectedId => _selectedId;
  MusicSourceEntry? get selected =>
      _entries.where((e) => e.id == _selectedId).firstOrNull;
  SourceScript get script =>
      selected?.script ??
      _defaultScript ??
      (throw const MusicFailure('请先添加一个音源'));
  Map<MusicPlatform, bool> _platformEnabled = {
    for (final platform in MusicPlatform.values) platform: false,
  };
  bool isEnabledFor(MusicPlatform platform) =>
      _platformEnabled[platform] == true;
  bool get enabled => _platformEnabled.values.any((v) => v);
  bool autoSwitch = false, busy = false;
  String? notice;
  MusicSourceRuntime? _runtime;
  String? _runtimeId;
  int _generation = 0, _resolution = 0, _revision = 0;
  bool _disposed = false;
  Future<void> _writeTail = Future.value();
  final _changes = StreamController<int>.broadcast(sync: true);
  Stream<int> get changes => _changes.stream;
  void _notify() {
    if (!_disposed) _changes.add(++_revision);
  }

  Future<void> initialize() async {
    try {
      final raw = await store.read();
      if (raw == null) return;
      final data = jsonDecode(raw) as Map;
      List<MusicSourceEntry> saved;
      String? id;
      if (data['schemaVersion'] == 1) {
        final source = SourceScript(data['script'] as String);
        saved = [
          MusicSourceEntry(id: 'legacy', name: source.name, script: source),
        ];
        id = 'legacy';
      } else if (data['schemaVersion'] == 2) {
        final rows = data['sources'] as List;
        if (rows.length > 20) throw const FormatException();
        saved = [
          for (final row in rows)
            MusicSourceEntry(
              id: row['id'] as String,
              name: _name(row['name'] as String),
              script: SourceScript(row['script'] as String),
            ),
        ];
        if (saved.map((e) => e.id).toSet().length != saved.length ||
            saved.any(
              (e) => !RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(e.id),
            )) {
          throw const FormatException();
        }
        id = data['selectedId'] as String?;
        if (saved.isNotEmpty && !saved.any((e) => e.id == id)) {
          throw const FormatException();
        }
        if (saved.isEmpty) id = null;
      } else {
        throw const FormatException();
      }
      final installed = data['installedBuiltinIds'];
      if (installed != null &&
          (installed is! List ||
              installed.length > 128 ||
              installed.any(
                (v) =>
                    v is! String ||
                    !RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(v),
              ))) {
        throw const FormatException();
      }
      _installedBuiltinIds = {
        // Old releases always shipped the original builtin; keep deletions respected.
        if (installed == null) 'builtin',
        if (installed is List) ...installed.cast<String>(),
      };
      final savedPlatforms = _decodePlatformEnabled(data);
      final anySavedEnabled = savedPlatforms.values.any((v) => v);
      var addedBuiltin = false;
      for (final entry in _bundledSources) {
        if (_installedBuiltinIds.contains(entry.id)) continue;
        final exists = saved.any(
          (e) => e.id == entry.id || e.script.script == entry.script.script,
        );
        if (!exists && saved.length >= 20) continue;
        final next = exists ? saved : [...saved, entry];
        // Respect the same storage limit when upgrading a nearly full list.
        _installedBuiltinIds.add(entry.id);
        try {
          _encode(
            next,
            id ?? next.firstOrNull?.id,
            savedPlatforms,
            data['autoSwitch'] == true,
          );
        } on MusicFailure {
          _installedBuiltinIds.remove(entry.id);
          continue;
        }
        saved = next;
        addedBuiltin = true;
      }
      _entries = saved;
      _selectedId = id ?? saved.firstOrNull?.id;
      autoSwitch = data['autoSwitch'] == true;
      final restoredPlatforms = selected == null
          ? _allPlatforms(false)
          : savedPlatforms;
      if (addedBuiltin) {
        try {
          await _write(
            () => store.write(
              _encode(_entries, _selectedId, restoredPlatforms, autoSwitch),
            ),
          );
        } catch (_) {
          notice = '内置音源已添加，但配置保存失败';
        }
      }
      if (anySavedEnabled && selected != null) {
        _platformEnabled = restoredPlatforms;
        try {
          _runtime = await createRuntime(selected!.script);
          _runtimeId = _selectedId;
        } catch (_) {
          // A broken saved source may recover or fall back at playback time.
          notice = '当前音源初始化失败，播放时将重试';
        }
      }
    } catch (_) {
      _platformEnabled = _allPlatforms(false);
      notice = '第三方音源恢复失败，已使用官方音源';
    }
  }

  static Map<MusicPlatform, bool> _allPlatforms(bool value) => {
    for (final platform in MusicPlatform.values) platform: value,
  };

  static Map<MusicPlatform, bool> _decodePlatformEnabled(Map data) {
    final raw = data['enabledPlatforms'];
    if (raw is Map) {
      return {
        for (final platform in MusicPlatform.values)
          platform: raw[platform.name] == true,
      };
    }
    return _allPlatforms(data['enabled'] == true);
  }

  String _name(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty || trimmed.length > 100) {
      throw const MusicFailure('音源名称应为 1–100 个字符');
    }
    return trimmed;
  }

  MusicSourceEntry _entry(String id) =>
      _entries.where((e) => e.id == id).firstOrNull ??
      (throw const MusicFailure('音源已被删除'));
  String _id() => List.generate(
    24,
    (_) => Random.secure().nextInt(16).toRadixString(16),
  ).join();
  String _encode(
    List<MusicSourceEntry> list,
    String? id,
    Map<MusicPlatform, bool> platforms,
    bool automatic,
  ) {
    final anyEnabled = platforms.values.any((v) => v);
    final value = jsonEncode({
      'schemaVersion': 2,
      'enabled': anyEnabled,
      'enabledPlatforms': {
        for (final platform in MusicPlatform.values)
          platform.name: platforms[platform] == true,
      },
      'autoSwitch': automatic,
      'selectedId': id,
      'installedBuiltinIds': _installedBuiltinIds.toList(),
      'sources': [
        for (final e in list)
          {'id': e.id, 'name': e.name, 'script': e.script.script},
      ],
    });
    if (utf8.encode(value).length > 8 * 1024 * 1024) {
      throw const MusicFailure('音源列表总大小不能超过 8 MB');
    }
    return value;
  }

  Future<void> _write(Future<void> Function() action) {
    final next = _writeTail.then((_) => action());
    _writeTail = next.catchError((Object _) {});
    return next;
  }

  Future<void> _change(Future<void> Function() action) async {
    if (busy || _disposed) throw const MusicFailure('音源正在修改，请稍后再试');
    busy = true;
    _notify();
    try {
      await action();
    } finally {
      busy = false;
      _notify();
    }
  }

  Future<void> _commit(
    List<MusicSourceEntry> next,
    String? id,
    Map<MusicPlatform, bool> platforms,
    bool automatic, {
    MusicSourceRuntime? runtime,
    bool affectsPlayback = false,
  }) async {
    final normalized = {
      for (final platform in MusicPlatform.values)
        platform: platforms[platform] == true,
    };
    final encoded = _encode(next, id, normalized, automatic);
    if (affectsPlayback) {
      ++_generation;
      ++_resolution;
      await beforeChange?.call();
    }
    await _write(() => store.write(encoded));
    final old = _runtime;
    _entries = next;
    _selectedId = id;
    _platformEnabled = normalized;
    autoSwitch = automatic;
    if (affectsPlayback) {
      _runtime = runtime;
      _runtimeId = runtime == null ? null : id;
    }
    notice = null;
    _notify();
    if (affectsPlayback && !identical(old, runtime)) await old?.dispose();
  }

  /// 一键开启或关闭全部平台的第三方音源。
  Future<void> setEnabled(bool value) async {
    final target = _allPlatforms(value);
    final same = MusicPlatform.values.every(
      (p) => _platformEnabled[p] == target[p],
    );
    if (same) return;
    await _change(() async {
      if (value && selected == null) throw const MusicFailure('请先添加一个音源');
      final runtime = value ? (_runtime ?? await createRuntime(script)) : null;
      final created = value && !identical(runtime, _runtime);
      try {
        await _commit(
          _entries,
          _selectedId,
          target,
          autoSwitch,
          runtime: runtime,
          affectsPlayback: true,
        );
      } catch (_) {
        if (created) await runtime?.dispose();
        rethrow;
      }
    });
  }

  /// 独立开启或关闭单个平台（网易云 / QQ 音乐）的第三方音源。
  Future<void> setPlatformEnabled(MusicPlatform platform, bool value) async {
    if (isEnabledFor(platform) == value) return;
    await _change(() async {
      if (value && selected == null) throw const MusicFailure('请先添加一个音源');
      final nextPlatforms = {..._platformEnabled, platform: value};
      final anyEnabled = nextPlatforms.values.any((v) => v);
      final runtime = anyEnabled
          ? (_runtime ?? await createRuntime(script))
          : null;
      final created = anyEnabled && !identical(runtime, _runtime);
      try {
        await _commit(
          _entries,
          _selectedId,
          nextPlatforms,
          autoSwitch,
          runtime: runtime,
          affectsPlayback: true,
        );
      } catch (_) {
        if (created) await runtime?.dispose();
        rethrow;
      }
    });
  }

  Future<void> setAutoSwitch(bool value) => _change(() async {
    if (autoSwitch == value) return;
    // Invalidate attempts that captured the previous fallback policy.
    ++_generation;
    ++_resolution;
    await _commit(_entries, _selectedId, _platformEnabled, value);
  });

  Future<String> add(String code, {String? name}) async {
    late String id;
    await _change(() async {
      if (_entries.length >= 20) throw const MusicFailure('最多保存 20 个音源');
      final source = SourceScript(code);
      if (_entries.any((e) => e.script.script == code)) {
        throw const MusicFailure('此音源已在列表中');
      }
      final label = _name(
        name == null || name.trim().isEmpty ? source.name : name,
      );
      final runtime = await createRuntime(source);
      try {
        id = _id();
        await _commit(
          [..._entries, MusicSourceEntry(id: id, name: label, script: source)],
          _selectedId ?? id,
          _platformEnabled,
          autoSwitch,
        );
      } finally {
        await runtime.dispose();
      }
    });
    return id;
  }

  Future<void> update(String id, {String? name, String? code}) =>
      _change(() async {
        final old = _entry(id),
            source = code == null ? _entry(id).script : SourceScript(code);
        final next = MusicSourceEntry(
          id: id,
          name: name == null ? old.name : _name(name),
          script: source,
        );
        final affects = id == _selectedId && code != null;
        final runtime = code == null ? null : await createRuntime(source);
        try {
          await _commit(
            [for (final e in _entries) e.id == id ? next : e],
            _selectedId,
            _platformEnabled,
            autoSwitch,
            runtime: affects && enabled ? runtime : null,
            affectsPlayback: affects,
          );
        } catch (_) {
          await runtime?.dispose();
          rethrow;
        }
        if (!affects || !enabled) await runtime?.dispose();
      });
  // Kept for existing clients that replace the selected script directly.
  Future<void> replace(String code) async {
    if (selectedId == null) {
      await add(code);
      return;
    }
    final source = SourceScript(code);
    await update(selectedId!, code: code, name: source.name);
  }

  Future<void> select(String id) => _change(() async {
    final next = _entry(id);
    if (id == _selectedId) return;
    final runtime = enabled ? await createRuntime(next.script) : null;
    try {
      await _commit(
        _entries,
        id,
        _platformEnabled,
        autoSwitch,
        runtime: runtime,
        affectsPlayback: true,
      );
    } catch (_) {
      await runtime?.dispose();
      rethrow;
    }
  });
  Future<void> remove(String id) => _change(() async {
    _entry(id);
    final list = _entries.where((e) => e.id != id).toList();
    final current = id == _selectedId;
    final nextId = current ? list.firstOrNull?.id : _selectedId;
    final nextPlatforms = list.isEmpty
        ? _allPlatforms(false)
        : _platformEnabled;
    final use = nextPlatforms.values.any((v) => v);
    final runtime = current && use
        ? await createRuntime(list.first.script)
        : null;
    try {
      await _commit(
        list,
        nextId,
        nextPlatforms,
        autoSwitch,
        runtime: runtime,
        affectsPlayback: current,
      );
    } catch (_) {
      await runtime?.dispose();
      rethrow;
    }
  });

  Future<StreamSource> resolve(
    MusicRepository official,
    Song song,
    AudioQuality quality, {
    Future<bool> Function(StreamSource)? load,
    bool Function()? isCurrent,
    Set<String> failedSourceIds = const {},
  }) async {
    if (busy) throw const MusicFailure('音源正在修改，请稍后播放');
    final platform = platformForId(song.id);
    if (!isEnabledFor(platform)) {
      final result = await official.stream(song.id, quality: quality);
      if (isCurrent?.call() == false) throw const MusicFailure('播放已更改');
      if (load != null && !await load(result)) {
        throw const MusicFailure('播放已更改');
      }
      return result;
    }
    if (official is! SourceTrackRepository || selected == null) {
      throw const MusicFailure('第三方音源暂不可用');
    }
    final generation = _generation, request = ++_resolution;
    bool valid() =>
        !_disposed &&
        !busy &&
        generation == _generation &&
        request == _resolution &&
        (isCurrent?.call() ?? true);
    void check() {
      if (!valid()) throw const MusicFailure('音源或歌曲已更改');
    }

    final source = platform.lxSourceKey;
    final track = await (official as SourceTrackRepository).sourceTrack(
      song.id,
    );
    check();
    final order = [
      selected!,
      if (autoSwitch) ..._entries.where((e) => e.id != _selectedId),
    ];
    Object? lastError;
    for (final entry in order) {
      check();
      if (failedSourceIds.contains(entry.id)) continue;
      if (!_entries.any(
        (e) => e.id == entry.id && identical(e.script, entry.script),
      )) {
        continue;
      }
      MusicSourceRuntime? candidate;
      var temporary = false;
      try {
        if (_runtimeId == entry.id && _runtime != null) {
          candidate = _runtime;
        } else {
          candidate = await createRuntime(entry.script);
          temporary = true;
        }
        check();
        final type = candidate!.capabilities.quality(source, quality);
        final uri = await candidate.musicUrl(
          source,
          type,
          track.lxInfo(song, source),
        );
        check();
        final result = StreamSource(
          uri,
          quality.level,
          sourceId: entry.id,
          format: type.startsWith('flac') || type == 'hires' ? 'flac' : 'mp3',
        );
        if (load != null && !await load(result)) {
          check();
          throw const MusicFailure('音频加载失败');
        }
        check();
        if (entry.id != _selectedId && load != null) {
          await _write(() async {
            check();
            if (!_entries.any(
              (e) => e.id == entry.id && identical(e.script, entry.script),
            )) {
              throw const MusicFailure('音源已修改');
            }
            try {
              await store.write(
                _encode(_entries, entry.id, _platformEnabled, autoSwitch),
              );
            } catch (_) {
              notice = '已切换音源，但配置保存失败';
            }
            if (!valid()) {
              await store.write(
                _encode(_entries, _selectedId, _platformEnabled, autoSwitch),
              );
              check();
            }
            final old = _runtime;
            _selectedId = entry.id;
            _runtime = candidate;
            _runtimeId = entry.id;
            temporary = false;
            if (notice != '已切换音源，但配置保存失败') {
              notice = '已自动切换到 ${entry.name}';
            }
            _notify();
            await old?.dispose();
          });
        }
        return result;
      } catch (error) {
        check();
        lastError = error;
      } finally {
        if (temporary) await candidate?.dispose();
      }
    }
    throw lastError is MusicFailure
        ? lastError
        : const MusicFailure('当前音质的所有音源均不可用');
  }

  Future<void> dispose() async {
    _disposed = true;
    ++_generation;
    ++_resolution;
    await _writeTail;
    await _runtime?.dispose();
    await _changes.close();
  }
}

final musicSourceControllerProvider = Provider<MusicSourceController?>(
  (ref) => null,
);
final musicSourceChangesProvider = StreamProvider<int>((ref) {
  final controller = ref.watch(musicSourceControllerProvider);
  return controller?.changes ?? Stream.value(0);
});
