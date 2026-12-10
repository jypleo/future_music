import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../app/music_source_controller.dart';
import '../../app/theme.dart';
import '../models/music.dart';
import '../models/music_source.dart';
import '../network/lan_companion_server.dart';
import '../sources/lx_http.dart';
import 'music_widgets.dart';

typedef LanServerFactory = LanCompanionServer Function({
  required LanCompanionMode mode,
  required String title,
  String hint,
  String initialText,
  Future<void> Function(String text)? onTextSubmitted,
  Future<void> Function(LanSourcePayload payload)? onSourceSubmitted,
});

LanCompanionServer _defaultLanServerFactory({
  required LanCompanionMode mode,
  required String title,
  String hint = '',
  String initialText = '',
  Future<void> Function(String text)? onTextSubmitted,
  Future<void> Function(LanSourcePayload payload)? onSourceSubmitted,
}) => LanCompanionServer(
  mode: mode,
  title: title,
  hint: hint,
  initialText: initialText,
  onTextSubmitted: onTextSubmitted,
  onSourceSubmitted: onSourceSubmitted,
);

/// 可在测试中覆写的局域网扫码服务工厂。
final lanServerFactoryProvider = Provider<LanServerFactory>(
  (ref) => _defaultLanServerFactory,
);

/// 弹出“局域网扫码输入”二维码对话框，收到手机提交的文本后自动返回。
Future<String?> showLanTextInputDialog(
  BuildContext context, {
  required String title,
  String hint = '',
  String initialText = '',
}) => showDialog<String>(
  context: context,
  builder: (_) =>
      _LanTextInputDialog(title: title, hint: hint, initialText: initialText),
);

/// 弹出“局域网扫码上传音乐源”二维码对话框，支持上传 .js、粘贴脚本或推送 URL。
Future<bool?> showLanSourceUploadDialog(
  BuildContext context, {
  MusicSourceEntry? editingEntry,
}) => showDialog<bool>(
  context: context,
  builder: (_) => _LanSourceUploadDialog(editingEntry: editingEntry),
);

class _LanTextInputDialog extends ConsumerStatefulWidget {
  const _LanTextInputDialog({
    required this.title,
    required this.hint,
    required this.initialText,
  });

  final String title;
  final String hint;
  final String initialText;

  @override
  ConsumerState<_LanTextInputDialog> createState() =>
      _LanTextInputDialogState();
}

class _LanTextInputDialogState extends ConsumerState<_LanTextInputDialog> {
  LanCompanionServer? _server;
  List<String> _hosts = const [];
  int _hostIndex = 0;
  String? _error;
  bool _starting = true;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    final factory = ref.read(lanServerFactoryProvider);
    final server = factory(
      mode: LanCompanionMode.textInput,
      title: widget.title,
      hint: widget.hint,
      initialText: widget.initialText,
      onTextSubmitted: (text) async {
        // 先让 HTTP 响应返回给手机端，再在下一帧关闭二维码弹窗。
        scheduleMicrotask(() {
          if (mounted) Navigator.of(context).pop(text);
        });
      },
    );
    _server = server;
    try {
      final hosts = await server.start();
      if (!mounted) return;
      setState(() {
        _hosts = hosts;
        _starting = false;
        if (hosts.isEmpty) {
          _error = '未检测到局域网 Wi-Fi/以太网地址，请确认设备已联网';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _error = '无法启动局域网扫码服务，请稍后重试';
      });
    }
  }

  @override
  void dispose() {
    unawaited(_server?.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final url = _hosts.isEmpty || _server == null
        ? null
        : _server!.urlForHost(_hosts[_hostIndex]).toString();
    return _LanQrScaffold(
      title: widget.title,
      description: '使用手机浏览器扫描二维码，输入文字后点击发送，电视将自动接收并填充。',
      starting: _starting,
      error: _error,
      url: url,
      hosts: _hosts,
      hostIndex: _hostIndex,
      onSwitchHost: _hosts.length > 1
          ? () => setState(() => _hostIndex = (_hostIndex + 1) % _hosts.length)
          : null,
      statusText: '等待手机扫码输入…',
      closeLabel: '取消',
      onClose: () => Navigator.of(context).pop(),
    );
  }
}

class _LanSourceUploadDialog extends ConsumerStatefulWidget {
  const _LanSourceUploadDialog({this.editingEntry});

  final MusicSourceEntry? editingEntry;

