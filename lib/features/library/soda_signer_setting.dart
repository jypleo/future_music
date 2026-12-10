import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/network/soda/soda_login.dart';
import '../../core/network/soda/soda_repository.dart';
import '../../core/network/soda/soda_signer.dart';
import '../../core/widgets/music_widgets.dart';

/// “我的”页汽水签名服务入口卡片（仅当前平台为汽水音乐时展示）。
class SodaSignerSetting extends ConsumerStatefulWidget {
  const SodaSignerSetting({super.key});

  @override
  ConsumerState<SodaSignerSetting> createState() => _SodaSignerSettingState();
}

class _SodaSignerSettingState extends ConsumerState<SodaSignerSetting> {
  Future<void> _openManager(SodaSignerConfig config) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => _SodaSignerManagerPage(config: config)),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(currentPlatformProvider).isSoda) {
      return const SizedBox.shrink();
    }
    final repo = ref.watch(platformRepositoryProvider);
    if (repo is! SodaRepository) return const SizedBox.shrink();
    final config = repo.signerConfig;
    final active = config.active;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Material(
        color: context.musicColors.surface,
        borderRadius: BorderRadius.circular(18),
        child: ListTile(
          key: const ValueKey('soda-signer-setting'),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 18,
            vertical: 4,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          leading: const Icon(
            Icons.verified_user_outlined,
            color: Color(0xff00c4a7),
          ),
          title: const Text('汽水签名服务'),
          subtitle: Text(
            active == null ? '已关闭（仅可试听或使用第三方音源）' : '当前：${active.displayName}',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _openManager(config),
        ),
      ),
    );
  }
}

class _SodaSignerManagerPage extends StatefulWidget {
  const _SodaSignerManagerPage({required this.config});
  final SodaSignerConfig config;

  @override
  State<_SodaSignerManagerPage> createState() => _SodaSignerManagerPageState();
}

class _SodaSignerManagerPageState extends State<_SodaSignerManagerPage> {
  final _latencies = <String, String>{};
  final _measuring = <String>{};

  Future<void> _measure(SodaSignerService service) async {
    if (_measuring.contains(service.url)) return;
    setState(() => _measuring.add(service.url));
    try {
      final elapsed = await widget.config.measureLatency(service.url);
      if (mounted) {
        setState(
          () => _latencies[service.url] = '${elapsed.inMilliseconds} ms',
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() => _latencies[service.url] = '不可达');
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(failureText(error))));
      }
    } finally {
      if (mounted) setState(() => _measuring.remove(service.url));
    }
  }

  Future<void> _addService() async {
    final result = await showDialog<({String url, String token, String label})>(
      context: context,
      builder: (_) => const _AddSignerDialog(),
    );
    if (result == null || !mounted) return;
    try {
      await widget.config.upsert(
        result.url,
        token: result.token,
        label: result.label,
      );
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(failureText(error))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = widget.config;
    return Scaffold(
      appBar: AppBar(title: const Text('汽水签名服务')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          SwitchListTile(
            key: const ValueKey('soda-signer-enabled'),
            title: const Text('启用远程签名服务'),
            subtitle: const Text(
              '用于汽水音乐 PC 接口与 VIP 整曲取流；开启第三方 LX 音源时播放将优先走第三方音源。',
            ),
            value: config.enabled,
            onChanged: (value) async {
              await config.setEnabled(value);
              if (mounted) setState(() {});
            },
          ),
          const Divider(height: 24),
          for (var i = 0; i < config.services.length; i++)
            _buildServiceCard(config.services[i], i),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const ValueKey('soda-signer-add'),
            onPressed: _addService,
            icon: const Icon(Icons.add_rounded),
            label: const Text('添加自定义签名服务'),
          ),
        ],
      ),
    );
  }

  Widget _buildServiceCard(SodaSignerService service, int index) {
    final selected =
        widget.config.enabled && widget.config.activeIndex == index;
    final measuring = _measuring.contains(service.url);
    final latency = _latencies[service.url];
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        key: ValueKey('soda-signer-item-$index'),
        leading: Icon(
          selected ? Icons.radio_button_checked : Icons.radio_button_off,
          color: selected ? const Color(0xff00c4a7) : null,
        ),
        title: Text(service.displayName),
        subtitle: Text(
          [
            sodaSignerDisplayName(service.url),
            'Token：${maskSodaSignerToken(service.token)}',
            if (latency != null) '延迟：$latency',
          ].join(' · '),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: '测速',
              onPressed: measuring ? null : () => _measure(service),
              icon: measuring
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.speed_rounded, size: 20),
            ),
            if (!service.builtin)
              IconButton(
                tooltip: '删除',
                onPressed: () async {
                  await widget.config.remove(index);
                  if (mounted) setState(() {});
                },
                icon: const Icon(Icons.delete_outline_rounded, size: 20),
              ),
          ],
        ),
        onTap: () async {
          await widget.config.select(index);
          if (mounted) setState(() {});
        },
      ),
    );
  }
}

class _AddSignerDialog extends StatefulWidget {
  const _AddSignerDialog();

  @override
  State<_AddSignerDialog> createState() => _AddSignerDialogState();
}

class _AddSignerDialogState extends State<_AddSignerDialog> {
  final _urlController = TextEditingController();
  final _tokenController = TextEditingController();
  final _labelController = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _urlController.dispose();
    _tokenController.dispose();
    _labelController.dispose();
    super.dispose();
  }

  void _submit() {
    final err = validateSodaSignerUrl(_urlController.text);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.pop(context, (
      url: _urlController.text.trim(),
      token: _tokenController.text.trim(),
      label: _labelController.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('添加签名服务'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const ValueKey('soda-signer-url-input'),
            controller: _urlController,
            decoration: const InputDecoration(
              labelText: '签名服务地址（/sign）',
              hintText: 'https://your-signer.example.com/sign',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const ValueKey('soda-signer-token-input'),
            controller: _tokenController,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Bearer Token（可选）'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _labelController,
            decoration: const InputDecoration(labelText: '备注名称（可选）'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        key: const ValueKey('soda-signer-save'),
        onPressed: _submit,
        child: const Text('保存'),
      ),
    ],
  );
}

/// 汽水音乐 Cookie 导入登录对话框（用于二次验证兜底或已有客户端 Cookie 快速登录）。
class SodaCookieLoginDialog extends StatefulWidget {
  const SodaCookieLoginDialog({super.key, required this.login});
  final SodaCookieLogin login;

  @override
  State<SodaCookieLoginDialog> createState() => _SodaCookieLoginDialogState();
}

class _SodaCookieLoginDialogState extends State<SodaCookieLoginDialog> {
  final _controller = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await widget.login.loginWithCookie(_controller.text);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = failureText(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('汽水音乐 Cookie 登录'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '粘贴官方汽水音乐客户端或同域导出的 Cookie（需包含 sessionid 或 sid_tt），凭据仅保存在本机安全存储。',
            style: TextStyle(fontSize: 12, height: 1.5),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('soda-cookie-input'),
            controller: _controller,
            minLines: 3,
            maxLines: 5,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              hintText: 'sessionid=...; sid_tt=...; ttwid=...',
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _submitting ? null : () => Navigator.pop(context, false),
        child: const Text('取消'),
      ),
      FilledButton(
        key: const ValueKey('soda-cookie-submit'),
        onPressed: _submitting ? null : _submit,
        child: _submitting
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('验证并登录'),
      ),
    ],
  );
}
