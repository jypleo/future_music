import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../models/music.dart';
import '../models/music_source.dart';

/// 局域网扫码助手工作模式。
enum LanCompanionMode { textInput, musicSource }

/// 手机通过局域网提交的音乐源载荷。
class LanSourcePayload {
  const LanSourcePayload({this.name, this.code, this.url});

  final String? name;
  final String? code;
  final String? url;
}

/// 探测本机可用的局域网 IPv4 地址（优先 192.168 / 10 / 172.16-31 私有网段）。
Future<List<String>> resolveLocalLanAddresses() async {
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
      includeLinkLocal: false,
    );
    final candidates = <String>{};
    for (final iface in interfaces) {
      for (final addr in iface.addresses) {
        final ip = addr.address;
        if (_isUsableLanIpv4(ip)) {
          candidates.add(ip);
        }
      }
    }
    final sorted = candidates.toList()
      ..sort((a, b) {
        final diff = _lanPriority(a).compareTo(_lanPriority(b));
        return diff != 0 ? diff : a.compareTo(b);
      });
    return sorted;
  } catch (_) {
    return const [];
  }
}

bool _isUsableLanIpv4(String ip) {
  if (ip.startsWith('127.') || ip.startsWith('169.254.') || ip == '0.0.0.0') {
    return false;
  }
  return true;
}

int _lanPriority(String ip) {
  if (ip.startsWith('192.168.')) return 0;
  if (ip.startsWith('10.')) return 1;
  if (ip.startsWith('172.')) {
    final parts = ip.split('.');
    final second = parts.length > 1 ? int.tryParse(parts[1]) : null;
    if (second != null && second >= 16 && second <= 31) return 2;
  }
  return 3;
}

/// 轻量级局域网 HTTP 扫码助手服务：
/// 仅在扫码弹窗打开期间运行，通过一次性随机 token 校验请求。
class LanCompanionServer {
  LanCompanionServer({
    required this.mode,
    required this.title,
    this.hint = '',
    this.initialText = '',
    this.onTextSubmitted,
    this.onSourceSubmitted,
    Future<List<String>> Function()? addressResolver,
    InternetAddress? bindAddress,
  }) : _addressResolver = addressResolver ?? resolveLocalLanAddresses,
       _bindAddress = bindAddress ?? InternetAddress.anyIPv4;

  static const int maxTextLength = 1000;
  static const int maxTextBodyBytes = 16 * 1024;
  static const int maxSourceBodyBytes = SourceScript.maxBytes * 2 + 64 * 1024;

  final LanCompanionMode mode;
  final String title;
  final String hint;
  final String initialText;
  final Future<void> Function(String text)? onTextSubmitted;
  final Future<void> Function(LanSourcePayload payload)? onSourceSubmitted;
  final Future<List<String>> Function() _addressResolver;
  final InternetAddress _bindAddress;

  HttpServer? _server;
  String _token = '';
  List<String> _addresses = const [];
  bool _closed = false;

  int get port => _server?.port ?? 0;
  String get token => _token;
  List<String> get addresses => _addresses;
  bool get isRunning => _server != null && !_closed;

  Uri urlForHost(String host) => Uri(
    scheme: 'http',
    host: host,
    port: port,
    path: '/',
    queryParameters: {'t': token},
  );

  /// 启动临时局域网 HTTP 服务并返回探测到的可用局域网 IP 列表。
  Future<List<String>> start() async {
    if (_server != null) return _addresses;
    _token = _generateToken();
    _addresses = await _addressResolver();
    final server = await HttpServer.bind(_bindAddress, 0);
    if (_closed) {
      await server.close(force: true);
      return _addresses;
    }
    _server = server;
    unawaited(_serve(server));
    return _addresses;
  }

  Future<void> close({bool force = false}) async {
    _closed = true;
    final server = _server;
    _server = null;
    if (server != null) {
      await server.close(force: force);
    }
  }

