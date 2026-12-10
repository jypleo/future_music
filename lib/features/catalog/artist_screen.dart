import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/models/catalog.dart';
import '../../core/models/music.dart';
import '../../core/widgets/music_widgets.dart';
import 'catalog_providers.dart';
import 'catalog_widgets.dart';

class ArtistScreen extends ConsumerStatefulWidget {
  const ArtistScreen({super.key, required this.id});
  final String id;
  @override
  ConsumerState<ArtistScreen> createState() => _ArtistScreenState();
}

class _ArtistScreenState extends ConsumerState<ArtistScreen> {
  bool _albums = false;
  bool _latest = false;
  bool _requestedAlbums = false;
  bool _requestedLatest = false;
  bool _following = false;
  bool? _followed;
  int _generation = 0;

  Future<void> _follow(ArtistProfile artist) async {
    if (_following) return;
    final generation = _generation;
    setState(() => _following = true);
    try {
      final profile = await ref.read(accountProvider.future);
      if (!mounted || generation != _generation) return;
      if (profile == null) throw const MusicFailure('请先登录音乐账号');
      final target = !(_followed ?? artist.followed);
      await ref.read(catalogRepositoryProvider).followArtist(widget.id, target);
      if (mounted && generation == _generation) {
        setState(() => _followed = target);
      }
    } catch (error) {
      if (mounted && generation == _generation) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(failureText(error))));
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _following = false);
      }
    }
  }

  Future<void> _refresh() async {
    if (_following) return;
    _generation++;
    setState(() {
      _following = false;
      _followed = null;
    });
    ref.invalidate(artistPageProvider(widget.id));
    if (_requestedLatest) ref.invalidate(latestArtistSongsProvider(widget.id));
    if (_requestedAlbums) ref.invalidate(artistAlbumsProvider(widget.id));
    try {
      await ref.read(artistPageProvider(widget.id).future);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(accountProvider, (_, _) {
      _generation++;
      setState(() {
        _following = false;
        _followed = null;
      });
    });
    final page = ref.watch(artistPageProvider(widget.id));
    final latest = _requestedLatest
        ? ref.watch(latestArtistSongsProvider(widget.id))
        : null;
    final albums = _requestedAlbums
        ? ref.watch(artistAlbumsProvider(widget.id))
        : null;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              const SliverAppBar(title: Text('歌手'), pinned: true),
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
                      retry: () =>
                          ref.invalidate(artistPageProvider(widget.id)),
                    ),
                  ),
                ],
                data: (page) => [
                  SliverToBoxAdapter(child: _header(page.artist)),
                  SliverPersistentHeader(
                    pinned: true,
                    delegate: CatalogTabsHeader(
                      Row(
                        children: [
                          Expanded(
                            child: TextButton(
                              key: const ValueKey('artist-music-tab'),
                              onPressed: () => setState(() => _albums = false),
                              child: Text(
                                '音乐',
                                style: TextStyle(
                                  fontSize: 17,
                                  color: !_albums
                                      ? context.musicColors.accent
                                      : context.musicColors.muted,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: TextButton(
                              key: const ValueKey('artist-albums-tab'),
                              onPressed: () => setState(() {
                                _albums = true;
                                _requestedAlbums = true;
                              }),
                              child: Text(
                                '专辑',
                                style: TextStyle(
                                  fontSize: 17,
                                  color: _albums
                                      ? context.musicColors.accent
                                      : context.musicColors.muted,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_albums)
                    ..._albumSlivers(albums!)
                  else ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                        child: Wrap(
                          spacing: 10,
                          children: [
                            ChoiceChip(
                              key: const ValueKey('artist-hot-songs'),
                              label: const Text('热门歌曲'),
                              selected: !_latest,
                              onSelected: (_) =>
                                  setState(() => _latest = false),
                            ),
                            ChoiceChip(
                              key: const ValueKey('artist-latest-songs'),
                              label: const Text('最新歌曲'),
                              selected: _latest,
                              onSelected: (_) => setState(() {
                                _latest = true;
                                _requestedLatest = true;
                              }),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (!_latest)
                      ..._songSlivers(page.hotSongs)
                    else
                      ...latest!.when(
                        skipLoadingOnRefresh: false,
                        skipLoadingOnReload: false,
                        loading: () => [_loading()],
                        error: (error, _) => [
                          _error(
                            error,
                            () => ref.invalidate(
                              latestArtistSongsProvider(widget.id),
                            ),
                          ),
                        ],
                        data: _songSlivers,
                      ),
                  ],
                  const SliverToBoxAdapter(child: SizedBox(height: 24)),
                ],
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: const SafeArea(top: false, child: MiniPlayer()),
    );
  }

  Widget _header(ArtistProfile artist) => LayoutBuilder(
    builder: (context, constraints) {
      final large = MediaQuery.textScalerOf(context).scale(14) > 19;
      return ConstrainedBox(
        constraints: BoxConstraints(minHeight: large ? 460 : 350),
        child: Stack(
          children: [
            Positioned.fill(
              child: CatalogArtwork(artist.artwork ?? artist.portrait),
            ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      context.musicColors.isLight
                          ? context.musicColors.background.withValues(alpha: .7)
                          : const Color(0x24000000),
                      context.musicColors.isLight
                          ? context.musicColors.background.withValues(
                              alpha: .94,
                            )
                          : context.musicColors.scrim,
                      context.musicColors.background,
                    ],
                    stops: [0, .6, 1],
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(24, large ? 100 : 120, 24, 16),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text(
                    artist.name,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (artist.aliases.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        artist.aliases.join(' / '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: context.musicColors.muted),
                      ),
                    ),
                  const SizedBox(height: 10),
                  Text(
                    '${artist.songCount} 首歌曲 · ${artist.albumCount} 张专辑',
                    style: TextStyle(
                      color: context.musicColors.muted,
                      fontSize: 13,
                    ),
                  ),
                  if (artist.description.trim().isNotEmpty)
                    TextButton(
                      key: const ValueKey('artist-description'),
                      onPressed: () => showCatalogDescription(
                        context,
                        '歌手介绍',
                        artist.description,
                      ),
                      child: Text(
                        '${artist.description.replaceAll('\n', ' ')} ›',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: context.musicColors.muted,
                          height: 1.4,
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    key: const ValueKey('artist-follow'),
                    onPressed: _following ? null : () => _follow(artist),
                    icon: _following
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            (_followed ?? artist.followed)
                                ? Icons.check_rounded
                                : Icons.add_rounded,
                          ),
                    label: Text(
                      _following
                          ? '正在同步…'
                          : (_followed ?? artist.followed)
                          ? '已关注'
                          : '关注',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  List<Widget> _songSlivers(List<Song> songs) => [
    SliverToBoxAdapter(
      child: CatalogPlayButton(songs, label: _latest ? '播放最新歌曲' : '播放热门歌曲'),
    ),
    if (songs.isEmpty) const SliverToBoxAdapter(child: PageMessage('暂无可用歌曲')),
    SliverList.builder(
      itemCount: songs.length,
      itemBuilder: (_, index) => CatalogSongRow(
        songs[index],
        index: index,
        onTap: () => ref.read(playerProvider).playSongs(songs, index: index),
      ),
    ),
  ];

  List<Widget> _albumSlivers(AsyncValue<ArtistAlbumsState> albums) =>
      albums.when(
        skipLoadingOnRefresh: false,
        skipLoadingOnReload: false,
        loading: () => [_loading()],
        error: (error, _) => [
          _error(error, () => ref.invalidate(artistAlbumsProvider(widget.id))),
        ],
        data: (state) => [
          if (state.albums.isEmpty)
            const SliverToBoxAdapter(child: PageMessage('暂无专辑')),
          SliverPadding(
            padding: const EdgeInsets.only(top: 12),
            sliver: SliverList.builder(
              itemCount: state.albums.length,
              itemBuilder: (context, index) {
                final album = state.albums[index];
                return ListTile(
                  key: ValueKey('artist-album-${album.id}'),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 8,
                  ),
                  leading: Cover(album.artwork, size: 64, radius: 10),
                  title: Text(
                    album.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${albumDate(album.publishedAt)} · ${album.count} 首',
                    style: TextStyle(
                      color: context.musicColors.muted,
                      fontSize: 12,
                    ),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/album/${album.id}'),
                );
              },
            ),
          ),
          if (state.loadingMore)
            _loading()
          else if (state.hasMore)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: OutlinedButton(
                  key: const ValueKey('artist-albums-more'),
                  onPressed: () => ref
                      .read(artistAlbumsProvider(widget.id).notifier)
                      .loadMore(),
                  child: Text(state.error ?? '加载更多专辑'),
                ),
              ),
            ),
        ],
      );

  Widget _loading() => const SliverToBoxAdapter(
    child: Padding(
      padding: EdgeInsets.all(32),
      child: Center(child: CircularProgressIndicator()),
    ),
  );
  Widget _error(Object error, VoidCallback retry) =>
      SliverToBoxAdapter(child: PageMessage(failureText(error), retry: retry));
}
