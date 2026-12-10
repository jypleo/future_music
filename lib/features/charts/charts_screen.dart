import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/models/charts.dart';
import '../../core/widgets/music_widgets.dart';
import 'charts_providers.dart';

class ChartsScreen extends ConsumerStatefulWidget {
  const ChartsScreen({super.key});

  @override
  ConsumerState<ChartsScreen> createState() => _ChartsScreenState();
}

class _ChartsScreenState extends ConsumerState<ChartsScreen> {
  bool _all = false;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _select(bool all) {
    if (_all == all) return;
    setState(() => _all = all);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final charts = ref.watch(chartsProvider);
    return AuroraBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: const Text('排行榜'),
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(
                children: [
                  for (final all in [false, true])
                    Padding(
                      padding: const EdgeInsets.only(right: 16),
                      child: TextButton(
                        key: ValueKey(all ? 'charts-all' : 'charts-official'),
                        onPressed: () => _select(all),
                        style: TextButton.styleFrom(
                          foregroundColor: _all == all
                              ? context.musicColors.text
                              : context.musicColors.muted,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              all ? '全部榜单' : '官方',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: _all == all
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Container(
                              width: 24,
                              height: 3,
                              decoration: BoxDecoration(
                                color: _all == all
                                    ? context.musicColors.accent
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async {
                  ref.invalidate(chartsProvider);
                  try {
                    await ref.read(chartsProvider.future);
                  } catch (_) {}
                },
                child: CustomScrollView(
                  key: const ValueKey('charts-scroll'),
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: charts.when(
                    skipLoadingOnRefresh: false,
                    skipLoadingOnReload: false,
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
                            retry: () => ref.invalidate(chartsProvider),
                          ),
                        ),
                      ),
                    ],
                    data: (items) => items.isEmpty
                        ? [
                            const SliverFillRemaining(
                              hasScrollBody: false,
                              child: Center(
                                child: PageMessage('暂时没有榜单，稍后下拉刷新试试'),
                              ),
                            ),
                          ]
                        : _content(items),
                  ),
                ),
              ),
            ),
          ],
        ),
        bottomNavigationBar: const SafeArea(top: false, child: MiniPlayer()),
      ),
    );
  }

  List<Widget> _content(List<MusicChart> items) {
    // Match Go: the service orders the four primary charts before the remaining charts.
    final official = items.take(4).toList();
    final rest = items.skip(4).toList();
    return [
      if (!_all && rest.isNotEmpty) ...[
        _heading('榜单推荐'),
        SliverToBoxAdapter(
          child: SizedBox(
            height:
                112 +
                MediaQuery.textScalerOf(context).scale(19) * 3.6 +
                MediaQuery.textScalerOf(context).scale(11) * 1.4,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              itemCount: rest.take(8).length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, index) => _recommendation(rest[index], index),
            ),
          ),
        ),
      ],
      _heading(_all ? '全部榜单' : '官方榜'),
      if (_all)
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          sliver: SliverLayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.crossAxisExtent;
              final columns = (width / 160).floor().clamp(2, 4);
              final tileWidth = (width - (columns - 1) * 14) / columns;
              return SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisSpacing: 20,
                  crossAxisSpacing: 14,
                  mainAxisExtent:
                      tileWidth +
                      MediaQuery.textScalerOf(context).scale(14) * 4 +
                      12,
                ),
                itemCount: items.length,
                itemBuilder: (_, index) => _gridCard(items[index], tileWidth),
              );
            },
          ),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          sliver: SliverList.separated(
            itemCount: official.length,
            separatorBuilder: (_, _) => const SizedBox(height: 16),
            itemBuilder: (_, index) => _officialCard(official[index]),
          ),
        ),
      const SliverToBoxAdapter(child: SizedBox(height: 28)),
    ];
  }

  Widget _heading(String text) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(22, 18, 20, 16),
      child: Text(
        text,
        style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w700),
      ),
    ),
  );

  void _open(MusicChart chart) =>
      context.push('/playlist/${chart.playlist.id}');

  Widget _recommendation(MusicChart chart, int index) {
    const colors = [
      Color(0xFF374C81),
      Color(0xFF624077),
      Color(0xFF286861),
      Color(0xFF785044),
    ];
    return SizedBox(
      width: 148,
      child: Material(
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        color: colors[index % colors.length],
        child: InkWell(
          key: ValueKey('chart-recommend-${chart.playlist.id}'),
          onTap: () => _open(chart),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Colors.transparent, Color(0x55000000)],
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.trending_up_rounded,
                  color: Color(0x88FFFFFF),
                  size: 32,
                ),
                const Spacer(),
                Text(
                  chart.playlist.name,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 19,
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  chart.playlist.updateFrequency,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xCCFFFFFF),
                  ),
                ),
                const SizedBox(height: 6),
                const Align(
                  alignment: Alignment.centerRight,
                  child: Icon(Icons.chevron_right_rounded, color: Colors.white),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _officialCard(MusicChart chart) => Material(
    color: context.musicColors.surface,
    borderRadius: BorderRadius.circular(22),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      key: ValueKey('chart-official-${chart.playlist.id}'),
      onTap: () => _open(chart),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 16,
              runSpacing: 4,
              children: [
                Text(
                  chart.playlist.name,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  chart.playlist.updateFrequency,
                  style: TextStyle(
                    color: context.musicColors.muted,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            LayoutBuilder(
              builder: (context, constraints) {
                final preview = _preview(chart);
                final cover = Cover(
                  chart.playlist.artwork,
                  size: 76,
                  radius: 12,
                );
                if (MediaQuery.textScalerOf(context).scale(14) > 19 ||
                    constraints.maxWidth < 270) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [cover, const SizedBox(height: 14), preview],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    cover,
                    const SizedBox(width: 16),
                    Expanded(child: preview),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    ),
  );

  Widget _preview(MusicChart chart) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: chart.preview.isEmpty
        ? [Text('查看完整榜单 ›', style: TextStyle(color: context.musicColors.muted))]
        : [
            for (var i = 0; i < chart.preview.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 20,
                      child: Text(
                        '${i + 1}',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: context.musicColors.accent,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        '${chart.preview[i].name}${chart.preview[i].artist.isEmpty ? '' : ' - ${chart.preview[i].artist}'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
          ],
  );

  Widget _gridCard(MusicChart chart, double width) => InkWell(
    key: ValueKey('chart-grid-${chart.playlist.id}'),
    borderRadius: BorderRadius.circular(14),
    onTap: () => _open(chart),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Cover(chart.playlist.artwork, size: width, radius: 14),
        const SizedBox(height: 8),
        Text(
          chart.playlist.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        Text(
          chart.playlist.updateFrequency,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, color: context.musicColors.muted),
        ),
      ],
    ),
  );
}