  static String _generateToken() {
    final random = Random.secure();
    final bytes = List<int>.generate(12, (_) => random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<void> _serve(HttpServer server) async {
    try {
      await for (final request in server) {
        if (_closed) break;
        unawaited(_handleRequest(request));
      }
    } catch (_) {
      // 关闭服务时忽略监听中断异常。
    }
  }

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      final path = request.uri.path;
      final token = request.uri.queryParameters['t'];
      if (token != _token) {
        await _sendJson(request.response, HttpStatus.forbidden, const {
          'ok': false,
          'message': '二维码已失效，请重新扫码',
        });
        return;
      }

      if (request.method == 'GET' && (path == '/' || path.isEmpty)) {
        final html = mode == LanCompanionMode.textInput
            ? _buildTextInputHtml()
            : _buildSourceUploadHtml();
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.html
          ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
          ..write(html);
        await request.response.close();
        return;
      }

      if (request.method == 'POST' &&
          path == '/api/text' &&
          mode == LanCompanionMode.textInput) {
        await _handleTextPost(request);
        return;
      }

      if (request.method == 'POST' &&
          path == '/api/source' &&
          mode == LanCompanionMode.musicSource) {
        await _handleSourcePost(request);
        return;
      }

      await _sendJson(request.response, HttpStatus.notFound, const {
        'ok': false,
        'message': '接口不存在',
      });
    } catch (_) {
      try {
        await _sendJson(
          request.response,
          HttpStatus.internalServerError,
          const {'ok': false, 'message': '服务处理失败，请重试'},
        );
      } catch (_) {}
    }
  }

  Future<void> _handleTextPost(HttpRequest request) async {
    final raw = await _readBody(request, maxTextBodyBytes);
    if (raw == null) {
      await _sendJson(
        request.response,
        HttpStatus.requestEntityTooLarge,
        const {'ok': false, 'message': '输入内容过长'},
      );
      return;
    }
    final decoded = _decodeJsonMap(raw);
    final text = decoded?['text'] is String
        ? (decoded!['text'] as String).trim()
        : '';
    if (text.isEmpty) {
      await _sendJson(request.response, HttpStatus.badRequest, const {
        'ok': false,
        'message': '请输入要发送的内容',
      });
      return;
    }
    if (text.length > maxTextLength) {
      await _sendJson(request.response, HttpStatus.badRequest, const {
        'ok': false,
        'message': '输入内容不能超过 $maxTextLength 个字符',
      });
      return;
    }
    try {
      await onTextSubmitted?.call(text);
      await _sendJson(request.response, HttpStatus.ok, const {
        'ok': true,
        'message': '已发送到电视',
      });
    } catch (error) {
      await _sendJson(request.response, HttpStatus.badRequest, {
        'ok': false,
        'message': _errorMessage(error),
      });
    }
  }

  Future<void> _handleSourcePost(HttpRequest request) async {
    final raw = await _readBody(request, maxSourceBodyBytes);
    if (raw == null) {
      await _sendJson(
        request.response,
        HttpStatus.requestEntityTooLarge,
        const {'ok': false, 'message': '音源脚本不能超过 2 MB'},
      );
      return;
    }
    final decoded = _decodeJsonMap(raw);
    if (decoded == null) {
      await _sendJson(request.response, HttpStatus.badRequest, const {
        'ok': false,
        'message': '请求格式无效',
      });
      return;
    }
    final name = decoded['name'] is String
        ? (decoded['name'] as String).trim()
        : null;
    final code = decoded['code'] is String ? decoded['code'] as String : null;
    final url = decoded['url'] is String
        ? (decoded['url'] as String).trim()
        : null;
    final hasCode = code != null && code.trim().isNotEmpty;
    final hasUrl = url != null && url.isNotEmpty;
    if (!hasCode && !hasUrl) {
      await _sendJson(request.response, HttpStatus.badRequest, const {
        'ok': false,
        'message': '请选择 .js 音源文件、粘贴脚本或填写下载地址',
      });
      return;
    }
    if (hasCode && utf8.encode(code).length > SourceScript.maxBytes) {
      await _sendJson(request.response, HttpStatus.badRequest, const {
        'ok': false,
        'message': '音源脚本不能超过 2 MB',
      });
      return;
    }
    try {
      await onSourceSubmitted?.call(
        LanSourcePayload(
          name: name == null || name.isEmpty ? null : name,
          code: hasCode ? code : null,
          url: hasUrl ? url : null,
        ),
      );
      await _sendJson(request.response, HttpStatus.ok, const {
        'ok': true,
        'message': '音源已成功发送到电视',
      });
    } catch (error) {
      await _sendJson(request.response, HttpStatus.badRequest, {
        'ok': false,
        'message': _errorMessage(error),
      });
    }
  }

