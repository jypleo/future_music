import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/models/music.dart';
import '../../core/widgets/music_widgets.dart';
import '../../core/widgets/tv_focusable.dart';
import 'soda_discover_section.dart';

class DiscoverScreen extends ConsumerWidget {
  const DiscoverScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final platform = ref.watch(currentPlatformProvider);
    final feed = ref.watch(discoverProvider);
    final profile = ref.watch(accountProvider).value;
    final now = DateTime.now();
    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(accountProvider);
          refreshDiscovery(ref);
          if (platform.isSoda) {
            ref.invalidate(sodaScenesProvider);
            ref.invalidate(sodaExploreProvider);
          }
          try {
            await ref.read(discoverProvider.future);
          } catch (_) {
            // The page renders a retry action for failures.
          }
        },
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 24, 16, 24),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${now.month}月${now.day}日 ${_weekdays[now.weekday - 1]}',
                            style: TextStyle(
                              color: context.musicColors.muted,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            platform.label,
                            style: TextStyle(
                              color: context.musicColors.accent,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '${_greeting(now.hour)}${profile == null ? '' : '，${profile.name}'}',
                            style: const TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '搜索音乐',
                      onPressed: () => context.go('/search'),
                      icon: const Icon(Icons.search, size: 28),
                    ),
                  ],
                ),
              ),
            ),
            ...feed.when(
              skipLoadingOnReload: false,
              skipLoadingOnRefresh: false,
              data: (data) => [
                if (data.dailySongs.isNotEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    sliver: SliverToBoxAdapter(
                      child: DailyRecommendationCard(
                        songs: data.dailySongs,
                        platform: platform,
                        onOpen: () => context.push('/daily'),
                        onPlay: () =>
                            ref.read(playerProvider).playSongs(data.dailySongs),
                      ),
                    ),
                  )
                else
                  SliverToBoxAdapter(
                    child: PageMessage(
                      data.errors[DiscoverSection.daily] ?? '今日暂无推荐歌曲',
                      retry: () => refreshDiscovery(ref),
                    ),
                  ),
                if (platform.isSoda) ...SodaDiscoverSlivers.build(context, ref),
                if (data.personalized)
                  ..._playlistSection(
                    context,
                    ref,
                    '今日为你推荐',
                    data.recommendedPlaylists,
                    error: data.errors[DiscoverSection.recommended],
                  )
                else
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                      child: TextButton.icon(
                        onPressed: () => context.go('/library'),
                        icon: const Icon(Icons.person_outline),
                        label: const Text('登录后获取为你推荐的歌单'),
                      ),
                    ),
                  ),
                if (!platform.isSoda) ...[
                  ..._playlistSection(
                    context,
                    ref,
                    '官方榜单',
                    data.charts.take(4).toList(),
                    error: data.errors[DiscoverSection.charts],
                  ),
                  ..._playlistSection(
                    context,
                    ref,
                    '推荐歌单',
                    data.featuredPlaylists,
                    error: data.errors[DiscoverSection.featured],
                  ),
                ],
                const SliverToBoxAdapter(child: SizedBox(height: 32)),
              ],
              loading: () => [
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: CircularProgressIndicator()),
                ),
              ],
              error: (error, _) => [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: PageMessage(
                      failureText(error),
                      retry: () => refreshDiscovery(ref),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _playlistSection(
    BuildContext context,
    WidgetRef ref,
    String title,
    List<Playlist> items, {
    String? error,
  }) => [
    SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 16),
        child: Text(
          title,
          style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w600),
        ),
      ),
    ),
    if (items.isEmpty)
      SliverToBoxAdapter(
        child: PageMessage(
          error ?? '暂时没有歌单',
          retry: error == null ? null : () => refreshDiscovery(ref),
        ),
      )
    else
      SliverLayoutBuilder(
        builder: (context, constraints) {
          final columns = (constraints.crossAxisExtent / 190).floor().clamp(
            2,
            4,
          );
          final width =
              (constraints.crossAxisExtent - 48 - (columns - 1) * 16) / columns;
          return SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisExtent:
                    width +
                    MediaQuery.textScalerOf(context).scale(13) * 3.2 +
                    20,
                mainAxisSpacing: 16,
                crossAxisSpacing: 16,
              ),
              delegate: SliverChildBuilderDelegate((context, index) {
                final playlist = items[index];
                return TvFocusable(
                  key: ValueKey('$title:${playlist.id}'),
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => context.push('/playlist/${playlist.id}'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Stack(
                        children: [
                          Cover(playlist.artwork, size: width, radius: 16),
                          if (playlist.playCount > 0)
                            Positioned(
                              top: 8,
                              right: 8,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Colors.black54,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3,
                                  ),
                                  child: Text(
                                    '♫ ${_plays(playlist.playCount)}',
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        playlist.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, height: 1.5),
                      ),
                      if (playlist.updateFrequency.isNotEmpty)
                        Text(
                          playlist.updateFrequency,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: context.musicColors.muted,
                          ),
                        ),
                    ],
                  ),
                );
              }, childCount: items.length),
            ),
          );
        },
      ),
  ];
}

const _weekdays = ['星期一', '星期二', '星期三', '星期四', '星期五', '星期六', '星期日'];
String _greeting(int hour) => switch (hour) {
  < 6 => '夜深了',
  < 11 => '早上好',
  < 14 => '中午好',
  < 18 => '下午好',
  _ => '晚上好',
};
String _plays(int count) => count >= 100000000
    ? '${(count / 100000000).toStringAsFixed(1)}亿'
    : count >= 10000
    ? '${(count / 10000).toStringAsFixed(1)}万'
    : '$count';

class DailyRecommendationCard extends StatelessWidget {
  const DailyRecommendationCard({
    super.key,
    required this.songs,
    required this.onOpen,
    required this.onPlay,
    this.platform = MusicPlatform.netease,
  });
  final List<Song> songs;
  final MusicPlatform platform;
  final VoidCallback onOpen;
  final VoidCallback onPlay;
  @override
  Widget build(BuildContext context) => Material(
    color: context.musicColors.surface,
    borderRadius: BorderRadius.circular(24),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onOpen,
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              context.musicColors.glow,
              context.musicColors.violetSurface,
            ],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: LayoutBuilder(
            builder: (context, constraints) => Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        platform.isNetease ? '每天 6:00 更新' : '为你精选',
                        style: TextStyle(
                          fontSize: 11,
                          color: context.musicColors.accent,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        platform.dailyTitle,
                        style: const TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${songs.map((s) => s.artist).where((s) => s.isNotEmpty).toSet().take(3).join('、')} 等 ${songs.length} 首',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.5,
                          color: context.musicColors.muted,
                        ),
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        key: const ValueKey('daily-play'),
                        onPressed: songs.isEmpty ? null : onPlay,
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text('播放'),
                      ),
                    ],
                  ),
                ),
                if (constraints.maxWidth >= 290 && songs.isNotEmpty) ...[
                  const SizedBox(width: 16),
                  SizedBox(
                    width: 100,
                    height: 124,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        for (var i = songs.take(3).length - 1; i >= 0; i--)
                          Transform.translate(
                            offset: Offset(i * -7, i * -8),
                            child: Transform.rotate(
                              angle: i * -.12,
                              child: Cover(
                                songs[i].artwork,
                                size: 92,
                                radius: 10,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
