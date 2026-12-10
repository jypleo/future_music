import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/models/soda_discover.dart';
import '../../core/widgets/music_widgets.dart';
import '../../core/widgets/tv_focusable.dart';

/// 汽水音乐常用听歌模式 Provider（本地熟悉/新鲜模式 + 服务端场景模式）。
final sodaScenesProvider = FutureProvider<List<SodaSceneMode>>(
  (ref) async {
    final repo = ref.watch(repositoryProvider);
    if (repo is SodaDiscoverRepository) {
      return (repo as SodaDiscoverRepository).fetchSodaScenes();
    }
    return const [];
  },
  dependencies: [repositoryProvider],
  retry: (_, _) => null,
);

/// 汽水探索更多新模式状态（支持增量分页加载与电台曝光去重）。
class SodaExploreState {
  const SodaExploreState({
    this.cards = const [],
    this.exposedRadioIds = const [],
    this.hasMore = false,
    this.loadingMore = false,
    this.moreError,
  });

  final List<SodaDiscoverCard> cards;
  final List<String> exposedRadioIds;
  final bool hasMore;
  final bool loadingMore;
  final String? moreError;
}

class SodaExploreController extends AsyncNotifier<SodaExploreState> {
  int _generation = 0;

  @override
  Future<SodaExploreState> build() async {
    _generation++;
    final repo = ref.watch(repositoryProvider);
    if (repo is! SodaDiscoverRepository) return const SodaExploreState();
    final page = await (repo as SodaDiscoverRepository)
        .fetchSodaDiscoverCards();
    return SodaExploreState(
      cards: page.cards,
      exposedRadioIds: page.exposedRadioIds,
      hasMore: page.hasMore,
    );
  }

  Future<void> loadMore() async {
    final current = state.value;
    if (current == null || current.loadingMore || !current.hasMore) return;
    final repo = ref.read(repositoryProvider);
    if (repo is! SodaDiscoverRepository) return;
    final gen = _generation;
    state = AsyncData(
      SodaExploreState(
        cards: current.cards,
        exposedRadioIds: current.exposedRadioIds,
        hasMore: current.hasMore,
        loadingMore: true,
      ),
    );
    try {
      final next = await (repo as SodaDiscoverRepository)
          .fetchSodaDiscoverCardsMore(current.exposedRadioIds);
      if (gen != _generation || !ref.mounted) return;
      final existingIds = {for (final c in current.cards) c.id};
      final merged = [
        ...current.cards,
        for (final card in next.cards)
          if (existingIds.add(card.id)) card,
      ];
      final exposed = {...current.exposedRadioIds, ...next.exposedRadioIds};
      state = AsyncData(
        SodaExploreState(
          cards: merged,
          exposedRadioIds: exposed.toList(),
          hasMore: next.hasMore && next.cards.isNotEmpty,
        ),
      );
    } catch (error) {
      if (gen != _generation || !ref.mounted) return;
      state = AsyncData(
        SodaExploreState(
          cards: current.cards,
          exposedRadioIds: current.exposedRadioIds,
          hasMore: current.hasMore,
          moreError: failureText(error),
        ),
      );
    }
  }
}

final sodaExploreProvider =
    AsyncNotifierProvider<SodaExploreController, SodaExploreState>(
      SodaExploreController.new,
      dependencies: [repositoryProvider],
      retry: (_, _) => null,
    );

/// 汽水音乐首页特色区：参考 sodam-main，展示「常用听歌模式」与「探索更多新模式（歌单/电台）」。
class SodaDiscoverSlivers {
  static List<Widget> build(BuildContext context, WidgetRef ref) {
    final scenes = ref.watch(sodaScenesProvider);
    final explore = ref.watch(sodaExploreProvider);
    return [
      // 1. 常用听歌模式
      SliverToBoxAdapter(
        key: const ValueKey('soda-scenes-section'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 14),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  '常用听歌模式',
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.w600),
                ),
              ),
              if (scenes.hasError)
                TextButton(
                  onPressed: () => ref.invalidate(sodaScenesProvider),
                  child: const Text('重试'),
                ),
            ],
          ),
        ),
      ),
      scenes.when(
        skipLoadingOnReload: false,
        data: (items) => items.isEmpty
            ? const SliverToBoxAdapter(child: SizedBox.shrink())
            : SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                sliver: SliverToBoxAdapter(
                  child: _SodaSceneGrid(scenes: items),
                ),
              ),
        loading: () => const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          ),
        ),
        error: (error, _) => SliverToBoxAdapter(
          child: PageMessage(
            failureText(error),
            retry: () => ref.invalidate(sodaScenesProvider),
          ),
        ),
      ),

      // 2. 探索更多新模式（歌单 + 电台）
      const SliverToBoxAdapter(
        key: ValueKey('soda-explore-section'),
        child: Padding(
          padding: EdgeInsets.fromLTRB(24, 28, 24, 16),
          child: Text(
            '探索更多新模式',
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.w600),
          ),
        ),
      ),
      ...explore.when(
        skipLoadingOnReload: false,
        data: (data) => data.cards.isEmpty
            ? [
                SliverToBoxAdapter(
                  child: PageMessage(
                    '暂无探索内容，下拉刷新重试',
                    retry: () => ref.invalidate(sodaExploreProvider),
                  ),
                ),
              ]
            : [
                SliverLayoutBuilder(
                  builder: (context, constraints) {
                    final columns = (constraints.crossAxisExtent / 190)
                        .floor()
                        .clamp(2, 4);
                    final width =
                        (constraints.crossAxisExtent -
                            48 -
                            (columns - 1) * 16) /
                        columns;
                    return SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      sliver: SliverGrid(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns,
                          mainAxisExtent:
                              width +
                              MediaQuery.textScalerOf(context).scale(13) * 3.8 +
                              38,
                          mainAxisSpacing: 16,
                          crossAxisSpacing: 16,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (context, index) => _SodaDiscoverCardTile(
                            card: data.cards[index],
                            width: width,
                          ),
                          childCount: data.cards.length,
                        ),
                      ),
                    );
                  },
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 18, 24, 8),
                    child: Column(
                      children: [
                        if (data.moreError != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              data.moreError!,
                              style: TextStyle(
                                color: context.musicColors.error,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        if (data.hasMore)
                          OutlinedButton.icon(
                            key: const ValueKey('soda-explore-more'),
                            onPressed: data.loadingMore
                                ? null
                                : () => ref
                                      .read(sodaExploreProvider.notifier)
                                      .loadMore(),
                            icon: data.loadingMore
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.refresh_rounded, size: 18),
                            label: Text(
                              data.loadingMore
                                  ? '正在加载更多…'
                                  : '加载更多探索内容（已展示 ${data.cards.length} 项）',
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
        loading: () => const [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            ),
          ),
        ],
        error: (error, _) => [
          SliverToBoxAdapter(
            child: PageMessage(
              failureText(error),
              retry: () => ref.invalidate(sodaExploreProvider),
            ),
          ),
        ],
      ),
    ];
  }
}

