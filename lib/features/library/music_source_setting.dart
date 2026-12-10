import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/music_source_controller.dart';
import '../../app/theme.dart';
import '../../core/models/music.dart';
import '../../core/models/music_platform.dart';
import '../../core/models/music_source.dart';
import '../../core/sources/lx_http.dart';
import '../../core/widgets/lan_companion_dialog.dart';
import '../../core/widgets/music_widgets.dart';

Future<String?> pickMusicSourceScript() async {
  final file = await openFile(
    acceptedTypeGroups: [
      const XTypeGroup(
        label: 'LX 音源脚本',
        extensions: ['js'],
        uniformTypeIdentifiers: ['public.javascript-source', 'public.text'],
        mimeTypes: ['application/javascript', 'text/javascript', 'text/plain'],
      ),
    ],
  );
  if (file == null) return null;
  if (await file.length() > SourceScript.maxBytes) {
    throw const MusicFailure('音源脚本不能超过 2 MB');
  }
  return utf8.decode(await file.readAsBytes());
}

final sourceFilePickerProvider = Provider<Future<String?> Function()>(
  (ref) => pickMusicSourceScript,
);

class MusicSourceSetting extends ConsumerWidget {
  const MusicSourceSetting({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(musicSourceChangesProvider);
    final controller = ref.watch(musicSourceControllerProvider);
    if (controller == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Material(
        color: context.musicColors.surface,
        borderRadius: BorderRadius.circular(18),
        child: Column(
          children: [
            SwitchListTile(
              key: const ValueKey('external-source-toggle'),
              secondary: Icon(
                Icons.graphic_eq_rounded,
                color: context.musicColors.accent,
              ),
              title: const Text('第三方播放音源'),
              subtitle: Text(_sourceSummary(controller)),
              value: controller.enabled,
              onChanged: controller.busy
                  ? null
                  : (value) =>
                        _run(context, () => controller.setEnabled(value)),
            ),
            ListTile(
              key: const ValueKey('external-source-manage'),
              title: const Text('音乐源管理'),
              subtitle: Text(
                [
                  controller.selected?.name ?? '尚未添加音源',
                  '${controller.entries.length} 个音源',
                ].where((v) => v.isNotEmpty).join(' · '),
              ),
              trailing: controller.busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.chevron_right),
              onTap: controller.busy
                  ? null
                  : () => Navigator.of(context).push<void>(
                      MaterialPageRoute(builder: (_) => const _SourceManager()),
                    ),
            ),
            if (controller.notice != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Text(controller.notice!),
              ),
          ],
        ),
      ),
    );
  }
}

String _sourceSummary(MusicSourceController controller) {
  final enabled = [
    for (final platform in MusicPlatform.values)
      if (controller.isEnabledFor(platform)) platform.label,
  ];
  if (enabled.isEmpty) return '当前使用官方播放音源';
  if (enabled.length == MusicPlatform.values.length) {
    return '全部平台均使用第三方音源，其他功能使用官方接口';
  }
  return '${enabled.join('、')}使用第三方音源，其余平台使用官方音源';
}

Future<void> _run(BuildContext context, Future<void> Function() action) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await action();
  } catch (error) {
    if (messenger.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(failureText(error))));
    }
  }
}

class _SourceManager extends ConsumerStatefulWidget {
  const _SourceManager();
  @override
  ConsumerState<_SourceManager> createState() => _SourceManagerState();
}

class _SourceManagerState extends ConsumerState<_SourceManager> {
  String? _error;

