import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/network/netease_repository.dart';
import '../../core/network/soda/soda_login.dart';
import '../../core/network/soda/soda_second_verify.dart';
import '../../core/models/music_platform.dart';
import '../../core/widgets/music_widgets.dart';
import 'library_providers.dart';
import 'theme_setting.dart';
import 'tv_mode_setting.dart';
import 'platform_setting.dart';
import 'music_source_setting.dart';
import 'soda_signer_setting.dart';
import 'update_setting.dart';
import 'qq_app_launcher.dart';
import '../playlist/playlist_actions.dart';

enum _PlaylistGroup { created, collected }

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});
  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  _PlaylistGroup _group = _PlaylistGroup.created;
  bool _loggingIn = false;

  Future<void> _login() async {
    if (_loggingIn) return;
    setState(() => _loggingIn = true);
    final repo = ref.read(platformRepositoryProvider);
    try {
      QqLoginMethod? method;
      if (repo is QqLoginMethods) {
        method = await showModalBottomSheet<QqLoginMethod>(
          context: context,
          useSafeArea: true,
          isScrollControlled: true,
          builder: (context) => SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const ListTile(
                    title: Text(
                      '登录 QQ 音乐',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  for (final kind in QqLoginMethod.values)
                    ListTile(
                      key: ValueKey('qq-login-${kind.name}'),
                      autofocus: kind == QqLoginMethod.values.first,
                      leading: Icon(
                        kind == QqLoginMethod.app
                            ? Icons.open_in_new_rounded
                            : Icons.qr_code_rounded,
                      ),
                      title: Text(kind.label),
                      subtitle: Text(switch (kind) {
                        QqLoginMethod.qq => '使用 QQ 扫描二维码',
                        QqLoginMethod.wechat => '使用微信扫码，需要另一设备展示二维码',
                        QqLoginMethod.app => '使用 QQ 音乐 App 当前的 QQ 或微信账号',
                      }),
                      onTap: () => Navigator.pop(context, kind),
                    ),
                ],
              ),
            ),
          ),
        );
        if (method == null ||
            !mounted ||
            !identical(ref.read(platformRepositoryProvider), repo)) {
          return;
        }
      }
      final qr = method == null
          ? await repo.createLoginQr()
          : await (repo as QqLoginMethods).createQqLoginQr(method);
      if (!mounted || !identical(ref.read(platformRepositoryProvider), repo)) {
        repo.cancelLogin();
        return;
      }
      final accepted = await showDialog<bool>(
        context: context,
        builder: (_) => _QrLoginDialog(
          repository: repo,
          qr: qr,
          method: method,
          launch: ref.read(qqAppLauncherProvider),
        ),
      );
      if (accepted == true && mounted) {
        ref.invalidate(accountProvider);
        ref.invalidate(userPlaylistsProvider);
        ref.invalidate(likedSongsProvider);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('${repo.platform.label}账号已登录')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(failureText(error))));
      }
    } finally {
      if (mounted) setState(() => _loggingIn = false);
    }
  }

  Future<void> _phoneLogin() async {
    if (_loggingIn) return;
    setState(() => _loggingIn = true);
    final repo = ref.read(neteaseProvider);
    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (_) => _PhoneLoginDialog(repository: repo),
      );
      if (accepted == true && mounted) {
        ref.invalidate(accountProvider);
        ref.invalidate(userPlaylistsProvider);
        ref.invalidate(likedSongsProvider);
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('网易云账号已登录')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(failureText(error))));
      }
    } finally {
      if (mounted) setState(() => _loggingIn = false);
    }
  }

  Future<void> _cookieLogin() async {
    if (_loggingIn) return;
    final repo = ref.read(platformRepositoryProvider);
    if (repo is! SodaCookieLogin) return;
    setState(() => _loggingIn = true);
    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (_) => SodaCookieLoginDialog(login: repo as SodaCookieLogin),
      );
      if (accepted == true && mounted) {
        ref.invalidate(accountProvider);
        ref.invalidate(userPlaylistsProvider);
        ref.invalidate(likedSongsProvider);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('${repo.platform.label}账号已登录')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(failureText(error))));
      }
    } finally {
      if (mounted) setState(() => _loggingIn = false);
    }
  }

  Future<void> _logout() async {
    try {
      await ref.read(playerProvider).stop();
      await ref.read(platformRepositoryProvider).logout();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(failureText(error))));
      }
    } finally {
      if (mounted) {
        ref.invalidate(accountProvider);
        ref.invalidate(userPlaylistsProvider);
        ref.invalidate(likedSongsProvider);
      }
    }
  }

  Future<void> _refresh() async {
    ref.invalidate(accountProvider);
    ref.invalidate(userPlaylistsProvider);
    ref.invalidate(likedSongsProvider);
    try {
      await Future.wait([
        ref.read(userPlaylistsProvider.future),
        ref.read(likedSongsProvider.future),
      ]);
    } catch (_) {
      // Each section presents its own retry action.
    }
  }

  @override
  Widget build(BuildContext context) {
    final platform = ref.watch(currentPlatformProvider);
    final account = ref.watch(accountProvider);
    final playlists = ref.watch(userPlaylistsProvider);
    final likes = ref.watch(likedSongsProvider);
    final recent = ref.watch(recentPlaysProvider).value;
    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(24, 24, 24, 24),
                child: Text(
                  '我的音乐',
                  style: TextStyle(fontSize: 28, fontWeight: FontWeight.w600),
                ),
              ),
            ),
            const SliverToBoxAdapter(child: PlatformSetting()),
            const SliverToBoxAdapter(child: MusicSourceSetting()),
            const SliverToBoxAdapter(child: SodaSignerSetting()),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Material(
                  color: context.musicColors.surface,
                  borderRadius: BorderRadius.circular(18),
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: account.when(
                      skipLoadingOnReload: false,
                      skipLoadingOnRefresh: false,
                      loading: () => const ListTile(
                        leading: CircleAvatar(child: Icon(Icons.music_note)),
                        title: Text('读取账号状态…'),
                      ),
                      error: (e, _) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const CircleAvatar(
                              child: Icon(Icons.person_outline),
                            ),
                            title: Text('${platform.label}账号'),
                            subtitle: Text(failureText(e)),
                          ),
                          Wrap(
                            spacing: 8,
                            children: [
                              TextButton(
                                onPressed: () =>
                                    ref.invalidate(accountProvider),
                                child: const Text('重试'),
                              ),
                              TextButton(
                                onPressed: _loggingIn ? null : _login,
                                child: const Text('重新登录'),
                              ),
                              if (platform.supportsPhoneLogin)
                                TextButton(
                                  onPressed: _loggingIn ? null : _phoneLogin,
                                  child: const Text('手机号登录'),
                                ),
                              if (platform.isSoda &&
                                  ref.watch(platformRepositoryProvider)
                                      is SodaCookieLogin)
                                TextButton(
                                  onPressed: _loggingIn ? null : _cookieLogin,
                                  child: const Text('Cookie 登录'),
                                ),
                              TextButton(
                                onPressed: _logout,
                                child: const Text('退出登录'),
                              ),
                            ],
                          ),
                        ],
                      ),
                      data: (profile) => profile == null
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: CircleAvatar(
                                    backgroundColor:
                                        context.musicColors.elevated,
                                    child: Icon(
                                      Icons.person_outline,
                                      color: context.musicColors.accent,
                                    ),
                                  ),
                                  title: Text(platform.loginTitle),
                                  subtitle: Text(
                                    '登录以查看喜欢的音乐与个人歌单',
                                    style: TextStyle(
                                      color: context.musicColors.muted,
                                    ),
                                  ),
                                  trailing: const Icon(Icons.chevron_right),
                                  onTap: _loggingIn ? null : _login,
                                ),
                                if (platform.supportsPhoneLogin)
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton.icon(
                                      onPressed: _loggingIn
                                          ? null
                                          : _phoneLogin,
                                      icon: const Icon(Icons.sms_outlined),
                                      label: const Text('手机号验证码登录'),
                                    ),
                                  ),
                                if (platform.isSoda &&
                                    ref.watch(platformRepositoryProvider)
                                        is SodaCookieLogin)
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton.icon(
                                      key: const ValueKey('soda-cookie-login'),
                                      onPressed: _loggingIn
                                          ? null
                                          : _cookieLogin,
                                      icon: const Icon(Icons.key_outlined),
                                      label: const Text('Cookie 导入登录'),
                                    ),
                                  ),
                              ],
                            )
                          : ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: profile.artwork == null
                                  ? CircleAvatar(
                                      backgroundColor:
                                          context.musicColors.elevated,
                                      child: Icon(
                                        Icons.person_outline,
                                        color: context.musicColors.accent,
                                      ),
                                    )
                                  : Cover(
                                      profile.artwork,
                                      size: 48,
                                      radius: 24,
                                    ),
                              title: Text(profile.name),
                              subtitle: Text(
                                '个人音乐库 · 已连接',
                                style: TextStyle(
                                  color: context.musicColors.muted,
                                ),
                              ),
                              trailing: IconButton(
                                tooltip: '退出登录',
                                onPressed: _logout,
                                icon: const Icon(Icons.logout_rounded),
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _shortcut(
                          key: const ValueKey('library-liked'),
                          icon: Icons.favorite_rounded,
                          title: '喜欢的音乐',
                          subtitle: account.isLoading
                              ? '正在读取账号'
                              : account.value == null
                              ? '登录后同步'
                              : likes.hasError
                              ? '暂时无法同步'
                              : likes.isLoading
                              ? '正在同步'
                              : '${likes.value?.length ?? 0} 首',
                          onTap: () => account.hasValue && account.value == null
                              ? _login()
                              : context.push('/liked'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _shortcut(
                          key: const ValueKey('library-recent'),
                          icon: Icons.history_rounded,
                          title: '最近播放',
                          subtitle: '${recent?.entries.length ?? 0} 首 · 仅本机',
                          onTap: () => context.push('/recent'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(20, 12, 20, 12),
                child: ThemeSetting(),
              ),
            ),
            ...account.when(
              skipLoadingOnReload: false,
              skipLoadingOnRefresh: false,
              loading: () => [],
              error: (_, _) => [],
              data: (profile) => profile == null
                  ? [
                      const SliverToBoxAdapter(
                        child: PageMessage(
                          '登录后查看创建和收藏的歌单；最近播放无需登录',
                          icon: Icons.library_music_outlined,
                        ),
                      ),
                    ]
                  : playlists.when(
                      skipLoadingOnReload: false,
                      skipLoadingOnRefresh: false,
                      loading: () => [
                        const SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.all(32),
                            child: Center(child: CircularProgressIndicator()),
                          ),
                        ),
                      ],
                      error: (error, _) => [
                        SliverToBoxAdapter(
                          child: PageMessage(
                            failureText(error),
                            retry: () => ref.invalidate(userPlaylistsProvider),
                          ),
                        ),
                      ],
                      data: (items) => _playlistSections(
                        LibraryPlaylists(items, profile.id),
                      ),
                    ),
            ),
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 0),
                child: TvModeSetting(),
              ),
            ),
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.only(top: 12),
                child: UpdateSetting(),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 16)),
          ],
        ),
      ),
    );
  }

  Widget _shortcut({
    required Key key,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) => Material(
    key: key,
    color: context.musicColors.surface,
    borderRadius: BorderRadius.circular(16),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: context.musicColors.accent),
            const SizedBox(height: 14),
            Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(
              subtitle,
              style: TextStyle(color: context.musicColors.muted, fontSize: 12),
            ),
          ],
        ),
      ),
    ),
  );

  List<Widget> _playlistSections(LibraryPlaylists library) {
    final items = _group == _PlaylistGroup.created
        ? library.created
        : library.collected;
    return [
      if (_group == _PlaylistGroup.created)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: OutlinedButton.icon(
              key: const ValueKey('library-create-playlist'),
              icon: const Icon(Icons.add_rounded),
              label: const Text('新建歌单'),
              onPressed: () async {
                final playlist = await showPlaylistNameDialog(context);
                if (playlist != null && mounted) {
                  context.push('/playlist/${playlist.id}');
                }
              },
            ),
          ),
        ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
          child: SegmentedButton<_PlaylistGroup>(
            segments: [
              ButtonSegment(
                value: _PlaylistGroup.created,
                label: Text('创建歌单 ${library.created.length}'),
              ),
              ButtonSegment(
                value: _PlaylistGroup.collected,
                label: Text('收藏歌单 ${library.collected.length}'),
              ),
            ],
            selected: {_group},
            showSelectedIcon: false,
            onSelectionChanged: (selection) =>
                setState(() => _group = selection.single),
          ),
        ),
      ),
      if (items.isEmpty)
        SliverToBoxAdapter(
          child: PageMessage(
            _group == _PlaylistGroup.created ? '还没有创建歌单' : '还没有收藏歌单',
            icon: Icons.queue_music_rounded,
          ),
        ),
      SliverList.builder(
        itemCount: items.length,
        itemBuilder: (context, index) {
          final item = items[index];
          return ListTile(
            key: ValueKey('library-playlist-${item.id}'),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 5,
            ),
            leading: Cover(item.artwork, size: 56),
            title: Text(
              item.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '${item.count} 首 · ${item.creator}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: context.musicColors.muted, fontSize: 12),
            ),
            trailing: PlaylistActionsButton(item),
            onTap: () => context.push('/playlist/${item.id}'),
          );
        },
      ),
    ];
  }
}

