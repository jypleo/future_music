import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/tv_mode_controller.dart';
import '../../core/models/music_platform.dart';
import '../../core/widgets/lan_companion_dialog.dart';
import '../../core/widgets/platform_badge.dart';
import '../../app/theme.dart';
import '../../core/widgets/music_widgets.dart';
import '../../core/models/music.dart';
import '../charts/charts_entry.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});
  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _text = TextEditingController();
  @override
  void initState() {
    super.initState();
    _text.text = ref.read(searchProvider).query;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _search(String query) {
    _text.text = query;
    FocusScope.of(context).unfocus();
    ref.read(searchProvider.notifier).search(query);
  }

  Future<void> _scanInput() async {
    final text = await showLanTextInputDialog(
      context,
      title: '手机扫码输入搜索词',
      hint: '输入歌曲、歌手、专辑或歌单名称',
      initialText: _text.text,
    );
    if (text != null && text.trim().isNotEmpty && mounted) {
      _search(text.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(searchProvider);
    final tvMode = ref.watch(isTvModeProvider);
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (state.query.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 24, 24, 20),
              child: Text(
                '寻找你的频率',
                style: TextStyle(fontSize: 28, fontWeight: FontWeight.w600),
              ),
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              state.query.isEmpty ? 0 : 20,
              20,
              0,
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _text,
                    textInputAction: TextInputAction.search,
                    onSubmitted: _search,
                    decoration: InputDecoration(
                      hintText: '搜索歌曲、歌手、专辑、歌单、用户',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            key: const ValueKey('search-lan-input'),
                            tooltip: '手机扫码输入',
                            onPressed: _scanInput,
                            icon: const Icon(Icons.qr_code_2_rounded, size: 22),
                          ),
                          IconButton(
                            tooltip: '排行榜',
                            onPressed: () {
                              FocusScope.of(context).unfocus();
                              context.push('/charts');
                            },
                            icon: const Icon(Icons.bar_chart_rounded, size: 22),
                          ),
                          IconButton(
                            tooltip: '清空搜索',
                            onPressed: () {
                              _text.clear();
                              ref.read(searchProvider.notifier).search('');
                            },
                            icon: const Icon(Icons.close, size: 18),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (tvMode) ...[
                  const SizedBox(width: 12),
                  FilledButton.tonalIcon(
                    key: const ValueKey('tv-search-lan-input'),
                    onPressed: _scanInput,
                    icon: const Icon(Icons.qr_code_2_rounded),
                    label: const Text('扫码输入'),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          _platformTabs(state),
          const SizedBox(height: 8),
          if (state.query.isEmpty) ...[
            Expanded(
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                children: [
                  const ChartsEntry(),
                  Padding(
                    padding: EdgeInsets.fromLTRB(4, 28, 4, 16),
                    child: Text(
                      '从这里开始',
                      style: TextStyle(color: context.musicColors.muted),
                    ),
                  ),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: ['陈奕迅', '孙燕姿', '周杰伦', '林俊杰', '纯音乐', '爵士']
                        .map(
                          (query) => ActionChip(
                            label: Text(query),
                            backgroundColor: context.musicColors.surface,
                            onPressed: () => _search(query),
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 32),
                  const PageMessage(
                    '一首歌，也许就能改变今天的心情',
                    icon: Icons.saved_search_rounded,
                  ),
                ],
              ),
            ),
          ] else ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    state.loading && state.page.length == 0
                        ? '正在寻找…'
                        : '搜索 · 找到 ${state.total} ${state.category.unit}',
                    style: TextStyle(
                      color: context.musicColors.muted,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '“${state.query}”',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            _categoryTabs(state),
            if (state.error == null &&
                state.pages.values.any((page) => page.error != null))
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        [
                          for (final entry in state.pages.entries)
                            if (entry.value.error != null)
                              '${entry.key.label}：${entry.value.error}',
                        ].join('；'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: state.loading
                          ? null
                          : () => ref
                                .read(searchProvider.notifier)
                                .search(
                                  state.query,
                                  more: true,
                                  retryFailed: true,
                                ),
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            Expanded(
              child: state.loading && state.page.length == 0
                  ? const Center(child: CircularProgressIndicator())
                  : state.error != null && state.page.length == 0
                  ? Center(
                      child: PageMessage(
                        state.error!,
                        retry: () => _search(state.query),
                      ),
                    )
                  : state.page.length == 0
                  ? const Center(child: PageMessage('没有找到相关结果，换个关键词试试'))
                  : ListView.builder(
                      key: ValueKey(
                        'search-results-${state.query}-${state.category.name}-${state.platform?.name ?? 'all'}',
                      ),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: state.page.length + 1,
                      itemBuilder: (context, index) {
                        if (index == state.page.length) {
                          return Padding(
                            padding: const EdgeInsets.all(20),
                            child: state.loading
                                ? const Center(
                                    child: CircularProgressIndicator(),
                                  )
                                : state.hasMore
                                ? TextButton(
                                    onPressed: () => ref
                                        .read(searchProvider.notifier)
                                        .search(state.query, more: true),
                                    child: Text(state.error ?? '加载更多'),
                                  )
                                : const SizedBox(height: 16),
                          );
                        }
                        return _resultTile(state, index);
                      },
                    ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _platformTabs(SearchState state) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final platform in <MusicPlatform?>[
            null,
            ...MusicPlatform.values,
          ])
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                key: ValueKey('search-platform-${platform?.name ?? 'all'}'),
                label: Text(
                  platform?.label ?? '聚合搜索',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                selected: state.platform == platform,
                onSelected: (_) =>
                    ref.read(searchProvider.notifier).selectPlatform(platform),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _categoryTabs(SearchState state) {
    final tabs = [
      for (final category in SearchCategory.values)
        Semantics(
          selected: state.category == category,
          child: TextButton(
            key: ValueKey('search-category-${category.name}'),
            onPressed: () {
              FocusScope.of(context).unfocus();
              ref.read(searchProvider.notifier).selectCategory(category);
            },
            style: TextButton.styleFrom(
              minimumSize: const Size(52, 40),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              foregroundColor: state.category == category
                  ? context.musicColors.text
                  : context.musicColors.muted,
              backgroundColor: state.category == category
                  ? context.musicColors.elevated
                  : Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
              ),
            ),
            child: Text(
              category.label,
              style: TextStyle(
                fontWeight: state.category == category
                    ? FontWeight.w700
                    : FontWeight.w400,
              ),
            ),
          ),
        ),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.musicColors.surface,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: MediaQuery.textScalerOf(context).scale(14) > 19
              ? SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: tabs),
                )
              : Row(children: [for (final tab in tabs) Expanded(child: tab)]),
        ),
      ),
    );
  }

  Widget _resultTile(SearchState state, int index) {
    final page = state.page;
    switch (state.category) {
      case SearchCategory.songs:
        return SongTile(
          page.songs[index],
          number: index + 1,
          showPlatform: true,
          onTap: () =>
              ref.read(playerProvider).playSongs(page.songs, index: index),
        );
      case SearchCategory.artists:
        final artist = page.artists[index];
        return ListTile(
          key: ValueKey('search-artist-${artist.id}'),
          leading: Cover(artist.artwork, radius: 28),
          title: Text(artist.name),
          subtitle: Align(
            alignment: Alignment.centerLeft,
            child: PlatformBadge(artist.id),
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => context.push('/artist/${artist.id}'),
        );
      case SearchCategory.albums:
        final album = page.albums[index];
        return ListTile(
          key: ValueKey('search-album-${album.id}'),
          leading: Cover(album.artwork, radius: 8),
          title: Text(album.name, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            '${platformForId(album.id).label} · ${album.artist}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => context.push('/album/${album.id}'),
        );
      case SearchCategory.playlists:
        final playlist = page.playlists[index];
        return ListTile(
          key: ValueKey('search-playlist-${playlist.id}'),
          leading: Cover(playlist.artwork, radius: 8),
          title: Text(
            playlist.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            '${platformForId(playlist.id).label} · ${playlist.count} 首 · ${playlist.creator}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => context.push('/playlist/${playlist.id}'),
        );
      case SearchCategory.users:
        final user = page.users[index];
        return ListTile(
          key: ValueKey('search-user-${user.id}'),
          leading: Cover(user.artwork, radius: 28),
          title: Text(user.name),
          subtitle: Text('${platformForId(user.id).label} · 查看公开歌单'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => context.push('/user/${user.id}', extra: user),
        );
    }
  }
}