  @override
  ConsumerState<_LanSourceUploadDialog> createState() =>
      _LanSourceUploadDialogState();
}

class _LanSourceUploadDialogState
    extends ConsumerState<_LanSourceUploadDialog> {
  LanCompanionServer? _server;
  final _cancel = CancelToken();
  List<String> _hosts = const [];
  int _hostIndex = 0;
  String? _error;
  String? _status;
  bool _starting = true;
  bool _importedAny = false;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    final factory = ref.read(lanServerFactoryProvider);
    final editing = widget.editingEntry;
    final server = factory(
      mode: LanCompanionMode.musicSource,
      title: editing == null ? '局域网扫码上传音乐源' : '扫码更新“${editing.name}”',
      onSourceSubmitted: _handleUpload,
    );
    _server = server;
    try {
      final hosts = await server.start();
      if (!mounted) return;
      setState(() {
        _hosts = hosts;
        _starting = false;
        if (hosts.isEmpty) {
          _error = '未检测到局域网 Wi-Fi/以太网地址，请确认设备已联网';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _error = '无法启动局域网上传服务，请稍后重试';
      });
    }
  }

  Future<void> _handleUpload(LanSourcePayload payload) async {
    final controller = ref.read(musicSourceControllerProvider);
    if (controller == null) {
      throw const MusicFailure('音乐源服务暂不可用');
    }
    var code = payload.code;
    if (code == null && payload.url != null) {
      if (mounted) {
        setState(() => _status = '正在从推送的地址下载音源…');
      }
      code = await _downloadSource(payload.url!);
    }
    if (code == null || code.trim().isEmpty) {
      throw const MusicFailure('未收到有效的音源脚本内容');
    }
    final editing = widget.editingEntry;
    final script = SourceScript(code);
    if (editing == null) {
      await controller.add(code, name: payload.name ?? script.name);
    } else {
      await controller.update(
        editing.id,
        name: payload.name ?? editing.name,
        code: code,
      );
    }
    if (mounted) {
      setState(() {
        _importedAny = true;
        _error = null;
        _status = '已成功导入：${payload.name ?? script.name}';
      });
    }
  }

  Future<String> _downloadSource(String url) async {
    final http = LxHttp();
    try {
      final response = await http.request(url, {
        'method': 'GET',
        'binary': true,
      }, _cancel);
      if (response['statusCode'] != 200) {
        throw const MusicFailure('音源下载失败，请检查地址');
      }
      final bytes = (response['body'] as List).cast<int>();
      if (bytes.length > SourceScript.maxBytes) {
        throw const MusicFailure('音源脚本不能超过 2 MB');
      }
      return utf8.decode(bytes);
    } catch (error) {
      if (error is MusicFailure) rethrow;
      throw MusicFailure(failureText(error));
    } finally {
      http.client.close(force: true);
    }
  }

  @override
  void dispose() {
    _cancel.cancel();
    unawaited(_server?.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.editingEntry;
    final url = _hosts.isEmpty || _server == null
        ? null
        : _server!.urlForHost(_hosts[_hostIndex]).toString();
    return _LanQrScaffold(
      title: editing == null ? '局域网扫码上传音乐源' : '扫码更换音源脚本',
      description: '用手机浏览器扫码打开页面，可直接上传本地 .js 音源文件、粘贴代码或推送下载地址。',
      starting: _starting,
      error: _error,
      url: url,
      hosts: _hosts,
      hostIndex: _hostIndex,
      onSwitchHost: _hosts.length > 1
          ? () => setState(() => _hostIndex = (_hostIndex + 1) % _hosts.length)
          : null,
      statusText: _status ?? '等待手机上传音源（需同一 Wi-Fi / 局域网）…',
      statusSuccess: _importedAny,
      closeLabel: _importedAny ? '完成' : '关闭',
      onClose: () => Navigator.of(context).pop(_importedAny),
    );
  }
}

class _LanQrScaffold extends StatelessWidget {
  const _LanQrScaffold({
    required this.title,
    required this.description,
    required this.starting,
    required this.error,
    required this.url,
    required this.hosts,
    required this.hostIndex,
    required this.onSwitchHost,
    required this.statusText,
    this.statusSuccess = false,
    required this.closeLabel,
    required this.onClose,
  });

  final String title;
  final String description;
  final bool starting;
  final String? error;
  final String? url;
  final List<String> hosts;
  final int hostIndex;
  final VoidCallback? onSwitchHost;
  final String statusText;
  final bool statusSuccess;
  final String closeLabel;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = context.musicColors;
    return AlertDialog(
      key: const ValueKey('lan-companion-dialog'),
      title: Text(title),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                description,
                style: TextStyle(color: colors.muted, height: 1.45),
              ),
              const SizedBox(height: 16),
              if (starting)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: CircularProgressIndicator(),
                )
              else if (error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                    textAlign: TextAlign.center,
                  ),
                )
              else if (url != null) ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: QrImageView(
                    key: const ValueKey('lan-companion-qr'),
                    data: url!,
                    size: 210,
                    backgroundColor: Colors.white,
                  ),
                ),
                const SizedBox(height: 12),
                SelectableText(
                  url!,
                  key: const ValueKey('lan-companion-url'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.muted,
                    fontFamily: 'monospace',
                  ),
                ),
                if (onSwitchHost != null) ...[
                  const SizedBox(height: 8),
                  TextButton.icon(
                    key: const ValueKey('lan-switch-host'),
                    onPressed: onSwitchHost,
                    icon: const Icon(Icons.lan_outlined, size: 18),
                    label: Text('切换局域网地址 (${hostIndex + 1}/${hosts.length})'),
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  statusText,
                  key: const ValueKey('lan-companion-status'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: statusSuccess ? colors.accent : colors.muted,
                    fontWeight: statusSuccess
                        ? FontWeight.w600
                        : FontWeight.normal,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          key: const ValueKey('lan-companion-close'),
          autofocus: true,
          onPressed: onClose,
          child: Text(closeLabel),
        ),
      ],
    );
  }
}
