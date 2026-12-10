part of 'qq_repository.dart';

mixin _QqLogin on _QqBase {
  String? _loginKey;
  QqLoginMethod _loginMethod = QqLoginMethod.qq;
  QqLoginPush? _loginPush;
  QqAppLoginClient? _appLoginClient;
  Timer? _loginLifetime;
  int _appStatus = 801;
  String? _appError;
  Future<int> _pollWechat(String key, int epoch);
  static const _appid = '716027609', _daid = '383', _thirdAid = '100497308';
  static const _jump = 'https://graph.qq.com/oauth2.0/login_jump';

  Future<void> _writeSession(Future<void> Function() action) {
    final next = _sessionTail.then((_) => action());
    _sessionTail = next.catchError((Object _) {});
    return next;
  }

  @override
  void cancelLogin() {
    _epoch++;
    _refreshing = null;
    _loginKey = null;
    final push = _loginPush;
    _loginPush = null;
    if (push != null) unawaited(push.close());
    _appLoginClient?.cancel();
    _appLoginClient = null;
    _loginLifetime?.cancel();
    _loginLifetime = null;
    _appError = null;
    _appStatus = 801;
    _commentCursors.clear();
  }

  @override
  Future<void> logout() async {
    cancelLogin();
    _session = null;
    _directories.clear();
    _tracks.clear();
    onPlaybackScopeChanged?.call(playbackScope);
    await _writeSession(storage.clear);
  }

  bool _needsProactiveRefresh(QJson session) {
    if (qtext(session['refresh_key']).isEmpty) return false;
    final createdAt = qnum(session['musickeyCreateTime']);
    if (createdAt <= 0) return false;
    final expiredIn = qnum(session['expired_in']);
    // 临期阈值取过期时长的一半（限制在 1–24 小时之间），默认 24 小时。
    final refreshAfterSeconds = expiredIn > 0
        ? (expiredIn ~/ 2).clamp(3600, 86400)
        : 86400;
    final elapsedSeconds = now().millisecondsSinceEpoch ~/ 1000 - createdAt;
    return elapsedSeconds >= refreshAfterSeconds;
  }

  @override
  Future<bool> _refreshSession(int epoch) {
    final existing = _refreshing;
    if (existing != null) return existing;
    final task = _performRefresh(epoch);
    _refreshing = task;
    return task.whenComplete(() {
      if (identical(_refreshing, task)) _refreshing = null;
    });
  }

  Future<bool> _performRefresh(int epoch) async {
    final session = _session;
    if (session == null || epoch != _epoch) return false;
    final refreshKey = qtext(session['refresh_key']);
    final uin = int.tryParse(_uin);
    if (refreshKey.isEmpty || uin == null || uin <= 0) return false;
    final refreshIdx = qtext(session['refresh_idx']);
    final openid = qtext(session['openid']);
    final accessToken = qtext(session['access_token']);
    try {
      final data = await _call(
        'music.login.LoginServer',
        'Login',
        {
          'refresh_key': refreshKey,
          'refresh_idx': refreshIdx.isEmpty ? '1' : refreshIdx,
          'musickey': _musicKey,
          'musicid': uin,
          if (openid.isNotEmpty) 'openid': openid,
          if (accessToken.isNotEmpty) 'access_token': accessToken,
        },
        allowRefresh: false,
        extraComm: {'tmeLoginType': '${session['loginType'] ?? 2}'},
        epoch: epoch,
      );
      if (epoch != _epoch || _session == null) return false;
      final nextKey = qfirst(data, ['musickey', 'qm_keyst']);
      if (!_validCredential(nextKey)) return false;
      final nextRefreshKey = qtext(data['refresh_key']);
      final nextRefreshIdx = qtext(data['refresh_idx']);
      final nextCreateTime = qnum(data['musickeyCreateTime']);
      final nextExpiredIn = qnum(data['expired_in']);
      final nextOpenId = qtext(data['openid']);
      final nextAccessToken = qtext(data['access_token']);
      final updated = <String, dynamic>{
        ...session,
        'musickey': nextKey,
        'scopeKey': _scopeKey,
        if (_validCredential(nextRefreshKey)) 'refresh_key': nextRefreshKey,
        if (nextRefreshIdx.isNotEmpty) 'refresh_idx': nextRefreshIdx,
        'musickeyCreateTime': nextCreateTime > 0
            ? nextCreateTime
            : now().millisecondsSinceEpoch ~/ 1000,
        if (nextExpiredIn > 0) 'expired_in': nextExpiredIn,
        if (nextOpenId.isNotEmpty) 'openid': nextOpenId,
        if (nextAccessToken.isNotEmpty) 'access_token': nextAccessToken,
      };
      await _writeSession(() async {
        if (epoch != _epoch || _session == null) return;
        await storage.write(jsonEncode(updated));
        if (epoch != _epoch) {
          if (_session == null) {
            await storage.clear();
          } else {
            await storage.write(jsonEncode(_session));
          }
          return;
        }
        // 仅刷新同账号票据，不触发 playbackScope 变化以保留当前队列与本机历史。
        _session = updated;
      });
      return epoch == _epoch && _session != null;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<Profile?> account() async {
    final session = _session;
    if (session == null) return null;
    final epoch = _epoch;
    if (_needsProactiveRefresh(session)) {
      await _refreshSession(epoch);
      _check(epoch);
    }
    Future<Profile?> load({required bool allowRefresh}) async {
      final data = await _cgi('rsc/fcgi-bin/fcg_get_profile_homepage.fcg', {
        'cid': '205360838',
        'userid': _uin,
        'reqfrom': '1',
      }, allowRefresh: allowRefresh);
      _check(epoch);
      final creator = qmap(qmap(data['data'])['creator']);
      final name = qtext(creator['nick']);
      if (name.isEmpty) return null;
      return Profile(qqId(_uin), name, quri(creator['headpic']));
    }

    var profile = await load(allowRefresh: true);
    if (profile == null &&
        _refreshKey.isNotEmpty &&
        await _refreshSession(epoch)) {
      _check(epoch);
      profile = await load(allowRefresh: false);
    }
    if (profile == null) throw const MusicFailure('QQ 音乐登录状态无法确认，请重新登录');
    return profile;
  }

  String? _responseCookie(Response<dynamic> response, String name) {
    for (final header in response.headers['set-cookie'] ?? <String>[]) {
      final pair = header.split(';').first;
      final split = pair.indexOf('=');
      if (split > 0 && pair.substring(0, split).trim() == name) {
        return pair.substring(split + 1);
      }
    }
    return null;
  }

  Map<String, String> _oauthCookies(Response<dynamic> response, Uri target) {
    final origin = response.requestOptions.uri;
    final jar = <(String, String, String), ({Cookie cookie, bool hostOnly})>{};
    bool matches(String host, String domain) =>
        host == domain || host.endsWith('.$domain');
    final now = DateTime.now().toUtc();
    for (final header in response.headers['set-cookie'] ?? <String>[]) {
      Cookie cookie;
      try {
        cookie = Cookie.fromSetCookieValue(header);
      } on FormatException {
        continue;
      }
      final hostOnly = cookie.domain == null || cookie.domain!.isEmpty;
      final domain = hostOnly
          ? origin.host
          : cookie.domain!.toLowerCase().replaceFirst(RegExp(r'^\.'), '');
      if (!matches(origin.host, domain)) continue;
      final path = cookie.path?.startsWith('/') == true ? cookie.path! : '/';
      final key = (cookie.name, domain, path);
      final expired = cookie.maxAge != null
          ? cookie.maxAge! <= 0
          : cookie.expires?.isBefore(now) == true;
      if (expired) {
        // Deleting qq.com/name must never delete graph.qq.com/name.
        jar.remove(key);
      } else {
        jar[key] = (cookie: cookie, hostOnly: hostOnly);
      }
    }
    final matching =
        jar.entries.where((entry) {
          final (_, domain, path) = entry.key;
          final domainMatches = entry.value.hostOnly
              ? target.host == domain
              : matches(target.host, domain);
          final pathMatches =
              target.path == path ||
              (target.path.startsWith(path) &&
                  (path.endsWith('/') ||
                      target.path.substring(path.length).startsWith('/')));
          return domainMatches &&
              pathMatches &&
              (!entry.value.cookie.secure || target.scheme == 'https');
        }).toList()..sort((a, b) {
          final paths = b.key.$3.length.compareTo(a.key.$3.length);
          return paths != 0
              ? paths
              : b.key.$2.length.compareTo(a.key.$2.length);
        });
    final cookies = <String, String>{};
    for (final entry in matching) {
      cookies.putIfAbsent(entry.key.$1, () => entry.value.cookie.value);
    }
    return cookies;
  }

  @override
  Future<LoginQr> createLoginQr() async {
    cancelLogin();
    _loginMethod = QqLoginMethod.qq;
    final epoch = _epoch;
    final response = await _get(
      'https://ssl.ptlogin2.qq.com/ptqrshow',
      query: {
        'appid': _appid,
        'e': '2',
        'l': 'M',
        's': '3',
        'd': '72',
        'v': '4',
        't': '0.${Random.secure().nextInt(1 << 30)}',
        'daid': _daid,
        'pt_3rd_aid': _thirdAid,
        'u1': _jump,
      },
      options: Options(
        responseType: ResponseType.bytes,
        headers: {
          'User-Agent': qqUserAgent,
          'Referer': 'https://xui.ptlogin2.qq.com/',
        },
      ),
    );
    _check(epoch);
    final key = _responseCookie(response, 'qrsig');
    final image = response.data;
    if (key == null ||
        !_validCredential(key) ||
        image is! List<int> ||
        image.isEmpty) {
      throw const MusicFailure('无法生成 QQ 登录二维码');
    }
    _loginKey = key;
    return LoginQr(
      key: key,
      instruction: '请使用 QQ 扫描二维码并确认登录',
      image: Uint8List.fromList(image),
    );
  }

  @override
  Future<int> pollLoginQr(String key) async {
    final epoch = _epoch;
    if (key != _loginKey) throw const MusicFailure('登录已取消，请重新生成二维码');
    if (_loginMethod == QqLoginMethod.wechat) return _pollWechat(key, epoch);
    if (_loginMethod == QqLoginMethod.app) {
      if (_appError != null) throw MusicFailure(_appError!);
      return _appStatus;
    }
    final response = await _get(
      'https://ssl.ptlogin2.qq.com/ptqrlogin',
      query: {
        'u1': _jump,
        'ptqrtoken': '${qqHash33(key, seed: 0)}',
        'ptredirect': '0',
        'h': '1',
        't': '1',
        'g': '1',
        'from_ui': '1',
        'ptlang': '2052',
        'action': '0-0-${DateTime.now().millisecondsSinceEpoch}',
        'js_ver': '20102616',
        'js_type': '1',
        'pt_uistyle': '40',
        'aid': _appid,
        'daid': _daid,
        'pt_3rd_aid': _thirdAid,
        'has_onekey': '1',
      },
      options: Options(
        responseType: ResponseType.plain,
        headers: {
          'Cookie': 'qrsig=$key',
          'User-Agent': qqUserAgent,
          'Referer': 'https://xui.ptlogin2.qq.com/',
        },
      ),
    );
    _check(epoch);
    final parts = RegExp(r"'((?:[^'\\]|\\.)*)'")
        .allMatches(qtext(response.data))
        .map((m) => m[1]!)
        .toList();
    if (parts.isEmpty) throw const MusicFailure('QQ 登录返回格式异常');
    switch (parts.first) {
      case '66':
        return 801;
      case '67':
        return 802;
      case '65' || '68':
        return 800;
      case '0':
        if (parts.length < 3) throw const MusicFailure('QQ 登录确认信息缺失');
        await _finishQqLogin(parts[2], epoch);
        return 803;
      default:
        throw const MusicFailure('QQ 登录未成功，请重新生成二维码');
    }
  }

  Future<void> _finishQqLogin(String callback, int epoch) async {
    final uri = Uri.tryParse(callback);
    final uin = uri?.queryParameters['uin'],
        sig = uri?.queryParameters['ptsigx'];
    if (uin == null || sig == null) throw const MusicFailure('QQ 登录确认信息无效');
    final response = await _get(
      'https://ssl.ptlogin2.graph.qq.com/check_sig',
      query: {
        'uin': uin,
        'pttype': '1',
        'service': 'ptqrlogin',
        'nodirect': '0',
        'ptsigx': sig,
        's_url': _jump,
        'ptlang': '2052',
        'ptredirect': '100',
        'aid': _appid,
        'daid': _daid,
        'j_later': '0',
        'low_login_hour': '0',
        'regmaster': '0',
        'pt_login_type': '3',
        'pt_aid': '0',
        'pt_aaid': '16',
        'pt_light': '0',
        'pt_3rd_aid': _thirdAid,
      },
      options: Options(
        responseType: ResponseType.plain,
        followRedirects: false,
        validateStatus: (status) =>
            status != null && status >= 200 && status < 400,
        headers: {
          'User-Agent': qqUserAgent,
          'Referer': 'https://xui.ptlogin2.qq.com/',
        },
      ),
    );
    _check(epoch);
    final authorizeUri = Uri.parse('https://graph.qq.com/oauth2.0/authorize');
    final cookies = _oauthCookies(response, authorizeUri);
    final skey = cookies['p_skey'];
    if (skey == null || skey.isEmpty) {
      throw const MusicFailure('QQ 授权票据未返回，请重试');
    }
    Response<dynamic> authorized;
    try {
      authorized = await http.post<dynamic>(
        authorizeUri.toString(),
        data: {
          'response_type': 'code',
          'client_id': _thirdAid,
          'redirect_uri': 'https://y.qq.com/portal/wx_redirect.html?login_type=1&surl=https://y.qq.com/',
          'scope': 'get_user_info,get_app_friends',
          'state': 'state',
          'switch': '',
          'from_ptlogin': '1',
          'src': '1',
          'update_auth': '1',
          'openapi': '1010_1030',
          'g_tk': '${qqHash33(skey)}',
          'auth_time': '${DateTime.now().millisecondsSinceEpoch}',
          'ui': _guid,
        },
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          responseType: ResponseType.plain,
          followRedirects: false,
          validateStatus: (status) =>
              status != null && status >= 200 && status < 400,
          headers: {
            'User-Agent': qqUserAgent,
            'Referer': 'https://graph.qq.com/',
            'Cookie': cookies.entries
                .map((e) => '${e.key}=${e.value}')
                .join('; '),
          },
        ),
      );
    } on DioException {
      throw const MusicFailure('QQ 授权网络连接失败，请重新登录');
    }
    _check(epoch);
    final location = Uri.tryParse(authorized.headers.value('location') ?? '');
    final code = location?.queryParameters['code'];
    if (code == null || code.isEmpty) throw const MusicFailure('QQ 授权尚未完成，请重试');
    final data = await _call(
      'QQConnectLogin.LoginServer',
      'QQLogin',
      {'code': code},
      anonymous: true,
      extraComm: {'tmeLoginType': '2'},
      epoch: epoch,
    );
    await _saveLogin(data, epoch, loginType: 2);
    _loginKey = null;
  }

  Future<void> _saveLogin(
    QJson data,
    int epoch, {
    required int loginType,
  }) async {
    final musicId = qtext(data['musicid']),
        musicKey = qfirst(data, ['musickey', 'qm_keyst']);
    if (!RegExp(r'^\d+$').hasMatch(musicId) || !_validCredential(musicKey)) {
      throw const MusicFailure('QQ 音乐登录凭据未返回');
    }
    final refreshKey = qtext(data['refresh_key']);
    final refreshIdx = qtext(data['refresh_idx']);
    final createTime = qnum(data['musickeyCreateTime']);
    final expiredIn = qnum(data['expired_in']);
    final openid = qtext(data['openid']);
    final accessToken = qtext(data['access_token']);
    final session = <String, dynamic>{
      'uin': musicId,
      'musickey': musicKey,
      'scopeKey': musicKey,
      'loginType': loginType,
      if (_validCredential(refreshKey)) 'refresh_key': refreshKey,
      if (refreshIdx.isNotEmpty) 'refresh_idx': refreshIdx,
      'musickeyCreateTime': createTime > 0
          ? createTime
          : now().millisecondsSinceEpoch ~/ 1000,
      if (expiredIn > 0) 'expired_in': expiredIn,
      if (openid.isNotEmpty) 'openid': openid,
      if (accessToken.isNotEmpty) 'access_token': accessToken,
    };
    await _writeSession(() async {
      _check(epoch);
      await storage.write(jsonEncode(session));
      if (epoch != _epoch) {
        // A cancel/logout queued after this write must win on disk as well.
        if (_session == null) {
          await storage.clear();
        } else {
          await storage.write(jsonEncode(_session));
        }
        return;
      }
      _session = session;
      _directories.clear();
      _tracks.clear();
      onPlaybackScopeChanged?.call(playbackScope);
    });
    _check(epoch);
  }
}
