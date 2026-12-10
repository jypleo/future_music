import '../../core/widgets/platform_badge.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../app/tv_mode_controller.dart';
import '../../core/models/music.dart';
import '../../core/widgets/music_widgets.dart';
import 'playlist_actions.dart';
import 'playlist_editor.dart';

class PlaylistScreen extends ConsumerStatefulWidget {
  const PlaylistScreen({super.key, required this.id});
  final String id;
  @override
  ConsumerState<PlaylistScreen> createState() => _PlaylistScreenState();
}

class _PlaylistScreenState extends ConsumerState<PlaylistScreen> {
  PlaylistPage? _page;
  List<Song> _songs = [];
  String? _error;
  bool _loading = false;
  bool _retryMore = false;
  int _offset = 0;
  int _generation = 0;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant PlaylistScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) _reload(clear: true);
  }

  void _reload({bool clear = false}) {
    _generation++;
    _loading = false;
    if (clear) {
      _page = null;
      _songs = [];
      _offset = 0;
    }
    _load();
  }

  Future<void> _load({bool more = false}) async {
    if (_loading) return;
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _retryMore = more;
      _error = null;
    });
    try {
      final page = await ref
          .read(repositoryProvider)
          .playlist(widget.id, offset: more ? _offset : 0);
      if (!mounted || generation != _generation) return;
      setState(() {
        _page = page;
        _songs = [...(more ? _songs : <Song>[]), ...page.songs];
        _offset = (more ? _offset : 0) + 100;
        _loading = false;
      });
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() {
          _loading = false;
          _error = failureText(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(accountProvider, (previous, next) {
      if (previous?.value?.id != next.value?.id || next.isLoading) {
        _reload(clear: true);
      }
    });
    ref.listen(playlistEditorProvider.select((s) => s.revisions[widget.id]), (
      previous,
      next,
    ) {
      if (ref.read(playlistEditorProvider).deleted.contains(widget.id)) {
        _generation++;
        context.go('/library');
      } else if (next != null && next != previous) {
        _reload();
      }
    });
    if (ref.watch(
      playlistEditorProvider.select((s) => s.deleted.contains(widget.id)),
    )) {
      return Scaffold(
        appBar: AppBar(title: const Text('歌单')),
        body: const PageMessage('歌单已删除'),
      );
    }
    return Scaffold(
      body: AuroraBackground(
        child: SafeArea(
          bottom: false,
          child: CustomScrollView(
            slivers: [
              SliverAppBar(
                title: Row(
                  children: [
                    const Text('歌单'),
                    const SizedBox(width: 10),
                    PlatformBadge(widget.id),
                  ],
                ),
                floating: true,
                actions: [
                  if (_page != null) PlaylistActionsButton(_page!.playlist),
                ],
              ),
              if (_page != null) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Cover(
                              _page!.playlist.artwork,
                              size: 118,
                              radius: 18,
                            ),
                            const SizedBox(width: 20),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _page!.playlist.name,
                                    style: const TextStyle(
                                      fontSize: 21,
                                      fontWeight: FontWeight.w600,
                                      height: 1.4,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    _page!.playlist.creator,
                                    style: TextStyle(
                                      color: context.musicColors.muted,
                                      fontSize: 12,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    '${_page!.total} 首音乐',
                                    style: TextStyle(
                                      color: context.musicColors.accent,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (_page!.playlist.description.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 18),
                            child: Text(
                              _page!.playlist.description,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: context.musicColors.muted,
                                fontSize: 12,
                                height: 1.7,
                              ),
                            ),
                          ),
                        const SizedBox(height: 24),
                        FilledButton.icon(
                          autofocus: ref.watch(isTvModeProvider),
                          onPressed: _songs.isEmpty
                              ? null
                              : () =>
                                    ref.read(playerProvider).playSongs(_songs),
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: Text(
                            _offset < _page!.total
                                ? '播放已加载的 ${_songs.length} 首'
                                : '播放全部',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverList.builder(
                  itemCount: _songs.length,
                  itemBuilder: (context, index) => SongTile(
                    _songs[index],
                    playlist: _page!.playlist,
                    number: index + 1,
                    onTap: () => ref
                        .read(playerProvider)
                        .playSongs(_songs, index: index),
                  ),
                ),
                if (_songs.isEmpty && !_loading && _error == null)
                  const SliverToBoxAdapter(child: PageMessage('这个歌单还没有可用歌曲')),
              ],
              if (_error != null)
                SliverToBoxAdapter(
                  child: PageMessage(
                    key: const ValueKey('playlist-load-error'),
                    _error!,
                    retry: () => _load(more: _retryMore),
                  ),
                ),
              if (_loading)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(48),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                ),
              if (!_loading &&
                  _error == null &&
                  _page != null &&
                  _offset < _page!.total)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: OutlinedButton(
                      onPressed: () => _load(more: true),
                      child: const Text('加载更多歌曲'),
                    ),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ],
          ),
        ),
      ),
      bottomNavigationBar: const SafeArea(top: false, child: MiniPlayer()),
    );
  }
}