class _QrLoginDialog extends StatefulWidget {
  const _QrLoginDialog({
    required this.repository,
    required this.qr,
    this.method,
    required this.launch,
  });
  final QqLoginMethod? method;
  final QqAppLauncher launch;
  final PlatformRepository repository;
  final LoginQr qr;
  @override
  State<_QrLoginDialog> createState() => _QrLoginDialogState();
}

class _QrLoginDialogState extends State<_QrLoginDialog> {
  int _status = 801;
  String? _error;
  String? _appNotice;
  bool _busy = false;
  bool _accepted = false;
  bool _opening = false;
  int _pollGeneration = 0;
  Uri? _secondVerifyUrl;
  Uri? _openedSecondVerifyUrl;
  late LoginQr _qr;

  Future<void> _refresh() async {
    if (_busy) return;
    ++_pollGeneration;
    widget.repository.cancelLogin();
    setState(() {
      _busy = true;
      _error = null;
      _appNotice = null;
      _secondVerifyUrl = null;
      _openedSecondVerifyUrl = null;
    });
    try {
      final qr = widget.method == null
          ? await widget.repository.createLoginQr()
          : await (widget.repository as QqLoginMethods).createQqLoginQr(
              widget.method!,
            );
      if (!mounted) {
        widget.repository.cancelLogin();
        return;
      }
      setState(() {
        _qr = qr;
        _status = 801;
        _busy = false;
      });
      unawaited(_poll());
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = failureText(error);
          _busy = false;
        });
      }
    }
  }

  Future<void> _openApp() async {
    if (_opening || _busy || _status == 800 || _error != null) return;
    final uri = _qr.externalAppUrl;
    if (uri == null) return;
    setState(() {
      _opening = true;
      _appNotice = null;
    });
    final opened = await widget.launch(uri);
    if (!mounted) return;
    setState(() {
      _opening = false;
      _appNotice = opened ? null : '无法打开 QQ 音乐，请确认已安装，也可使用另一台设备扫码';
    });
  }

  Future<void> _openSecondVerify(Uri url) async {
    final opened = await openSodaSecondVerifyPage(url);
    if (!mounted || opened) return;
    setState(() {
      _appNotice = '未能自动打开安全验证窗口，请点击下方按钮手动打开或改用 Cookie 登录';
    });
  }

  @override
  void dispose() {
    ++_pollGeneration;
    if (!_accepted) widget.repository.cancelLogin();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _qr = widget.qr;
    WidgetsBinding.instance.addPostFrameCallback((_) => _poll());
  }

  Future<void> _poll() async {
    final generation = ++_pollGeneration;
    while (mounted && generation == _pollGeneration && _status != 803) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted || generation != _pollGeneration) return;
      try {
        final result = await widget.repository.pollLoginQr(_qr.key);
        if (!mounted || generation != _pollGeneration) return;
        final verifyUrl = widget.repository is SodaSecondVerifyProvider
            ? (widget.repository as SodaSecondVerifyProvider)
                  .pendingSecondVerifyUrl(_qr.key)
            : null;
        setState(() {
          _status = result;
          _error = null;
          _secondVerifyUrl = verifyUrl;
        });
        if (verifyUrl != null && _openedSecondVerifyUrl != verifyUrl) {
          _openedSecondVerifyUrl = verifyUrl;
          unawaited(_openSecondVerify(verifyUrl));
        }
        if (result == 800) return;
        if (result == 803) {
          _accepted = true;
          Navigator.of(context).pop(true);
          return;
        }
      } catch (error) {
        if (mounted && generation == _pollGeneration) {
          setState(() => _error = failureText(error));
        }
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.method?.label ?? '扫码登录'),
        if (_appNotice != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Semantics(
              liveRegion: true,
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _appNotice!,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.normal,
                    color: Theme.of(context).colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
    content: SizedBox(
      width: 280,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_qr.instruction, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            Container(
              width: 220,
              height: 220,
              padding: const EdgeInsets.all(12),
              color: Colors.white,
              child: _busy
                  ? const Center(child: CircularProgressIndicator())
                  : _qr.image != null
                  ? Image.memory(
                      _qr.image!,
                      gaplessPlayback: true,
                      excludeFromSemantics: true,
                      errorBuilder: (_, _, _) => const Center(
                        child: Text(
                          '二维码加载失败，请刷新',
                          style: TextStyle(color: Colors.black),
                        ),
                      ),
                    )
                  : QrImageView(data: _qr.url!, size: 196),
            ),
            const SizedBox(height: 12),
            if (widget.method == QqLoginMethod.wechat)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text(
                  '微信登录码需在另一台设备上展示后扫码。同机可选择“QQ 音乐 App 授权”，使用 QQ 音乐中已登录的微信账号。',
                ),
              ),
            if (_secondVerifyUrl != null) ...[
              FilledButton.icon(
                key: const ValueKey('soda-open-second-verify'),
                onPressed: _busy
                    ? null
                    : () => _openSecondVerify(_secondVerifyUrl!),
                icon: const Icon(Icons.verified_user_outlined),
                label: const Text('打开安全验证窗口'),
              ),
              const Padding(
                padding: EdgeInsets.only(top: 8, bottom: 12),
                child: Text(
                  '已触发汽水二次验证，请在弹出的验证页人工完成核验后返回本窗口',
                  textAlign: TextAlign.center,
                ),
              ),
            ],
            if (_qr.externalAppUrl != null) ...[
              FilledButton.icon(
                key: const ValueKey('open-qq-music'),
                onPressed: _busy || _opening || _status == 800 || _error != null
                    ? null
                    : _openApp,
                icon: const Icon(Icons.open_in_new),
                label: const Text('打开 QQ 音乐授权'),
              ),
              const Padding(
                padding: EdgeInsets.only(top: 8, bottom: 12),
                child: Text('确认授权后返回本应用完成登录'),
              ),
            ],
            Text(
              _error ??
                  switch (_status) {
                    800 => '二维码已过期或授权已取消',
                    802 => '已扫码，请在手机上确认',
                    _ => '等待扫码…',
                  },
              style: TextStyle(color: context.musicColors.muted),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        key: const ValueKey('refresh-login-qr'),
        onPressed: _busy ? null : _refresh,
        child: const Text('刷新二维码'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('取消'),
      ),
    ],
  );
}

