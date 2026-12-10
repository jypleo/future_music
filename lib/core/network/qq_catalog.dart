part of 'qq_repository.dart';

mixin _QqCatalog on _QqBase {
  Future<QJson> _singerSongs(String id, {int order = 1}) => _call(
    'music.musichallSong.SongListInter',
    'GetSingerSongList',
    {'singerMid': qqRaw(id), 'begin': 0, 'num': 100, 'order': order},
    extraComm: _webkit,
  );
  @override
  Future<ArtistPage> artist(String id) async {
    final data = await _call(
      'music.musichallSinger.SingerInfoInter',
      'GetSingerDetail',
      {
        'singer_mids': [qqRaw(id)],
        'pic': 1,
        'group_singer': 1,
        'wiki_singer': 1,
        'ex_singer': 1,
      },
      extraComm: _webkit,
    );
    final singers = qrows(data['singer_list']);
    if (singers.isEmpty) throw const MusicFailure('QQ 音乐歌手信息为空');
    final row = singers.first;
    final songs = await _singerSongs(id);
    var followed = false;
    if (_session != null) {
      final status = await _call(
        'Concern.ConcernSystemServer',
        'cgi_qry_concern_status',
        {
          'vec_userinfo': [
            {'usertype': 1, 'userid': qqRaw(id)},
          ],
          'opertype': 5,
          'encrypt_singerid': 1,
        },
        extraComm: _webkit,
      );
      followed = qnum(qmap(status['map_singer_status'])[qqRaw(id)]) == 1;
    }
    return ArtistPage(
      ArtistProfile(
        id: id,
        name: qtext(qmap(row['basic_info'])['name']),
        artwork: quri(qmap(row['pic'])['pic']) ?? qqSingerCover(qqRaw(id)),
        description: qtext(qmap(row['ex_info'])['desc']),
        songCount: qnum(songs['totalNum']),
        followed: followed,
      ),
      _songs(songs['songList']),
    );
  }

  @override
  Future<List<Song>> artistLatestSongs(String id) async =>
      _songs((await _singerSongs(id, order: 0))['songList']);
  AlbumProfile _album(QJson row) {
    final mid = qtext(row['albumMid']);
    return AlbumProfile(
      id: qqId(mid),
      name: qtext(row['albumName']),
      artwork: qqAlbumCover(mid),
      publishedAt: DateTime.tryParse(qtext(row['publishDate'])),
    );
  }

  @override
  Future<AlbumListPage> artistAlbums(String id, {int offset = 0}) async {
    final data = await _call(
      'music.musichallAlbum.AlbumListServer',
      'GetAlbumList',
      {'singerMid': qqRaw(id), 'order': 1, 'num': 30, 'begin': offset},
      extraComm: _webkit,
    );
    final rows = qrows(data['albumList']);
    return AlbumListPage(
      rows.where((r) => qtext(r['albumMid']).isNotEmpty).map(_album).toList(),
      hasMore: offset + rows.length < qnum(data['total']) && rows.isNotEmpty,
      nextOffset: offset + rows.length,
    );
  }

  @override
  Future<AlbumPage> album(String id) async {
    final info = await _call(
      'music.musichallAlbum.AlbumInfoServer',
      'GetAlbumDetail',
      {'albumMid': qqRaw(id)},
      extraComm: _webkit,
    );
    final data = await _call(
      'music.musichallAlbum.AlbumSongList',
      'GetAlbumSongList',
      {'albumMid': qqRaw(id), 'begin': 0, 'num': 1000, 'order': 2},
      extraComm: _webkit,
    );
    final basic = qmap(info['basicInfo']);
    final songs = _songs(data['songList']);
    return AlbumPage(
      AlbumProfile(
        id: id,
        name: qtext(basic['albumName']),
        artwork: qqAlbumCover(qqRaw(id)),
        description: qtext(basic['desc']),
        publishedAt: DateTime.tryParse(qtext(basic['publishDate'])),
        company: qtext(qmap(info['company'])['name']),
        count: songs.length,
        artists: [
          for (final s in qrows(qmap(info['singer'])['singerList']))
            if (qtext(s['mid']).isNotEmpty)
              ArtistRef(qqId(s['mid']), qtext(s['name'])),
        ],
      ),
      songs,
    );
  }

  @override
  Future<void> followArtist(String id, bool follow) async {
    _requireLogin();
    final data = await _call(
      'Concern.ConcernSystemServer',
      'cgi_concern_user_v2',
      {
        'opertype': follow ? 0 : 1,
        'userinfo': {'usertype': 1, 'userid': qqRaw(id)},
        'source': 0,
        'encrypt_singerid': 1,
      },
      extraComm: _webkit,
    );
    if (!data.containsKey('code') || qnum(data['code']) != 0) {
      throw const MusicFailure('QQ 音乐关注结果未确认，请刷新检查');
    }
  }

  SongComment? _comment(QJson row) {
    final id = qtext(row['CmId']);
    if (id.isEmpty) return null;
    return SongComment(
      id: id,
      user: CommentUser(name: qtext(row['Nick']), avatar: quri(row['Avatar'])),
      content: qtext(row['Content'])
          .replaceAll(RegExp(r'\[em\].*?\[/em\]'), ''),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        qnum(row['PubTime']) * 1000,
      ),
      likedCount: qnum(row['PraiseNum']),
      replyCount: qnum(row['ReplyCnt']),
      repliedUser:
          qrows(row['RepliedComments']).firstOrNull?['Nick'] as String?,
    );
  }

  List<SongComment> _comments(QJson list) => [
    for (final r in qrows(list['Comments']))
      if (_comment(r) case final SongComment comment) comment,
  ];
  @override
  Future<CommentPage> comments(
    String songId, {
    int offset = 0,
    int limit = 20,
  }) async {
    final cursorKey = '$songId:$offset';
    if (offset > 0 && !_commentCursors.containsKey(cursorKey)) {
      throw const MusicFailure('评论分页已失效，请刷新');
    }
    final data = await _call(
      'music.globalComment.CommentRead',
      'GetNewCommentList',
      {
        'BizType': 1,
        'BizId': qqRaw(songId),
        'LastCommentSeqNo': offset == 0 ? '' : _commentCursors[cursorKey],
        'PageSize': limit,
        'PageNum': offset ~/ limit,
        'FromCommentId': '',
        'WithHot': offset == 0 ? 1 : 0,
        'PicEnable': 1,
        'LastTotal': 0,
        'LastTotalVer': '0',
      },
      extraComm: _webkit,
    );
    final list = qmap(data['CommentList']),
        rows = qrows(qmap(data['CommentList'])['Comments']);
    final comments = _comments(list);
    if (rows.isNotEmpty) {
      _commentCursors['$songId:${offset + comments.length}'] = qtext(
        rows.last['SeqNo'],
      );
    }
    return CommentPage(
      hot: offset == 0 ? _comments(qmap(data['CommentList2'])) : [],
      comments: comments,
      total: qnum(list['Total']),
      more: qnum(list['HasMore']) == 1,
    );
  }

  @override
  Future<List<SongComment>> commentReplies(
    String songId,
    String commentId, {
    int limit = 20,
  }) async {
    final data = await _call(
      'music.globalComment.CommentRead',
      'GetReplyCommentList',
      {
        'RootCmId': commentId,
        'LastCommentSeqNo': '',
        'PageSize': limit,
        'LastRankScore': '',
        'RankType': 1,
        'PicEnable': 1,
        'PageNum': 0,
      },
      extraComm: _webkit,
    );
    return _comments(qmap(data['CommentList']));
  }

  @override
  Future<void> likeComment(String songId, String commentId, bool liked) async =>
      throw const MusicFailure('QQ 音乐暂不支持评论点赞');
  @override
  Future<void> publishComment(String songId, String content) async =>
      throw const MusicFailure('QQ 音乐暂不支持发布评论');
  @override
  Future<void> replyComment(
    String songId,
    String commentId,
    String content,
  ) async => throw const MusicFailure('QQ 音乐暂不支持回复评论');
}
