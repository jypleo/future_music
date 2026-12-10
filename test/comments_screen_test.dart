import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/app/theme.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/features/now_playing/comments_screen.dart';

class _CommentsRepository implements CommentRepository {
  final requests = <int>[];
  final liked = <String, bool>{};
  final published = <String>[];
  final repliesRequested = <String>[];
  @override
  Future<CommentPage> comments(
    String songId, {
    int offset = 0,
    int limit = 20,
  }) async {
    requests.add(offset);
    if (offset == 0) {
      return CommentPage(
        hot: [
          SongComment(
            id: 'hot',
            user: const CommentUser(name: '热评用户'),
            content: '这首歌太好听了',
            createdAt: DateTime(2026, 11, 8),
            likedCount: 12,
          ),
        ],
        comments: [
          for (var i = 0; i < 15; i++)
            SongComment(
              id: 'first-$i',
              user: const CommentUser(name: '评论用户'),
              content: i == 0 ? '循环播放' : '第 $i 条评论',
              createdAt: DateTime(2026, 11, 8),
              replyCount: i == 0 ? 2 : 0,
            ),
        ],
        total: 16,
        more: true,
      );
    }
    return CommentPage(
      comments: [
        SongComment(
          id: 'second',
          user: const CommentUser(name: '第二位用户'),
          content: '已加载下一页',
          createdAt: DateTime(2026, 11, 8),
        ),
      ],
      total: 3,
      more: false,
    );
  }

  @override
  Future<List<SongComment>> commentReplies(
    String songId,
    String commentId, {
    int limit = 20,
  }) async {
    repliesRequested.add(commentId);
    return [
      SongComment(
        id: 'reply-1',
        user: const CommentUser(name: '回复用户'),
        content: '回复内容',
        createdAt: DateTime(2026, 11, 8),
      ),
    ];
  }

  @override
  Future<void> likeComment(String songId, String commentId, bool next) async {
    liked[commentId] = next;
  }

  @override
  Future<void> publishComment(String songId, String content) async {
    published.add(content);
  }

  @override
  Future<void> replyComment(
    String songId,
    String commentId,
    String content,
  ) async {}
}

void main() {
  // Comments display the song header, sort controls, and load the next page when the list reaches its end.
  testWidgets('comments screen displays and paginates comments', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = _CommentsRepository();
    final container = ProviderContainer(
      overrides: [commentsRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: musicTheme(),
          home: const CommentsScreen(
            song: Song(id: '12', name: '测试歌曲', artist: '测试歌手'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('测试歌曲'), findsOneWidget);
    expect(find.text('这首歌太好听了'), findsOneWidget);
    expect(find.text('循环播放'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('comment-sort-最新')));
    await tester.pumpAndSettle();
    expect(find.text('热评用户'), findsNothing);
    expect(find.text('评论用户'), findsWidgets);
    await tester.fling(
      find.byType(CustomScrollView),
      const Offset(0, -2400),
      1200,
    );
    await tester.pumpAndSettle();
    expect(repository.requests, [0, 15]);
    expect(find.text('已加载下一页'), findsOneWidget);
  });

  // Tapping a comment like updates the count and sends the like operation.
  testWidgets('comment like toggles optimistically', (tester) async {
    final repository = _CommentsRepository();
    final container = ProviderContainer(
      overrides: [commentsRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: musicTheme(),
          home: const CommentsScreen(
            song: Song(id: '12', name: '测试歌曲', artist: '测试歌手'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('12'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('comment-like-hot')));
    await tester.pumpAndSettle();
    expect(find.text('13'), findsOneWidget);
    expect(repository.liked['hot'], isTrue);
    expect(find.byIcon(Icons.thumb_up), findsOneWidget);
  });

  // Sending non-empty editor text calls the publish endpoint and refreshes the list.
  testWidgets('publishes a comment from the editor', (tester) async {
    final repository = _CommentsRepository();
    final container = ProviderContainer(
      overrides: [commentsRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: musicTheme(),
          home: const CommentsScreen(
            song: Song(id: '12', name: '测试歌曲', artist: '测试歌手'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '  新评论  ');
    await tester.tap(find.byKey(const ValueKey('comment-send')));
    await tester.pumpAndSettle();
    expect(repository.published, ['新评论']);
    expect(find.text('评论已发布'), findsOneWidget);
  });

  // Expanding a comment with replies requests its floor and renders the returned replies.
  testWidgets('expands comment replies', (tester) async {
    final repository = _CommentsRepository();
    final container = ProviderContainer(
      overrides: [commentsRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: musicTheme(),
          home: const CommentsScreen(
            song: Song(id: '12', name: '测试歌曲', artist: '测试歌手'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final repliesButton = find.byKey(const ValueKey('comment-replies-first-0'));
    await tester.ensureVisible(repliesButton);
    await tester.tap(repliesButton);
    await tester.pumpAndSettle();
    expect(repository.repliesRequested, ['first-0']);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is RichText && widget.text.toPlainText().contains('回复内容'),
      ),
      findsOneWidget,
    );
    expect(find.text('收起回复'), findsOneWidget);
  });
}
