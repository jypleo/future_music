import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/models/audio_quality.dart';
import 'package:mygo_music_mobile/features/discover/discover_screen.dart';

class _Repository implements MusicRepository {
  final requests = <({bool personalized, Completer<DiscoverFeed> response})>[];
  @override
  Future<DiscoverFeed> discover({bool personalized = false}) {
    final response = Completer<DiscoverFeed>();
    requests.add((personalized: personalized, response: response));
    return response.future;
  }

  @override
  Future<SearchPage> search(
    String query, {
    SearchCategory category = SearchCategory.songs,
    int offset = 0,
  }) => throw UnimplementedError();
  @override
  Future<PlaylistPage> playlist(String id, {int offset = 0}) =>
      throw UnimplementedError();
  @override
  Future<StreamSource> stream(
    String songId, {
    AudioQuality quality = AudioQuality.exhigh,
  }) => throw UnimplementedError();
  @override
  Future<SongLyrics> lyrics(String songId) => throw UnimplementedError();
}

void main() {
  // Pull-to-refresh must refetch the account feed instead of reusing the family cache forever.
  testWidgets('pulling discovery refreshes its network feed', (tester) async {
    final repository = _Repository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(repository),
          accountProvider.overrideWith((_) async => null),
        ],
        child: const MaterialApp(home: Scaffold(body: DiscoverScreen())),
      ),
    );
    await tester.pump();
    repository.requests.single.response.complete(const DiscoverFeed());
    await tester.pumpAndSettle();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 500));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    await tester.pump();
    expect(repository.requests, hasLength(2));
    repository.requests.last.response.complete(const DiscoverFeed());
    await tester.pumpAndSettle();
  });

  // Changing accounts must reload discovery; a late old feed cannot replace the new account's feed.
  test(
    'account changes invalidate discovery and discard old recommendations',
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
      container.listen(discoverProvider, (_, _) {});
      await container.read(accountProvider.future);
      await container.pump();
      expect(repository.requests.single.personalized, isTrue);

      profile = const Profile('new', 'New', null);
      container.invalidate(accountProvider);
      await container.read(accountProvider.future);
      await container.pump();
      expect(repository.requests, hasLength(2));
      repository.requests.last.response.complete(
        const DiscoverFeed(
          personalized: true,
          recommendedPlaylists: [Playlist(id: 'new', name: 'New')],
        ),
      );
      await container.read(discoverProvider.future);
      repository.requests.first.response.complete(
        const DiscoverFeed(
          personalized: true,
          recommendedPlaylists: [Playlist(id: 'old', name: 'Old')],
        ),
      );
      await container.pump();
      expect(
        container
            .read(discoverProvider)
            .requireValue
            .recommendedPlaylists
            .single
            .id,
        'new',
      );
    },
  );

  // A guest account must use public discovery rather than silently requesting account picks.
  test(
    'guest discovery does not request personalized recommendations',
    () async {
      final repository = _Repository();
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(repository),
          accountProvider.overrideWith((_) async => null),
        ],
      );
      addTearDown(container.dispose);
      container.listen(discoverProvider, (_, _) {});
      await container.read(accountProvider.future);
      await container.pump();
      expect(repository.requests.single.personalized, isFalse);
      repository.requests.single.response.complete(const DiscoverFeed());
      await container.read(discoverProvider.future);
    },
  );
}
