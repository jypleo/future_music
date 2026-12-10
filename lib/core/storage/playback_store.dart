import 'dart:convert';
import 'dart:io';

import '../models/music.dart';
import 'song_catalog_links.dart';
import '../playback/playback_state.dart';
import '../playback/shuffle_state.dart';

abstract interface class PlaybackStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

/// A complete snapshot replaces the old file only after its bytes are flushed.
class FilePlaybackStore implements PlaybackStore {
  FilePlaybackStore(this.file);
  final File file;
  static const maxBytes = 8 * 1024 * 1024;
  @override
  Future<String?> read() async {
    if (!await file.exists()) return null;
    if (await file.length() > maxBytes) {
      throw const FormatException('Playback snapshot too large');
    }
    return file.readAsString();
  }

  @override
  Future<void> write(String value) async {
    if (utf8.encode(value).length > maxBytes) {
      throw const FormatException('Playback snapshot too large');
    }
    await file.parent.create(recursive: true);
    final pending = File('${file.path}.pending');
    await pending.writeAsString(value, flush: true);
    await pending.rename(file.path);
  }

  @override
  Future<void> clear() async {
    for (final target in [file, File('${file.path}.pending')]) {
      if (await target.exists()) await target.delete();
    }
  }
}

/// Only stable song metadata is stored; stream URLs and playback intent are absent.
class PlaybackRecord {
  const PlaybackRecord(this.scope, this.snapshot, this.updatedAt);
  final String scope;
  final PlaybackSnapshot snapshot;
  final DateTime updatedAt;
  static const _maxMilliseconds = 7 * 24 * 60 * 60 * 1000;
  static const _maxIdentity = 9007199254740990;

  String encode() => jsonEncode({
    'schemaVersion': 2,
    'accountScope': scope,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'currentEntryId': snapshot.queue[snapshot.index].entryId,
    'positionMs': snapshot.position.inMilliseconds,
    'durationMs': snapshot.duration?.inMilliseconds,
    'mode': snapshot.repeat.name,
    'completed': snapshot.completed,
    'shuffle': snapshot.shuffle == null
        ? null
        : {
            'history': snapshot.shuffle!.history,
            'cursor': snapshot.shuffle!.cursor,
            'remaining': snapshot.shuffle!.remaining,
          },
    'entries': [
      for (final entry in snapshot.queue)
        {
          'entryId': entry.entryId,
          'songId': entry.song.id,
          'name': entry.song.name,
          'artist': entry.song.artist,
          'album': entry.song.album,
          ...songCatalogLinks(entry.song),
          'artwork': entry.song.artwork?.toString(),
          'durationMs': entry.song.duration?.inMilliseconds,
        },
    ],
  });

  factory PlaybackRecord.decode(String value) {
    if (utf8.encode(value).length > FilePlaybackStore.maxBytes) {
      throw const FormatException('Playback snapshot too large');
    }
    final json = jsonDecode(value);
    if (json is! Map<String, dynamic> ||
        ![1, 2].contains(json['schemaVersion'])) {
      throw const FormatException('Unsupported playback snapshot');
    }
    String text(dynamic value, {int maxLength = 8192}) {
      if (value is! String || value.length > maxLength) {
        throw const FormatException('Invalid playback metadata');
      }
      return value;
    }

    int integer(dynamic value, int max) {
      if (value is! int || value < 0 || value > max) {
        throw const FormatException('Invalid playback number');
      }
      return value;
    }

    Duration? duration(dynamic value) => value == null
        ? null
        : Duration(milliseconds: integer(value, _maxMilliseconds));
    final scope = text(json['accountScope'], maxLength: 128);
    if (scope.isEmpty) throw const FormatException('Missing playback scope');
    final updatedAt = DateTime.parse(text(json['updatedAt']));
    final mode = switch (json['mode']) {
      'queue' => RepeatMode.queue,
      'one' => RepeatMode.one,
      'sequence' when json['schemaVersion'] == 2 => RepeatMode.sequence,
      'shuffle' when json['schemaVersion'] == 2 => RepeatMode.shuffle,
      _ => throw const FormatException('Invalid playback mode'),
    };
    final completed = json['completed'] ?? false;
    if (completed is! bool) {
      throw const FormatException('Invalid completion state');
    }
    final rows = json['entries'];
    if (rows is! List || rows.isEmpty || rows.length > 10000) {
      throw const FormatException('Invalid playback queue');
    }
    final ids = <int>{};
    final queue = <QueueEntry>[];
    for (final row in rows) {
      if (row is! Map<String, dynamic>) {
        throw const FormatException('Invalid playback entry');
      }
      final id = integer(row['entryId'], _maxIdentity);
      if (!ids.add(id)) throw const FormatException('Duplicate queue identity');
      final songId = text(row['songId'], maxLength: 256);
      if (songId.isEmpty) throw const FormatException('Missing song identity');
      final artwork = row['artwork'] == null
          ? null
          : Uri.tryParse(text(row['artwork']));
      queue.add(
        QueueEntry(
          id,
          Song(
            id: songId,
            name: text(row['name']),
            artist: text(row['artist']),
            album: text(row['album']),
            albumId: readSongCatalogLinks(row).albumId,
            artists: readSongCatalogLinks(row).artists,
            artwork:
                artwork != null &&
                    artwork.hasAuthority &&
                    ['http', 'https'].contains(artwork.scheme)
                ? artwork
                : null,
            duration: duration(row['durationMs']),
          ),
        ),
      );
    }
    final current = integer(json['currentEntryId'], _maxIdentity);
    final index = queue.indexWhere((entry) => entry.entryId == current);
    if (index < 0) throw const FormatException('Current entry is missing');
    ShuffleState? shuffle;
    if (mode == RepeatMode.shuffle) {
      final data = json['shuffle'];
      if (data is! Map<String, dynamic>) {
        throw const FormatException('Missing shuffle state');
      }
      List<int> entries(
        dynamic raw, {
        required bool unique,
        required bool allowEmpty,
      }) {
        if (raw is! List ||
            raw.length > ShuffleState.maxHistory ||
            (!allowEmpty && raw.isEmpty)) {
          throw const FormatException('Invalid shuffle entries');
        }
        final result = raw.map((id) => integer(id, _maxIdentity)).toList();
        if (result.any((id) => !ids.contains(id)) ||
            (unique && result.toSet().length != result.length)) {
          throw const FormatException('Unknown or duplicate shuffle entry');
        }
        return result;
      }

      final history = entries(
        data['history'],
        unique: false,
        allowEmpty: false,
      );
      final cursor = integer(data['cursor'], history.length - 1);
      final remaining = entries(
        data['remaining'],
        unique: true,
        allowEmpty: true,
      );
      if (history[cursor] != current || remaining.contains(history.last)) {
        throw const FormatException('Inconsistent shuffle position');
      }
      shuffle = ShuffleState(
        history: history,
        cursor: cursor,
        remaining: remaining,
      );
    }
    final mediaDuration =
        duration(json['durationMs']) ?? queue[index].song.duration;
    final position = integer(json['positionMs'], _maxMilliseconds);
    return PlaybackRecord(
      scope,
      PlaybackSnapshot(
        queue: List.unmodifiable(queue),
        index: index,
        position: Duration(
          milliseconds: position.clamp(
            0,
            mediaDuration?.inMilliseconds ?? position,
          ),
        ),
        duration: mediaDuration,
        repeat: mode,
        shuffle: shuffle,
        completed: completed,
      ),
      updatedAt,
    );
  }
}
