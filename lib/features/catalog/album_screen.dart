import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/models/catalog.dart';
import '../../core/widgets/music_widgets.dart';
import 'catalog_providers.dart';
import 'catalog_widgets.dart';

class AlbumScreen extends ConsumerWidget {
  const AlbumScreen({super.key, required this.id});
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(albumPageProvider(id));
    return Scaffold(
      body: AuroraBackground(
        child: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(albumPageProvider(id));
              try {
                await ref.read(albumPageProvider(id).future);
              } catch (_) {}
            },
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                const SliverAppBar(title: Text('专辑'), pinned: true),
                ...page.when(
                  skipLoadingOnRefresh: false,
                  skipLoadingOnReload: false,
                  loading: () => [
                    const SliverFillRemaining(
                      child: Center(child: CircularProgressIndicator()),
                    ),
                  ],
                  error: (error, _) => [
                    SliverFillRemaining(
                      child: PageMessage(
                        failureText(error),
                        retry: () => ref.invalidate(albumPageProvider(id)),
                      ),
                    ),
                  ],
                  data: (page) => [
                    SliverToBoxAdapter(child: _AlbumHeader(page.album)),
                    SliverToBoxAdapter(
                      child: CatalogPlayButton(page.songs, label: '播放全部'),
                    ),
                    if (page.songs.isEmpty)
                      const SliverToBoxAdapter(
                        child: PageMessage('这张专辑暂无可用歌曲'),
                      ),
                    SliverList.builder(
                      itemCount: page.songs.length,
                      itemBuilder: (_, index) => CatalogSongRow(
                        page.songs[index],
                        index: index,
                        artwork: false,
                        onTap: () => ref
                            .read(playerProvider)
                            .playSongs(page.songs, index: index),
                      ),
                    ),
                    const SliverToBoxAdapter(child: SizedBox(height: 24)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: const SafeArea(top: false, child: MiniPlayer()),
    );
  }
}

class _AlbumHeader extends StatelessWidget {
  const _AlbumHeader(this.album);
  final AlbumProfile album;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final stacked =
            MediaQuery.textScalerOf(context).scale(14) > 19 ||
            constraints.maxWidth < 340;
        final record = SizedBox(
          width: stacked ? 170 : 132,
          height: stacked ? 184 : 146,
          child: Stack(
            children: [
              Positioned(
                top: 0,
                right: 0,
                child: Container(
                  width: stacked ? 156 : 120,
                  height: stacked ? 156 : 120,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: context.musicColors.record,
                    border: Border.all(
                      color: context.musicColors.outline,
                      width: 5,
                    ),
                  ),
                  child: Center(
                    child: Icon(
                      Icons.album_outlined,
                      color: context.musicColors.elevated,
                      size: 70,
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                bottom: 0,
                child: Cover(
                  album.artwork,
                  size: stacked ? 156 : 120,
                  radius: 12,
                ),
              ),
            ],
          ),
        );
        final info = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              album.name,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w600,
                height: 1.3,
              ),
            ),
            if (album.artists.isNotEmpty) ArtistCredits(album.artists),
            Text(
              '发行时间：${albumDate(album.publishedAt)}',
              style: TextStyle(color: context.musicColors.muted, fontSize: 12),
            ),
            if (album.company.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  album.company,
                  style: TextStyle(
                    color: context.musicColors.muted,
                    fontSize: 12,
                  ),
                ),
              ),
            if (album.type.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  album.type,
                  style: TextStyle(
                    color: context.musicColors.accent,
                    fontSize: 12,
                  ),
                ),
              ),
          ],
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (stacked) ...[
              Center(child: record),
              const SizedBox(height: 20),
              info,
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  record,
                  const SizedBox(width: 18),
                  Expanded(child: info),
                ],
              ),
            if (album.description.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: InkWell(
                  key: const ValueKey('album-description'),
                  onTap: () => showCatalogDescription(
                    context,
                    '专辑介绍',
                    album.description,
                  ),
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            album.description.replaceAll('\n', ' '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: context.musicColors.muted,
                              height: 1.5,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          color: context.musicColors.muted,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );
}
