import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/models/music.dart';
import '../../core/widgets/music_widgets.dart';
import 'library_providers.dart';

class LibrarySongsScreen extends ConsumerWidget {
  const LibrarySongsScreen({super.key, this.recent = false});
  final bool recent;

  Future<void> _clearHistory(BuildContext context, WidgetRef ref) async {
    final history = ref.read(recentHistoryProvider);
    if (history == null) return;
    final scope = history.scope;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空最近播放？'),
        content: const Text('只清除本机记录，不影响正在播放的歌曲和队列。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('confirm-clear-history'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed == true && history.scope == scope) await history.clear();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(recentPlaysProvider).value;
    return Scaffold(
      body: AuroraBackground(
        child: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            onRefresh: () async {
              try {
                if (recent) {
                  await ref.read(recentHistoryProvider)?.restore();
                } else {
                  ref.invalidate(likedSongsProvider);
                  await ref.read(likedLibraryProvider.future);
                }
              } catch (_) {
                // Provider errors remain visible with a retry action.
              }
            },
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverAppBar(
                  title: Text(recent ? '最近播放' : '喜欢的音乐'),
                  floating: true,
                  actions: [
                    if (recent)
                      IconButton(
                        tooltip: '清空最近播放',
                        onPressed: history?.entries.isNotEmpty == true
                            ? () => _clearHistory(context, ref)
                            : null,
                        icon: const Icon(Icons.delete_outline_rounded),
                      ),
                  ],
                ),
                if (recent) ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(24, 12, 24, 16),
                      child: Text(
                        '本机最近播放 · 听满 5 秒后记录 · 最多 500 首',
                        style: TextStyle(
                          color: context.musicColors.muted,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                  if (history?.error != null)
                    SliverToBoxAdapter(
                      child: PageMessage(
                        history!.error!,
                        retry: () => ref.read(recentHistoryProvider)?.restore(),
                      ),
                    ),
                  if (ref.watch(recentHistoryProvider) == null)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: PageMessage('本机记录存储暂不可用，请重新启动后重试'),
                    )
                  else
                    ..._songs(
                      ref,
                      history?.entries.map((e) => e.song).toList() ?? [],
                      empty: '还没有最近播放，听一首喜欢的歌吧',
                    ),
                ] else
                  ...ref
                      .watch(accountProvider)
                      .when(
                        skipLoadingOnReload: false,
                        skipLoadingOnRefresh: false,
                        loading: () => [_loading()],
                        error: (error, _) => [
                          SliverToBoxAdapter(
                            child: PageMessage(
                              failureText(error),
                              retry: () => ref.invalidate(accountProvider),
                            ),
                          ),
                        ],
                        data: (profile) => profile == null
                            ? [
                                const SliverFillRemaining(
                                  hasScrollBody: false,
                                  child: PageMessage('请在“我的”页登录后查看喜欢的音乐'),
                                ),
                              ]
                            : ref
                                  .watch(likedLibraryProvider)
                                  .when(
                                    skipLoadingOnReload: false,
                                    skipLoadingOnRefresh: false,
                                    loading: () => [_loading()],
                                    error: (error, _) => [
                                      SliverToBoxAdapter(
                                        child: PageMessage(
                                          failureText(error),
                                          retry: () {
                                            ref.invalidate(likedSongsProvider);
                                            ref.invalidate(
                                              likedLibraryProvider,
                                            );
                                          },
                                        ),
                                      ),
                                    ],
                                    data: (library) => [
                                      ..._songs(
                                        ref,
                                        library.songs,
                                        empty: library.total == 0
                                            ? '还没有喜欢的音乐，点歌曲菜单中的爱心即可收藏'
                                            : '这些歌曲暂时无法获取，可刷新后重试',
                                      ),
                                      if (library.loadingMore) _loading(),
                                      if (library.error != null)
                                        SliverToBoxAdapter(
                                          child: PageMessage(
                                            library.error!,
                                            retry: () => ref
                                                .read(
                                                  likedLibraryProvider.notifier,
                                                )
                                                .loadMore(),
                                          ),
                                        ),
                                      if (library.hasMore &&
                                          !library.loadingMore &&
                                          library.error == null)
                                        SliverToBoxAdapter(
                                          child: Padding(
                                            padding: const EdgeInsets.all(20),
                                            child: OutlinedButton(
                                              key: const ValueKey(
                                                'load-more-liked',
                                              ),
                                              onPressed: () => ref
                                                  .read(
                                                    likedLibraryProvider
                                                        .notifier,
                                                  )
                                                  .loadMore(),
                                              child: const Text('加载更多歌曲'),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                      ),
                const SliverToBoxAdapter(child: SizedBox(height: 24)),
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: const SafeArea(top: false, child: MiniPlayer()),
    );
  }

  Widget _loading() => const SliverToBoxAdapter(
    child: Padding(
      padding: EdgeInsets.all(40),
      child: Center(child: CircularProgressIndicator()),
    ),
  );

  List<Widget> _songs(
    WidgetRef ref,
    List<Song> songs, {
    required String empty,
  }) => [
    if (songs.isNotEmpty)
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
          child: FilledButton.icon(
            key: const ValueKey('play-library-songs'),
            onPressed: () => ref.read(playerProvider).playSongs(songs),
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text('播放列表中的 ${songs.length} 首'),
          ),
        ),
      ),
    if (songs.isEmpty) SliverToBoxAdapter(child: PageMessage(empty)),
    SliverList.builder(
      itemCount: songs.length,
      itemBuilder: (context, i) => SongTile(
        songs[i],
        number: i + 1,
        onTap: () => ref.read(playerProvider).playSongs(songs, index: i),
      ),
    ),
  ];
}