  Future<List<int>?> _readBody(HttpRequest request, int maxBytes) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in request) {
      if (builder.length + chunk.length > maxBytes) {
        return null;
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  Map<String, dynamic>? _decodeJsonMap(List<int> bytes) {
    try {
      final value = jsonDecode(utf8.decode(bytes));
      return value is Map<String, dynamic> ? value : null;
    } catch (_) {
      return null;
    }
  }

  String _errorMessage(Object error) =>
      error is MusicFailure ? error.message : '操作失败，请检查内容后重试';

  Future<void> _sendJson(
    HttpResponse response,
    int statusCode,
    Map<String, Object?> data,
  ) async {
    response
      ..statusCode = statusCode
      ..headers.contentType = ContentType.json
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
      ..headers.set(HttpHeaders.connectionHeader, 'close')
      ..write(jsonEncode(data));
    await response.close();
  }

  static String _escapeHtml(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');

  String _buildTextInputHtml() {
    final safeTitle = _escapeHtml(title);
    final safeHint = _escapeHtml(hint.isEmpty ? '请输入文字内容' : hint);
    final safeInitial = _escapeHtml(initialText);
    return '''
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
<title>FutureMusic · $safeTitle</title>
<style>
  :root { color-scheme: dark; }
  * { box-sizing: border-box; }
  body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Microsoft YaHei", sans-serif; background: #06070C; color: #F3F5FF; padding: 20px; }
  .card { max-width: 520px; margin: 16px auto; background: #111522; border: 1px solid #303B55; border-radius: 18px; padding: 22px; }
  h1 { margin: 0 0 8px; font-size: 20px; }
  .sub { color: #A4AFC8; font-size: 13px; margin: 0 0 18px; }
  textarea { width: 100%; min-height: 110px; border-radius: 14px; border: 1px solid #303B55; background: #1B2235; color: #F3F5FF; padding: 14px; font-size: 16px; outline: none; resize: vertical; }
  textarea:focus { border-color: #67E8F9; }
  button { width: 100%; margin-top: 14px; padding: 14px; border: 0; border-radius: 14px; background: #67E8F9; color: #06070C; font-size: 16px; font-weight: 700; cursor: pointer; }
  button:disabled { opacity: 0.6; }
  .status { margin-top: 14px; font-size: 14px; min-height: 20px; }
  .ok { color: #67E8F9; }
  .err { color: #FF9BA9; }
</style>
</head>
<body>
  <div class="card">
    <h1>$safeTitle</h1>
    <p class="sub">手机与电视在同一局域网内，提交后将自动填入电视端。</p>
    <form id="f">
      <textarea id="text" placeholder="$safeHint" autofocus>$safeInitial</textarea>
      <button id="btn" type="submit">发送到电视</button>
    </form>
    <div id="status" class="status"></div>
  </div>
<script>
const token = new URLSearchParams(location.search).get('t') || '';
const form = document.getElementById('f');
const input = document.getElementById('text');
const btn = document.getElementById('btn');
const statusEl = document.getElementById('status');
form.addEventListener('submit', async (e) => {
  e.preventDefault();
  const text = input.value.trim();
  if (!text) { statusEl.className = 'status err'; statusEl.textContent = '请输入内容'; return; }
  btn.disabled = true;
  statusEl.className = 'status';
  statusEl.textContent = '正在发送…';
  try {
    const res = await fetch('/api/text?t=' + encodeURIComponent(token), {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ text })
    });
    const data = await res.json();
    statusEl.className = 'status ' + (data.ok ? 'ok' : 'err');
    statusEl.textContent = data.message || (data.ok ? '已发送' : '发送失败');
  } catch (_) {
    statusEl.className = 'status err';
    statusEl.textContent = '连接电视失败，请确认同一 Wi-Fi 且未关闭弹窗';
  } finally {
    btn.disabled = false;
  }
});
</script>
</body>
</html>
''';
  }

  String _buildSourceUploadHtml() {
    final safeTitle = _escapeHtml(title);
    return '''
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
<title>FutureMusic · $safeTitle</title>
<style>
  :root { color-scheme: dark; }
  * { box-sizing: border-box; }
  body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Microsoft YaHei", sans-serif; background: #06070C; color: #F3F5FF; padding: 18px; }
  .card { max-width: 560px; margin: 12px auto; background: #111522; border: 1px solid #303B55; border-radius: 18px; padding: 20px; }
  h1 { margin: 0 0 6px; font-size: 20px; }
  .sub { color: #A4AFC8; font-size: 13px; margin: 0 0 18px; line-height: 1.5; }
  label { display: block; font-size: 13px; color: #A4AFC8; margin: 14px 0 6px; }
  input[type=text], input[type=url], textarea { width: 100%; border-radius: 12px; border: 1px solid #303B55; background: #1B2235; color: #F3F5FF; padding: 12px; font-size: 15px; outline: none; }
  input:focus, textarea:focus { border-color: #67E8F9; }
  input[type=file] { width: 100%; padding: 12px; border-radius: 12px; border: 1px dashed #303B55; background: #1B2235; color: #F3F5FF; }
  textarea { min-height: 120px; font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 13px; resize: vertical; }
  button { width: 100%; margin-top: 16px; padding: 14px; border: 0; border-radius: 14px; background: #67E8F9; color: #06070C; font-size: 16px; font-weight: 700; cursor: pointer; }
  button:disabled { opacity: 0.6; }
  .status { margin-top: 14px; font-size: 14px; min-height: 20px; line-height: 1.5; }
  .ok { color: #67E8F9; }
  .err { color: #FF9BA9; }
  .divider { text-align: center; color: #A4AFC8; font-size: 12px; margin: 16px 0 6px; }
</style>
</head>
<body>
  <div class="card">
    <h1>$safeTitle</h1>
    <p class="sub">支持上传 LX 格式 <code>.js</code> 音乐源脚本（最大 2 MB），或填写下载地址 / 粘贴脚本内容直接推送到电视。</p>
    <form id="f">
      <label for="name">音源名称（可选，留空自动识别）</label>
      <input id="name" type="text" maxlength="100" placeholder="例如：我的音源">

      <label for="file">方式一：选择本地 .js 文件</label>
      <input id="file" type="file" accept=".js,text/javascript,application/javascript,text/plain">

      <div class="divider">或者</div>

      <label for="url">方式二：填写音源下载地址</label>
      <input id="url" type="url" placeholder="https://example.com/source.js">

      <div class="divider">或者</div>

      <label for="code">方式三：粘贴音源脚本代码</label>
      <textarea id="code" placeholder="粘贴完整的 LX .js 音源脚本内容…"></textarea>

      <button id="btn" type="submit">上传并导入到电视</button>
    </form>
    <div id="status" class="status"></div>
  </div>
<script>
const token = new URLSearchParams(location.search).get('t') || '';
const form = document.getElementById('f');
const nameEl = document.getElementById('name');
const fileEl = document.getElementById('file');
const urlEl = document.getElementById('url');
const codeEl = document.getElementById('code');
const btn = document.getElementById('btn');
const statusEl = document.getElementById('status');

form.addEventListener('submit', async (e) => {
  e.preventDefault();
  let code = codeEl.value;
  const url = urlEl.value.trim();
  const file = fileEl.files && fileEl.files[0];
  if (file) {
    if (file.size > ${SourceScript.maxBytes}) {
      statusEl.className = 'status err';
      statusEl.textContent = '音源脚本不能超过 2 MB';
      return;
    }
    code = await file.text();
  }
  if (!code.trim() && !url) {
    statusEl.className = 'status err';
    statusEl.textContent = '请选择 .js 文件、填写下载地址或粘贴脚本内容';
    return;
  }
  btn.disabled = true;
  statusEl.className = 'status';
  statusEl.textContent = '正在推送到电视并校验脚本…';
  try {
    const res = await fetch('/api/source?t=' + encodeURIComponent(token), {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        name: nameEl.value.trim(),
        code: code.trim() ? code : null,
        url: code.trim() ? null : url
      })
    });
    const data = await res.json();
    statusEl.className = 'status ' + (data.ok ? 'ok' : 'err');
    statusEl.textContent = data.message || (data.ok ? '导入成功' : '导入失败');
    if (data.ok) {
      fileEl.value = '';
      urlEl.value = '';
      codeEl.value = '';
    }
  } catch (_) {
    statusEl.className = 'status err';
    statusEl.textContent = '连接电视失败，请确认手机与电视在同一 Wi-Fi 下';
  } finally {
    btn.disabled = false;
  }
});
</script>
</body>
</html>
''';
  }
}
