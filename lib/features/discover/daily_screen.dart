import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/widgets/music_widgets.dart';

class DailyScreen extends ConsumerWidget {
  const DailyScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    body: AuroraBackground(
      child: SafeArea(
        bottom: false,
        child: CustomScrollView(
          slivers: [
            SliverAppBar(
              title: Text(ref.watch(currentPlatformProvider).dailyTitle),
              floating: true,
            ),
            ...ref
                .watch(discoverProvider)
                .when(
                  skipLoadingOnReload: false,
                  data: (feed) {
                    final songs = feed.dailySongs;
                    if (songs.isEmpty) {
                      return [
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: PageMessage(
                            '暂时无法获取推荐歌曲，请刷新重试',
                            retry: () => refreshDiscovery(ref),
                          ),
                        ),
                      ];
                    }
                    return [
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: FilledButton.icon(
                            onPressed: () =>
                                ref.read(playerProvider).playSongs(songs),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: Text('播放全部 ${songs.length} 首'),
                          ),
                        ),
                      ),
                      SliverList.builder(
                        itemCount: songs.length,
                        itemBuilder: (context, i) => SongTile(
                          songs[i],
                          number: i + 1,
                          onTap: () => ref
                              .read(playerProvider)
                              .playSongs(songs, index: i),
                        ),
                      ),
                    ];
                  },
                  error: (error, _) => [
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: PageMessage(
                        failureText(error),
                        retry: () => refreshDiscovery(ref),
                      ),
                    ),
                  ],
                  loading: () => [
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(child: CircularProgressIndicator()),
                    ),
                  ],
                ),
          ],
        ),
      ),
    ),
    bottomNavigationBar: const SafeArea(top: false, child: MiniPlayer()),
  );
}
