import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../core/models/music.dart';
import '../../core/widgets/music_widgets.dart';

final searchUserPlaylistsProvider = FutureProvider.autoDispose
    .family<List<Playlist>, String>(
      (ref, id) {
        ref.watch(accountProvider);
        return ref.watch(libraryRepositoryProvider).userPlaylists(id);
      },
      dependencies: [accountProvider, libraryRepositoryProvider],
      retry: (_, _) => null,
    );

class SearchUserScreen extends ConsumerWidget {
  const SearchUserScreen({super.key, required this.id, this.profile});
  final String id;
  final Profile? profile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlists = ref.watch(searchUserPlaylistsProvider(id));
    return Scaffold(
      appBar: AppBar(title: Text(profile?.name ?? '用户歌单')),
      body: playlists.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(
          child: PageMessage(
            failureText(error),
            retry: () => ref.invalidate(searchUserPlaylistsProvider(id)),
          ),
        ),
        data: (items) => RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(searchUserPlaylistsProvider(id));
            try {
              await ref.read(searchUserPlaylistsProvider(id).future);
            } catch (_) {}
          },
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              if (profile != null)
                ListTile(
                  leading: Cover(profile!.artwork, radius: 28),
                  title: Text(profile!.name),
                  subtitle: const Text('公开歌单'),
                ),
              if (items.isEmpty) const PageMessage('暂无可访问的公开歌单'),
              for (final playlist in items)
                ListTile(
                  key: ValueKey('user-playlist-${playlist.id}'),
                  leading: Cover(playlist.artwork),
                  title: Text(playlist.name),
                  subtitle: Text('${playlist.count} 首 · ${playlist.creator}'),
                  onTap: () => context.push('/playlist/${playlist.id}'),
                ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: const SafeArea(top: false, child: MiniPlayer()),
    );
  }
}