  Future<void> _act(Future<void> Function() action) async {
    setState(() => _error = null);
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _error = failureText(error));
    }
  }

  Future<void> _edit([MusicSourceEntry? entry]) => showDialog<void>(
    context: context,
    builder: (_) => _SourceEditor(entry: entry),
  );

  Future<void> _remove(MusicSourceEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除音源'),
        content: Text('确定删除“${entry.name}”？删除当前音源会暂停播放，队列和进度会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('source-delete-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _act(
        () => ref.read(musicSourceControllerProvider)!.remove(entry.id),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(musicSourceChangesProvider);
    final controller = ref.watch(musicSourceControllerProvider)!;
    return Scaffold(
      appBar: AppBar(title: const Text('音乐源管理')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final platform in MusicPlatform.values)
                  FilterChip(
                    key: ValueKey('source-platform-${platform.name}'),
                    selected: controller.isEnabledFor(platform),
                    label: Text(
                      '${platform.label}：${controller.isEnabledFor(platform) ? '第三方' : '官方'}',
                    ),
                    onSelected: controller.busy
                        ? null
                        : (value) => _act(
                            () =>
                                controller.setPlatformEnabled(platform, value),
                          ),
                  ),
              ],
            ),
          ),
          SwitchListTile(
            key: const ValueKey('source-auto-switch'),
            title: const Text('播放失败自动切换音源'),
            subtitle: const Text('当前音源不可用时，按列表顺序尝试其他音源；成功后全局切换，后续歌曲优先使用新音源。'),
            value: controller.autoSwitch,
            onChanged: controller.busy
                ? null
                : (value) => _act(() => controller.setAutoSwitch(value)),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Text('仅用于已开启平台的播放，登录与歌单仍使用官方接口。手动切换或更换当前脚本会暂停播放并保留进度。'),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                _error!,
                semanticsLabel: _error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (controller.entries.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('暂无音源，请先添加 LX 格式的 JS 音源。'),
            ),
          for (final entry in controller.entries)
            Card(
              child: Column(
                children: [
                  ListTile(
                    key: ValueKey('source-select-${entry.id}'),
                    leading: Icon(
                      entry.id == controller.selectedId
                          ? Icons.radio_button_checked
                          : Icons.radio_button_off,
                      color: context.musicColors.accent,
                    ),
                    title: Text(entry.name),
                    subtitle: Text(
                      [
                        if (entry.id == controller.selectedId) '当前使用',
                        entry.script.name,
                        entry.script.version,
                      ].where((s) => s.isNotEmpty).join(' · '),
                    ),
                    onTap: controller.busy
                        ? null
                        : () => _act(() => controller.select(entry.id)),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton.icon(
                        key: ValueKey('source-edit-${entry.id}'),
                        onPressed: controller.busy ? null : () => _edit(entry),
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('编辑'),
                      ),
                      TextButton.icon(
                        key: ValueKey('source-delete-${entry.id}'),
                        onPressed: controller.busy
                            ? null
                            : () => _remove(entry),
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('删除'),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                key: const ValueKey('source-lan-upload'),
                onPressed: controller.busy
                    ? null
                    : () => showLanSourceUploadDialog(context),
                icon: const Icon(Icons.qr_code_2_rounded),
                label: const Text('扫码上传音源'),
              ),
              OutlinedButton.icon(
                key: const ValueKey('source-add'),
                onPressed: controller.busy ? null : () => _edit(),
                icon: const Icon(Icons.add),
                label: const Text('添加音源'),
              ),
              if (controller.missingBundledCount > 0)
                OutlinedButton.icon(
                  key: const ValueKey('source-restore-bundled'),
                  onPressed: controller.busy
                      ? null
                      : () => _act(() async {
                          await controller.restoreBundledSources();
                        }),
                  icon: const Icon(Icons.restore_rounded),
                  label: Text('恢复内置音源（${controller.missingBundledCount}）'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SourceEditor extends ConsumerStatefulWidget {
  const _SourceEditor({this.entry});
  final MusicSourceEntry? entry;
  @override
  ConsumerState<_SourceEditor> createState() => _SourceEditorState();
}

class _SourceEditorState extends ConsumerState<_SourceEditor> {
  late final _name = TextEditingController(text: widget.entry?.name ?? '');
  final _url = TextEditingController();
  String? _code, _scriptName, _error;
  bool _working = false;
  final _cancel = CancelToken();

  @override
  void dispose() {
    _cancel.cancel();
    _name.dispose();
    _url.dispose();
    super.dispose();
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (_working) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _error = failureText(error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _import(Future<String?> Function() load) => _perform(() async {
    final code = await load();
    if (code == null || !mounted) return;
    final script = SourceScript(code);
    setState(() {
      _code = code;
      _scriptName = script.name;
      if (_name.text.trim().isEmpty) _name.text = script.name;
    });
  });

  Future<String> _download() async {
    final http = LxHttp();
    try {
      final response = await http.request(_url.text.trim(), {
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
    } finally {
      http.client.close(force: true);
    }
  }

  Future<void> _save() => _perform(() async {
    final controller = ref.read(musicSourceControllerProvider)!;
    final entry = widget.entry;
    if (entry == null) {
      if (_code == null) throw const MusicFailure('请先从文件或地址导入音源');
      await controller.add(_code!, name: _name.text);
    } else {
      await controller.update(entry.id, name: _name.text, code: _code);
    }
    if (mounted) Navigator.pop(context);
  });

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_working,
    child: AlertDialog(
      title: Text(widget.entry == null ? '添加音源' : '编辑音源'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_error != null)
                Semantics(
                  liveRegion: true,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                ),
              TextField(
                key: const ValueKey('source-name'),
                controller: _name,
                enabled: !_working,
                maxLength: 100,
                decoration: const InputDecoration(labelText: '音源名称'),
              ),
              if (_scriptName != null || widget.entry != null)
                Text('脚本：${_scriptName ?? widget.entry!.script.name}'),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const ValueKey('source-import-file'),
                onPressed: _working
                    ? null
                    : () => _import(ref.read(sourceFilePickerProvider)),
                icon: const Icon(Icons.upload_file_rounded),
                label: Text(widget.entry == null ? '从文件导入' : '从文件更换脚本'),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('source-import-url'),
                controller: _url,
                enabled: !_working,
                autocorrect: false,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: '音源下载地址',
                  hintText: 'https://…/source.js',
                  suffixIcon: IconButton(
                    key: const ValueKey('source-url-lan-input'),
                    tooltip: '手机扫码输入地址',
                    onPressed: _working
                        ? null
                        : () async {
                            final text = await showLanTextInputDialog(
                              context,
                              title: '扫码输入音源下载地址',
                              hint: '粘贴 https://…/source.js 下载地址',
                              initialText: _url.text,
                            );
                            if (text != null && mounted) {
                              _url.text = text.trim();
                            }
                          },
                    icon: const Icon(Icons.qr_code_2_rounded),
                  ),
                ),
              ),
              TextButton(
                onPressed: _working ? null : () => _import(_download),
                child: const Text('从地址导入'),
              ),
              if (_working) const Center(child: CircularProgressIndicator()),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _working ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('source-save'),
          onPressed: _working ? null : _save,
          child: const Text('保存'),
        ),
      ],
    ),
  );
}
