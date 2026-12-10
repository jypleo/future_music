import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/models/music.dart';
import '../../core/widgets/music_widgets.dart';

enum _CommentSort { recommended, hottest, latest }

class CommentsScreen extends ConsumerStatefulWidget {
  const CommentsScreen({required this.song, super.key});
  final Song song;

  @override
  ConsumerState<CommentsScreen> createState() => _CommentsScreenState();
}

class _CommentsScreenState extends ConsumerState<CommentsScreen> {
  final _scroll = ScrollController();
  final _editor = TextEditingController();
  final _latest = <SongComment>[];
  final _hot = <SongComment>[];
  final _replies = <String, List<SongComment>>{};
  final _replyLoading = <String>{};
  final _expanded = <String>{};
  _CommentSort _sort = _CommentSort.recommended;
  int _total = 0;
  bool _more = false;
  bool _loading = true;
  String? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_loadWhenNearEnd);
    _load(reset: true);
  }

  @override
  void dispose() {
    _generation++;
    _scroll.dispose();
    _editor.dispose();
    super.dispose();
  }

  void _loadWhenNearEnd() {
    if (_scroll.position.extentAfter < 500 && _more && !_loading) {
      _load();
    }
  }

  Future<void> _load({bool reset = false}) async {
    if (_loading && !reset) return;
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
      if (reset) {
        _latest.clear();
        _hot.clear();
        _total = 0;
        _more = false;
      }
    });
    try {
      final page = await ref
          .read(commentsRepositoryProvider)
          .comments(
            widget.song.id,
            offset: reset ? 0 : _latest.length,
            limit: 20,
          );
      if (!mounted || generation != _generation) return;
      setState(() {
        if (reset) {
          _hot
            ..clear()
            ..addAll(page.hot);
        }
        final known = _latest.map((comment) => comment.id).toSet();
        for (final comment in page.comments) {
          if (known.add(comment.id)) _latest.add(comment);
        }
        _total = page.total;
        _more = page.more && page.comments.isNotEmpty;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _error = error is MusicFailure ? error.message : '评论加载失败，请重试';
      });
    }
  }

  List<SongComment> get _visible {
    switch (_sort) {
      case _CommentSort.hottest:
        return _hot;
      case _CommentSort.latest:
        return _latest;
      case _CommentSort.recommended:
        return {
          for (final comment in [..._hot, ..._latest]) comment.id: comment,
        }.values.toList();
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(),
        title: const Text('评论'),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: '刷新评论',
            onPressed: _loading ? null : () => _load(reset: true),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => _load(reset: true),
        child: CustomScrollView(
          controller: _scroll,
          slivers: [
            SliverToBoxAdapter(child: _songHeader()),
            SliverToBoxAdapter(child: _sortBar()),
            if (_loading && visible.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null && visible.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: PageMessage(
                  _error!,
                  icon: Icons.forum_outlined,
                  retry: () => _load(reset: true),
                ),
              )
            else if (visible.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: PageMessage('还没有评论，快来抢沙发', icon: Icons.forum_outlined),
              )
            else ...[
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                sliver: SliverList.builder(
                  itemCount: visible.length,
                  itemBuilder: (context, index) => _commentCard(visible[index]),
                ),
              ),
              SliverToBoxAdapter(child: _footer()),
            ],
          ],
        ),
      ),
      bottomNavigationBar: ref.watch(contentPlatformProvider).commentWriting
          ? _commentInput()
          : null,
    );
  }

  Widget _songHeader() => Container(
    padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
    child: Row(
      children: [
        Cover(widget.song.artwork, size: 58, radius: 29),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.song.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                widget.song.artist,
                style: TextStyle(color: context.musicColors.muted),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _sortBar() => Container(
    padding: const EdgeInsets.fromLTRB(20, 14, 14, 8),
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: context.musicColors.outline)),
    ),
    child: Row(
      children: [
        Text(
          '评论（$_total）',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        const Spacer(),
        for (final item in _CommentSort.values) _sortButton(item),
      ],
    ),
  );

  Widget _sortButton(_CommentSort sort) {
    final selected = _sort == sort;
    final label = switch (sort) {
      _CommentSort.recommended => '推荐',
      _CommentSort.hottest => '最热',
      _CommentSort.latest => '最新',
    };
    return TextButton(
      key: ValueKey('comment-sort-${label.toLowerCase()}'),
      onPressed: () => setState(() => _sort = sort),
      style: TextButton.styleFrom(
        foregroundColor: selected
            ? context.musicColors.accent
            : context.musicColors.muted,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(0, 40),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
        ),
      ),
    );
  }

  Widget _commentCard(SongComment comment) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 9),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Cover(comment.user.avatar, size: 42, radius: 21),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      comment.user.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  Text(
                    '${comment.likedCount}',
                    style: TextStyle(
                      color: context.musicColors.muted,
                      fontSize: 12,
                    ),
                  ),
                  IconButton(
                    key: ValueKey('comment-like-${comment.id}'),
                    tooltip: comment.liked ? '取消点赞' : '点赞评论',
                    onPressed: ref.watch(contentPlatformProvider).commentWriting
                        ? () => _toggleLike(comment)
                        : null,
                    padding: const EdgeInsets.all(4),
                    constraints: const BoxConstraints(),
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      comment.liked ? Icons.thumb_up : Icons.thumb_up_outlined,
                      size: 17,
                      color: comment.liked
                          ? context.musicColors.accent
                          : context.musicColors.muted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                _commentMeta(comment),
                style: TextStyle(
                  color: context.musicColors.muted,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                comment.content,
                style: const TextStyle(fontSize: 16, height: 1.45),
              ),
              if (comment.repliedContent != null) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: context.musicColors.surface,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '@${comment.repliedUser ?? '用户'}：${comment.repliedContent}',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: context.musicColors.muted,
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
              if (comment.replyCount > 0)
                TextButton.icon(
                  key: ValueKey('comment-replies-${comment.id}'),
                  onPressed: () => _toggleReplies(comment),
                  icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
                  label: Text(
                    _expanded.contains(comment.id)
                        ? '收起回复'
                        : '展开 ${comment.replyCount} 条回复',
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: context.musicColors.blue,
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 34),
                  ),
                ),
              if (_expanded.contains(comment.id)) _repliesView(comment),
            ],
          ),
        ),
      ],
    ),
  );

  String _commentMeta(SongComment comment) {
    final date = comment.createdAt.toLocal();
    final dateText =
        '${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    return '$dateText ${comment.location}'.trim();
  }

  Widget _repliesView(SongComment comment) {
    if (_replyLoading.contains(comment.id) &&
        !_replies.containsKey(comment.id)) {
      return const Padding(
        padding: EdgeInsets.all(8),
        child: LinearProgressIndicator(minHeight: 2),
      );
    }
    final replies = _replies[comment.id] ?? const <SongComment>[];
    if (replies.isEmpty) {
      return Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text('暂无回复', style: TextStyle(color: context.musicColors.muted)),
      );
    }
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: context.musicColors.surface,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final reply in replies)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: RichText(
                text: TextSpan(
                  style: TextStyle(
                    color: context.musicColors.text,
                    height: 1.4,
                  ),
                  children: [
                    TextSpan(
                      text: '${reply.user.name}：',
                      style: TextStyle(color: context.musicColors.blue),
                    ),
                    TextSpan(text: reply.content),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _toggleReplies(SongComment comment) async {
    if (_expanded.remove(comment.id)) {
      setState(() {});
      return;
    }
    setState(() {
      _expanded.add(comment.id);
      _replyLoading.add(comment.id);
    });
    try {
      final replies = await ref
          .read(commentsRepositoryProvider)
          .commentReplies(widget.song.id, comment.id);
      if (!mounted) return;
      setState(() => _replies[comment.id] = replies);
    } catch (error) {
      if (!mounted) return;
      setState(() => _expanded.remove(comment.id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error is MusicFailure ? error.message : '回复加载失败'),
        ),
      );
    } finally {
      if (mounted) setState(() => _replyLoading.remove(comment.id));
    }
  }

  Widget _footer() {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(20),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (_error != null) {
      return TextButton(onPressed: _load, child: const Text('加载失败，点击重试'));
    }
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: Text(
          _more ? '上拉加载更多' : '没有更多评论了',
          style: TextStyle(color: context.musicColors.muted),
        ),
      ),
    );
  }

  Widget _commentInput() => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _editor,
              minLines: 1,
              maxLines: 3,
              textInputAction: TextInputAction.newline,
              decoration: const InputDecoration(
                hintText: '评论是我们用文字织成的温柔网',
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 12,
                ),
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('comment-send'),
            tooltip: '发布评论',
            onPressed: _loading ? null : _publish,
            icon: const Icon(Icons.send_rounded),
          ),
        ],
      ),
    ),
  );

  Future<void> _publish() async {
    final text = _editor.text.trim();
    if (text.isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() => _loading = true);
    try {
      await ref
          .read(commentsRepositoryProvider)
          .publishComment(widget.song.id, text);
      if (!mounted) return;
      _editor.clear();
      await _load(reset: true);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('评论已发布')));
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error is MusicFailure ? error.message : '评论发布失败，请重试'),
        ),
      );
    }
  }

  Future<void> _toggleLike(SongComment comment) async {
    final nextLiked = !comment.liked;
    _replaceComment(
      comment.id,
      comment.copyWith(
        liked: nextLiked,
        likedCount: comment.likedCount + (nextLiked ? 1 : -1),
      ),
    );
    try {
      await ref
          .read(commentsRepositoryProvider)
          .likeComment(widget.song.id, comment.id, nextLiked);
    } catch (error) {
      if (!mounted) return;
      _replaceComment(comment.id, comment);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error is MusicFailure ? error.message : '点赞失败，请重试'),
        ),
      );
    }
  }

  void _replaceComment(String id, SongComment next) {
    setState(() {
      for (final list in [_hot, _latest]) {
        final index = list.indexWhere((comment) => comment.id == id);
        if (index >= 0) list[index] = next;
      }
    });
  }
}