class _SodaSceneGrid extends ConsumerStatefulWidget {
  const _SodaSceneGrid({required this.scenes});
  final List<SodaSceneMode> scenes;

  @override
  ConsumerState<_SodaSceneGrid> createState() => _SodaSceneGridState();
}

class _SodaSceneGridState extends ConsumerState<_SodaSceneGrid> {
  String? _loadingId;

  Future<void> _playScene(SodaSceneMode mode) async {
    if (_loadingId != null) return;
    final repo = ref.read(repositoryProvider);
    if (repo is! SodaDiscoverRepository) return;
    setState(() => _loadingId = mode.id);
    try {
      final songs = await (repo as SodaDiscoverRepository).fetchSodaSceneTracks(
        mode,
      );
      if (!mounted) return;
      if (songs.isEmpty) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('“${mode.name}”暂时没有可播歌曲')));
        return;
      }
      await ref.read(playerProvider).playSongs(songs);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已开启「${mode.name}」（${songs.length} 首）')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(failureText(error))));
      }
    } finally {
      if (mounted) setState(() => _loadingId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.musicColors;
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final mode in widget.scenes.take(16))
          TvFocusable(
            key: ValueKey('soda-scene-${mode.id}'),
            borderRadius: BorderRadius.circular(14),
            onTap: () => _playScene(mode),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: colors.outline.withValues(alpha: .55),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_loadingId == mode.id)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    Icon(
                      mode.isLocal
                          ? Icons.auto_awesome_rounded
                          : Icons.graphic_eq_rounded,
                      size: 17,
                      color: const Color(0xff00c4a7),
                    ),
                  const SizedBox(width: 8),
                  Text(
                    mode.name,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _SodaDiscoverCardTile extends ConsumerStatefulWidget {
  const _SodaDiscoverCardTile({required this.card, required this.width});
  final SodaDiscoverCard card;
  final double width;

  @override
  ConsumerState<_SodaDiscoverCardTile> createState() =>
      _SodaDiscoverCardTileState();
}

class _SodaDiscoverCardTileState extends ConsumerState<_SodaDiscoverCardTile> {
  bool _openingRadio = false;

  Future<void> _handleTap() async {
    final card = widget.card;
    if (!card.isRadio) {
      if (mounted) context.push('/playlist/${card.id}');
      return;
    }
    if (_openingRadio) return;
    final repo = ref.read(repositoryProvider);
    if (repo is! SodaDiscoverRepository) return;
    setState(() => _openingRadio = true);
    try {
      final songs = await (repo as SodaDiscoverRepository).fetchSodaRadioTracks(
        card.rawRadioId,
      );
      if (!mounted) return;
      await ref.read(playerProvider).playSongs(songs);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('已播放电台「${card.title}」')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(failureText(error))));
      }
    } finally {
      if (mounted) setState(() => _openingRadio = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    return TvFocusable(
      key: ValueKey('soda-card-${card.id}'),
      borderRadius: BorderRadius.circular(16),
      onTap: _handleTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              Cover(card.artwork, size: widget.width, radius: 16),
              if (card.isRadio)
                Positioned(
                  top: 8,
                  left: 8,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xff00c4a7).withValues(alpha: .9),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      child: Text(
                        '电台',
                        style: TextStyle(
                          fontSize: 10,
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              if (_openingRadio)
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black45,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Center(
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            card.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, height: 1.4),
          ),
          if (card.subtitle.isNotEmpty)
            Text(
              card.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: context.musicColors.muted),
            ),
        ],
      ),
    );
  }
}
