part of 'qq_repository.dart';

mixin _QqLibrary on _QqBase {
  @override
  Future<List<Playlist>> userPlaylists(String userId) async {
    final epoch = _epoch;
    final uin = qqRaw(userId);
    if (userId != qqId(_uin)) {
      return _restorePlaylistNames(await _publicPlaylists(uin), epoch);
    }
    final created = await _cgi('rsc/fcgi-bin/fcg_user_created_diss', {
      'hostuin': uin,
      'sin': '0',
      'size': '200',
    });
    _check(epoch);
    final owned = userId == qqId(_uin) && _session != null;
    final out = <Playlist>[];
    for (final row in qrows(qmap(created['data'])['disslist'])) {
      if (qnum(row['tid']) <= 0) continue;
      final id = qqId(row['tid']);
      if (owned && qnum(row['dirid']) > 0) _directories[id] = row;
      out.add(
        Playlist(
          id: id,
          name: qtext(row['diss_name']),
          artwork: quri(row['diss_cover']),
          count: qnum(row['song_cnt']),
          creatorId: userId,
          subscribed: !owned,
          specialType: qnum(row['dirid']) == 201 ? 5 : 0,
        ),
      );
    }
    if (owned) {
      final fav = await _cgi('fav/fcgi-bin/fcg_get_profile_order_asset.fcg', {
        'ct': '20',
        'cid': '205360956',
        'userid': uin,
        'reqtype': '3',
        'sin': '0',
        'ein': '200',
      });
      _check(epoch);
      for (final row in qrows(qmap(fav['data'])['cdlist'])) {
        if (qnum(row['dissid']) <= 0) continue;
        out.add(
          Playlist(
            id: qqId(row['dissid']),
            name: qtext(row['dissname']),
            artwork: quri(row['logo']),
            count: qnum(row['songnum']),
            creator: qtext(row['nickname']),
            subscribed: true,
          ),
        );
      }
    }
    return _restorePlaylistNames(out, epoch);
  }

  Future<List<Playlist>> _restorePlaylistNames(
    List<Playlist> playlists,
    int epoch,
  ) async {
    _check(epoch);
    // The legacy CGI truncates U+1Fxxx emoji into U+Fxxx. Those values also
    // include valid CJK compatibility characters, so never guess their Unicode
    // high bits. Read the canonical title only for affected candidates instead.
    Future<Playlist> restore(Playlist item) async {
      if (!item.name.runes.any((rune) => rune >= 0xf000 && rune <= 0xfaff)) {
        return item;
      }
      try {
        final data = await _playlistInfo(item.id, limit: 1);
        _check(epoch);
        final name = qtext(qmap(data['dirinfo'])['title']);
        return name.isEmpty ? item : item.copyWith(name: name);
      } on MusicFailure {
        _check(epoch);
        // A metadata failure must not make otherwise usable playlists vanish.
        return item;
      }
    }

    final result = <Playlist>[];
    // Bound the extra metadata requests even for an entire library of emoji names.
    for (var start = 0; start < playlists.length; start += 4) {
      _check(epoch);
      result.addAll(
        await Future.wait(playlists.skip(start).take(4).map(restore)),
      );
    }
    _check(epoch);
    return result;
  }

  Future<List<Playlist>> _publicPlaylists(String uin) async {
    _requireLogin();
    final response = await _cgi('rsc/fcgi-bin/fcg_get_profile_homepage.fcg', {
      'userid': uin,
      'cid': '205360838',
      'ct': '20',
      'cv': '2276',
      'reqfrom': '1',
      'g_tk': qqHash33(_musicKey),
      'g_tk_new_20200303': qqHash33(_musicKey),
    });
    final data = qmap(response['data']),
        creator = qmap(qmap(response['data'])['creator']);
    if (creator.isEmpty) throw const MusicFailure('QQ 音乐用户资料无法读取');
    if (qnum(creator['diss_lock']) == 1 && qnum(creator['ishost']) != 1) {
      return [];
    }
    final legacy = qmap(data['mydiss']);
    if (legacy['list'] is List &&
        qrows(legacy['list']).length == qnum(legacy['num'])) {
      return [
        for (final row in qrows(legacy['list']))
          if (qnum(row['dissid']) > 0)
            Playlist(
              id: qqId(row['dissid']),
              name: qtext(row['title']),
              artwork: quri(row['picurl']),
              creator: qtext(creator['nick']),
              creatorId: qqId(uin),
              subscribed: true,
            ),
      ];
    }
    final out = <String, Playlist>{};
    for (var page = 0; page < 100; page++) {
      final detail = await _call(
        'music.UnifiedHomepage.UnifiedHomepageSrv',
        'GetHomepageTabDetail',
        {
          'uin': uin,
          'IsQueryTabDetail': 1,
          'TabID': 'disc',
          'PageNum': page,
          'PageSize': 30,
          'Order': 0,
        },
      );
      final rows = qrows(qmap(detail['DiscTab'])['List']);
      for (final row in rows) {
        if (qnum(row['Dissid']) <= 0) continue;
        final id = qqId(row['Dissid']);
        out[id] = Playlist(
          id: id,
          name: qtext(row['Title']),
          artwork: quri(row['Picurl']),
          creator: qtext(creator['nick']),
          creatorId: qqId(uin),
          subscribed: true,
        );
      }
      if (rows.isEmpty || qnum(detail['HasMore']) != 1) break;
    }
    return out.values.toList();
  }

  Future<QJson> _directory(String? id, {bool liked = false}) async {
    _requireLogin();
    if (id == null || !_directories.containsKey(id)) {
      await userPlaylists(qqId(_uin));
    }
    final dir = liked
        ? _directories.values
              .where((row) => qnum(row['dirid']) == 201)
              .firstOrNull
        : _directories[id];
    if (dir == null) throw const MusicFailure('未找到可编辑的 QQ 音乐歌单，请刷新后重试');
    return dir;
  }

  @override
  Future<Set<String>> likedSongIds(String userId) async {
    if (userId != qqId(_uin)) throw const MusicFailure('只能读取当前 QQ 音乐账号的喜欢列表');
    final dir = await _directory(null, liked: true);
    final out = <String>{};
    for (var offset = 0; ; offset += 100) {
      final page = await playlist(qqId(dir['tid']), offset: offset);
      out.addAll(page.songs.map((song) => song.id));
      if (page.songs.isEmpty || offset + page.songs.length >= page.total) break;
    }
    return out;
  }

  void _writeResult(QJson data) {
    if (!data.containsKey('retCode') || qnum(data['retCode']) != 0) {
      throw MusicFailure('QQ 音乐未确认操作成功，请刷新检查', code: qnum(data['retCode']));
    }
  }

  Future<void> _songsWrite(QJson dir, List<String> ids, bool add) async {
    final liked = qnum(dir['dirid']) == 201;
    final data = await _call(
      'music.musicasset.PlaylistDetailWrite',
      add ? 'AddSonglist' : 'DelSonglist',
      {
        'dirId': qnum(dir['dirid']),
        'bFmtUtf8': true,
        'dirName': qtext(dir['diss_name']),
        'tid': qnum(dir['tid']),
        'v_songInfo': [
          for (final id in ids) {'songId': int.parse(qqRaw(id)), 'songType': 0},
        ],
      },
      private: !liked,
      mobileWrite: liked,
    );
    _writeResult(data);
  }

  @override
  Future<void> setSongLiked(String songId, bool liked) async =>
      _songsWrite(await _directory(null, liked: true), [songId], liked);
  @override
  Future<void> changePlaylistSongs(
    String id,
    List<String> songIds, {
    required bool add,
  }) async {
    if (songIds.isEmpty) return;
    await _songsWrite(await _directory(id), songIds, add);
  }

  @override
  Future<Playlist> createPlaylist(String name) async {
    _requireLogin();
    if (name.trim().isEmpty) throw const MusicFailure('请输入歌单名称');
    final data = await _call(
      'music.musicasset.PlaylistBaseWrite',
      'AddPlaylist',
      {'bFmtUtf8': true, 'dirName': name.trim()},
      private: true,
    );
    _writeResult(data);
    final row = qmap(data['result']);
    if (qnum(row['dirId']) <= 0 || qnum(row['tid']) <= 0) {
      throw const MusicFailure('QQ 音乐未返回新歌单标识，请刷新检查');
    }
    final id = qqId(row['tid']);
    _directories[id] = {
      'dirid': row['dirId'],
      'tid': row['tid'],
      'diss_name': qtext(row['dirName']),
    };
    return Playlist(
      id: id,
      name: qtext(row['dirName']),
      creatorId: qqId(_uin),
      artwork: quri(row['dirPicUrl']),
    );
  }

  Future<QJson> _editable(String id) async {
    final dir = await _directory(id);
    if (qnum(dir['dirid']) == 201) {
      throw const MusicFailure('不能修改喜欢歌单的名称或删除喜欢歌单');
    }
    return dir;
  }

  @override
  Future<void> renamePlaylist(String id, String name) async {
    if (name.trim().isEmpty) throw const MusicFailure('请输入歌单名称');
    final dir = await _editable(id);
    final data = await _call(
      'music.musicasset.PlaylistBaseWrite',
      'EditPlaylist',
      {
        'bFmtUtf8': true,
        'dirId': qnum(dir['dirid']),
        'dirNewName': name.trim(),
        'dirShow': 1,
        'mask': 1,
      },
      private: true,
    );
    _writeResult(data);
    _directories.remove(id);
  }

  @override
  Future<void> deletePlaylist(String id) async {
    final dir = await _editable(id);
    final data = await _call(
      'music.musicasset.PlaylistBaseWrite',
      'DelPlaylist',
      {
        'bFmtUtf8': true,
        'dirId': qnum(dir['dirid']),
        'dirName': qtext(dir['diss_name']),
      },
      private: true,
    );
    _writeResult(data);
    _directories.remove(id);
  }

  @override
  Future<void> setPlaylistSubscribed(String id, bool subscribed) async =>
      throw const MusicFailure('QQ 音乐暂不支持在本应用内收藏或取消收藏歌单');
}