class _PhoneLoginDialog extends StatefulWidget {
  const _PhoneLoginDialog({required this.repository});
  final NeteaseRepository repository;

  @override
  State<_PhoneLoginDialog> createState() => _PhoneLoginDialogState();
}

class _PhoneLoginDialogState extends State<_PhoneLoginDialog> {
  final _phone = TextEditingController();
  final _captcha = TextEditingController();
  Timer? _timer;
  String? _error;
  int _remaining = 0;
  bool _sending = false;
  bool _loggingIn = false;

  @override
  void dispose() {
    _timer?.cancel();
    _phone.dispose();
    _captcha.dispose();
    super.dispose();
  }

  Future<void> _sendCode() async {
    if (_sending || _remaining > 0) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.repository.sendSmsCode(_phone.text);
      if (!mounted) return;
      _timer?.cancel();
      setState(() => _remaining = 60);
      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        if (_remaining <= 1) {
          timer.cancel();
          setState(() => _remaining = 0);
        } else {
          setState(() => _remaining--);
        }
      });
    } catch (error) {
      if (mounted) setState(() => _error = failureText(error));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _submit() async {
    if (_loggingIn) return;
    setState(() {
      _loggingIn = true;
      _error = null;
    });
    try {
      await widget.repository.loginWithSms(_phone.text, _captcha.text);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() => _error = failureText(error));
    } finally {
      if (mounted) setState(() => _loggingIn = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('手机号登录'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _phone,
            autofocus: true,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(
              labelText: '手机号',
              prefixText: '+86 ',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _captcha,
            keyboardType: TextInputType.number,
            maxLength: 8,
            decoration: InputDecoration(
              labelText: '短信验证码',
              counterText: '',
              suffixIcon: TextButton(
                onPressed: _sending || _remaining > 0 ? null : _sendCode,
                child: Text(
                  _remaining > 0
                      ? '${_remaining}s 后重发'
                      : _sending
                      ? '发送中…'
                      : '获取验证码',
                ),
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _loggingIn ? null : () => Navigator.pop(context, false),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: _loggingIn ? null : _submit,
        child: Text(_loggingIn ? '登录中…' : '登录'),
      ),
    ],
  );
}
