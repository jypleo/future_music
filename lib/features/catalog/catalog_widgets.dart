import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/models/music.dart';
import '../../core/network/artwork_image.dart';
import '../../core/widgets/music_widgets.dart';
import '../../core/widgets/song_actions.dart';

class CatalogArtwork extends StatelessWidget {
  const CatalogArtwork(this.uri, {super.key});
  final Uri? uri;
  @override
  Widget build(BuildContext context) => uri == null
      ? ColoredBox(color: context.musicColors.elevated)
      : Image(
          image: ResizeImage.resizeIfNeeded(1000, null, ArtworkImage(uri!)),
          fit: BoxFit.cover,
          excludeFromSemantics: true,
          errorBuilder: (_, _, _) =>
              ColoredBox(color: context.musicColors.elevated),
        );
}

void showCatalogDescription(
  BuildContext context,
  String title,
  String description,
) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .7,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                child: SelectableText(
                  description,
                  style: const TextStyle(height: 1.7),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class ArtistCredits extends StatelessWidget {
  const ArtistCredits(this.artists, {super.key});
  final List<ArtistRef> artists;
  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 2,
    runSpacing: 0,
    children: [
      for (final artist in artists)
        TextButton(
          key: ValueKey('artist-credit-${artist.id}'),
          onPressed: () => context.push('/artist/${artist.id}'),
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            alignment: Alignment.centerLeft,
          ),
          child: Text(
            '${artist.name} ›',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ],
  );
}

class CatalogSongRow extends ConsumerWidget {
  const CatalogSongRow(
    this.song, {
    super.key,
    required this.index,
    required this.onTap,
    this.artwork = true,
  });
  final Song song;
  final int index;
  final VoidCallback onTap;
  final bool artwork;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active =
        ref.watch(playbackProvider.select((s) => s.value?.song?.id)) == song.id;
    final liked =
        ref.watch(likedSongsProvider).value?.contains(song.id) ?? false;
    return ListTile(
      key: ValueKey('catalog-song-${song.id}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      leading: SizedBox(
        width: artwork ? 80 : 28,
        child: Row(
          children: [
            SizedBox(
              width: 24,
              child: active
                  ? Icon(
                      Icons.graphic_eq,
                      color: context.musicColors.accent,
                      size: 20,
                    )
                  : Text(
                      '${index + 1}',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: context.musicColors.muted),
                    ),
            ),
            if (artwork) ...[
              const SizedBox(width: 8),
              Cover(song.artwork, size: 48, radius: 7),
            ],
          ],
        ),
      ),
      title: Text(
        song.name,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: active ? context.musicColors.accent : context.musicColors.text,
          fontWeight: FontWeight.w500,
        ),
      ),
      subtitle: Text(
        artwork && song.album.isNotEmpty ? song.album : song.artist,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: context.musicColors.muted, fontSize: 12),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (artwork)
            IconButton(
              key: ValueKey('catalog-like-${song.id}'),
              tooltip: liked ? '取消喜欢' : '喜欢歌曲',
              icon: Icon(
                liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                color: liked
                    ? context.musicColors.rose
                    : context.musicColors.muted,
              ),
              onPressed: () async {
                try {
                  await ref.read(likedSongsProvider.notifier).toggle(song.id);
                } catch (error) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(SnackBar(content: Text(failureText(error))));
                  }
                }
              },
            ),
          SongActionsButton(song),
        ],
      ),
      onTap: onTap,
    );
  }
}

class CatalogPlayButton extends ConsumerWidget {
  const CatalogPlayButton(this.songs, {super.key, required this.label});
  final List<Song> songs;
  final String label;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
    child: FilledButton.icon(
      key: const ValueKey('catalog-play-all'),
      onPressed: songs.isEmpty
          ? null
          : () => ref.read(playerProvider).playSongs(songs),
      icon: const Icon(Icons.play_arrow_rounded),
      label: Text('$label（${songs.length}）'),
    ),
  );
}

class CatalogTabsHeader extends SliverPersistentHeaderDelegate {
  CatalogTabsHeader(this.child);
  final Widget child;
  @override
  double get minExtent => 64;
  @override
  double get maxExtent => 64;
  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => SizedBox.expand(
    child: Material(color: context.musicColors.surface, child: child),
  );
  @override
  bool shouldRebuild(CatalogTabsHeader oldDelegate) =>
      child != oldDelegate.child;
}
