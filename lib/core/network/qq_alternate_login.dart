part of 'qq_repository.dart';

mixin _QqAlternateLogin on _QqBase, _QqLogin implements QqLoginMethods {
  static const _wxAppId = 'wx48db31d50e334801';

  @override
  Future<LoginQr> createQqLoginQr(QqLoginMethod method) {
    if (method == QqLoginMethod.qq) return createLoginQr();
    cancelLogin();
    _loginMethod = method;
    final epoch = _epoch;
    return method == QqLoginMethod.wechat
        ? _createWechat(epoch)
        : _createAppLogin(epoch);
  }

  Future<LoginQr> _createWechat(int epoch) async {
    final page = await _get(
      'https://open.weixin.qq.com/connect/qrconnect',
      query: {
        'appid': _wxAppId,
        'redirect_uri': 'https://y.qq.com/portal/wx_redirect.html?login_type=2&surl=https://y.qq.com/',
        'response_type': 'code',
        'scope': 'snsapi_login',
        'state': 'STATE',
        'href': 'https://y.qq.com/mediastyle/music_v17/src/css/popup_wechat.css#wechat_redirect',
      },
      options: Options(
        responseType: ResponseType.plain,
        headers: {'User-Agent': qqUserAgent},
      ),
    );
    _check(epoch);
    final key = RegExp(r'''(?:/connect/qrcode/|uuid=)([a-zA-Z0-9_-]+)''')
        .firstMatch(qtext(page.data))
        ?.group(1);
    if (key == null) throw const MusicFailure('无法生成微信登录二维码，请重试');
    final response = await _get(
      'https://open.weixin.qq.com/connect/qrcode/$key',
      options: Options(
        responseType: ResponseType.bytes,
        headers: {
          'User-Agent': qqUserAgent,
          'Referer': 'https://open.weixin.qq.com/',
        },
      ),
    );
    _check(epoch);
    final bytes = response.data;
    if (bytes is! List<int> || bytes.isEmpty) {
      throw const MusicFailure('微信二维码加载失败，请重试');
    }
    _loginKey = key;
    return LoginQr(
      key: key,
      instruction: '请使用微信扫描二维码并确认登录',
      image: Uint8List.fromList(bytes),
    );
  }

  @override
  Future<int> _pollWechat(String key, int epoch) async {
    final response = await _get(
      'https://lp.open.weixin.qq.com/connect/l/qrconnect',
      query: {'uuid': key, '_': '${DateTime.now().millisecondsSinceEpoch}'},
      options: Options(
        responseType: ResponseType.plain,
        receiveTimeout: const Duration(seconds: 35),
        headers: {
          'User-Agent': qqUserAgent,
          'Referer': 'https://open.weixin.qq.com/',
        },
      ),
    );
    _check(epoch);
    final text = qtext(response.data);
    final code = RegExp(r'window\.wx_errcode\s*=\s*(\d+)')
        .firstMatch(text)
        ?.group(1);
    switch (code) {
      case '408':
        return 801;
      case '404':
        return 802;
      case '402' || '403':
        return 800;
      case '405':
        final auth = RegExp(
          r'''window\.wx_code\s*=\s*['"]([a-zA-Z0-9_-]+)['"]''',
        ).firstMatch(text)?.group(1);
        if (auth == null) throw const MusicFailure('微信授权信息未返回，请重试');
        final data = await _call(
          'music.login.LoginServer',
          'Login',
          {'code': auth, 'strAppid': _wxAppId},
          extraComm: {'tmeLoginType': '1'},
          anonymous: true,
          epoch: epoch,
        );
        await _saveLogin(data, epoch, loginType: 1);
        _loginKey = null;
        return 803;
      default:
        throw const MusicFailure('微信登录返回格式异常，请刷新二维码');
    }
  }

  Future<LoginQr> _createAppLogin(int epoch) async {
    final client = QqAppLoginClient(http, _desktopGuid.toLowerCase());
    _appLoginClient = client;
    QqLoginPush? push;
    try {
      await client.initialize();
      _check(epoch);
      final data = await client.call(
        'music.login.LoginServer',
        'CreateQRCode',
        {'tmeAppID': 'qqmusic', 'ct': 11, 'cv': QqAppLoginClient.version},
        extraComm: {'ct': 23, 'cv': 0},
      );
      _check(epoch);
      final key = qtext(data['qrcodeID']), encoded = qtext(data['qrcode']);
      final marker = encoded.indexOf('base64,');
      if (!_validCredential(key) ||
          marker < 0 ||
          encoded.length > 2 * 1024 * 1024) {
        throw const FormatException();
      }
      final image = base64Decode(encoded.substring(marker + 7));
      if (image.isEmpty) throw const FormatException();
      _loginKey = key;
      push = QqLoginPush(connector: pushConnector);
      _loginPush = push;
      await push.connect(key);
      _check(epoch);
      _appStatus = 801;
      _appError = null;
      _loginLifetime = Timer(const Duration(seconds: 120), () {
        if (epoch != _epoch) return;
        cancelLogin();
        _loginKey = key;
        _appStatus = 800;
      });
      unawaited(_watchAppLogin(push, client, key, epoch));
      final url = Uri.https(
        'y.qq.com',
        '/m/client/qr_code_login/authorize.html',
        {'qrcode_id': key},
      );
      return LoginQr(
        key: key,
        instruction: '请使用 QQ 音乐扫码，或打开 QQ 音乐确认授权',
        image: Uint8List.fromList(image),
        url: url.toString(),
        externalAppUrl: Uri.parse(
          'qqmusic://qq.com/ui/openUrl?p=${Uri.encodeComponent(jsonEncode({'url': url.toString()}))}',
        ),
      );
    } catch (error) {
      client.cancel();
      await push?.close();
      if (epoch == _epoch) {
        _loginKey = null;
        _loginPush = null;
        _appLoginClient = null;
      }
      if (error is MusicFailure) rethrow;
      throw const MusicFailure('QQ 音乐授权准备失败，请刷新重试');
    }
  }

  Future<void> _watchAppLogin(
    QqLoginPush push,
    QqAppLoginClient client,
    String key,
    int epoch,
  ) async {
    try {
      while (epoch == _epoch && _appStatus != 800) {
        final message = await push.nextMessage();
        _check(epoch);
        if (message.topic != 'management.qrcode_login/$key') continue;
        switch (message.properties['type']) {
          case 'scanned':
            _appStatus = 802;
          case 'canceled' || 'timeout':
            _appStatus = 800;
            return;
          case 'loginFailed':
            throw const MusicFailure('QQ 音乐拒绝了本次授权，请刷新重试');
          case 'cookies':
            final payload = qmap(jsonDecode(utf8.decode(message.payload)));
            final cookies = qmap(payload['cookies']);
            final uin = int.tryParse(
              qtext(qmap(cookies['qqmusic_uin'])['value']),
            );
            final token = qtext(qmap(cookies['qqmusic_key'])['value']);
            if (payload.isEmpty ||
                uin == null ||
                uin <= 0 ||
                !_validCredential(token)) {
              throw const FormatException();
            }
            final data = await client.call(
              'music.login.LoginServer',
              'Login',
              {'musicid': uin, 'qrCodeID': key, 'token': token},
              extraComm: {'tmeLoginType': 6},
            );
            _check(epoch);
            final musicKey = qfirst(data, ['musickey', 'qm_keyst']);
            await _saveLogin(
              data,
              epoch,
              loginType: musicKey.startsWith('W_X') ? 1 : 2,
            );
            _appStatus = 803;
            return;
        }
      }
    } catch (_) {
      if (epoch == _epoch && _appStatus != 800) _appError = 'QQ 音乐授权未完成，请刷新重试';
    } finally {
      if (epoch == _epoch) {
        _loginLifetime?.cancel();
        _loginLifetime = null;
      }
      client.cancel();
      await push.close();
    }
  }
}
