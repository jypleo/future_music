import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/core/models/music.dart';

import 'quality_test_support.dart';

class _Repository extends QualityRepository {
  final lyricRequests = <Completer<SongLyrics>>[];
  @override
  Future<SongLyrics> lyrics(String songId) {
    final response = Completer<SongLyrics>();
    lyricRequests.add(response);
    return response.future;
  }
}

void main() {
  // Account changes must reload lyrics and discard a late response for the same song from the old account.
  test(
    'lyrics invalidate on account changes without publishing stale timing',
    () async {
      var profile = const Profile('old', 'Old', null);
      final repository = _Repository();
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(repository),
          accountProvider.overrideWith((_) async => profile),
        ],
      );
      addTearDown(container.dispose);
      await container.read(accountProvider.future);
      container.listen(lyricsProvider('1'), (_, _) {});
      await container.pump();
      expect(repository.lyricRequests, hasLength(1));
      profile = const Profile('new', 'New', null);
      container.invalidate(accountProvider);
      await container.read(accountProvider.future);
      await container.pump();
      expect(repository.lyricRequests, hasLength(2));
      repository.lyricRequests.last.complete(
        const SongLyrics(yrc: '[3000,500](3000,500,0)new'),
      );
      final current = await container.read(lyricsProvider('1').future);
      expect(current.single.time, const Duration(seconds: 3));
      repository.lyricRequests.first.complete(
        const SongLyrics(yrc: '[1000,500](1000,500,0)old'),
      );
      await container.pump();
      expect(container.read(lyricsProvider('1')).requireValue, same(current));
    },
  );
}
