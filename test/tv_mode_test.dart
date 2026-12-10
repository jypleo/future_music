import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/tv_mode_controller.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/network/lan_companion_server.dart';
import 'package:mygo_music_mobile/core/storage/tv_mode_preferences.dart';
import 'package:mygo_music_mobile/core/widgets/lan_companion_dialog.dart';
import 'package:mygo_music_mobile/core/widgets/music_widgets.dart';

import 'back_navigation_test.dart' show startApp;

class _FakeLanCompanionServer extends LanCompanionServer {
  _FakeLanCompanionServer({
    required super.mode,
    required super.title,
    super.hint,
    super.initialText,
    super.onTextSubmitted,
    super.onSourceSubmitted,
  });

  bool closed = false;

  @override
  int get port => 54321;

  @override
  String get token => 'fake-token';

  @override
  List<String> get addresses => const ['192.168.1.88'];

  @override
  bool get isRunning => !closed;

  @override
  Future<List<String>> start() async => addresses;

  @override
  Future<void> close({bool force = false}) async {
    closed = true;
  }
}

class _MemoryTvModeStore implements TvModePreferenceStore {
  _MemoryTvModeStore(this.choice);
  @override
  TvModeChoice choice;

  @override
  Future<void> save(TvModeChoice value) async {
    choice = value;
  }
}

void main() {
  // TV 模式自动识别与手动覆盖设置必须按 auto/enabled/disabled 正确生效并持久化。
  test(
    'tv mode controller resolves auto detection and manual overrides',
    () async {
      final store = _MemoryTvModeStore(TvModeChoice.auto);
      final container = ProviderContainer(
        overrides: [
          tvDeviceDetectedProvider.overrideWithValue(true),
          tvModeStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(isTvModeProvider), isTrue);

      await container
          .read(tvModeChoiceProvider.notifier)
          .select(TvModeChoice.disabled);
      expect(container.read(isTvModeProvider), isFalse);
      expect(store.choice, TvModeChoice.disabled);

      await container
          .read(tvModeChoiceProvider.notifier)
          .select(TvModeChoice.enabled);
      expect(container.read(isTvModeProvider), isTrue);
      expect(store.choice, TvModeChoice.enabled);
    },
  );

  // TV 模式下即使在 720p 低逻辑宽度屏幕也强制使用侧栏布局，方向键留给焦点导航而不快进，媒体键正常控播。
  testWidgets(
    'tv mode forces sidebar layout, keeps dpad arrows for focus, and handles media keys',
    (tester) async {
      final app = await startApp(tester);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(640, 360);
      await tester.pumpAndSettle();

      // 标准模式下 640dp 使用底部导航栏
      expect(find.byKey(const ValueKey('desktop-sidebar')), findsNothing);
      expect(find.byType(NavigationBar), findsOneWidget);

      // 切换到 TV 模式后，即使 640dp 也使用侧栏 + 底部播放条
      await app.container
          .read(tvModeChoiceProvider.notifier)
          .select(TvModeChoice.enabled);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('desktop-sidebar')), findsOneWidget);
      expect(find.byKey(const ValueKey('desktop-transport')), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);

      // 遥控器左右方向键不得被全局截获为 seek 5s
      final beforePos = app.player.state.position;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(app.player.state.position, beforePos);

      // 遥控器硬件媒体键可直接控制播放/暂停与切歌
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
      await tester.pumpAndSettle();
      expect(app.engine.playing, isFalse);

      await tester.sendKeyEvent(LogicalKeyboardKey.mediaTrackNext);
      await tester.pumpAndSettle();
      expect(app.player.state.song?.id, '2');
    },
  );

  // 搜索页打开扫码输入弹窗后，手机提交的关键词应自动关闭弹窗并返回内容。
  testWidgets('lan qr text dialog shows qr code and pops with submitted text', (
    tester,
  ) async {
    _FakeLanCompanionServer? activeServer;
    String? result;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          lanServerFactoryProvider.overrideWithValue(({
            required mode,
            required title,
            hint = '',
            initialText = '',
            onTextSubmitted,
            onSourceSubmitted,
          }) {
            return activeServer = _FakeLanCompanionServer(
              mode: mode,
              title: title,
              hint: hint,
              initialText: initialText,
              onTextSubmitted: onTextSubmitted,
              onSourceSubmitted: onSourceSubmitted,
            );
          }),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                key: const ValueKey('open-qr'),
                onPressed: () async {
                  result = await showLanTextInputDialog(
                    context,
                    title: '手机扫码输入搜索词',
                  );
                },
                child: const Text('打开扫码'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('open-qr')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('lan-companion-qr')), findsOneWidget);
    expect(
      find.text('http://192.168.1.88:54321/?t=fake-token'),
      findsOneWidget,
    );
    expect(activeServer, isNotNull);

    await activeServer!.onTextSubmitted!('陈奕迅 富士山下');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('lan-companion-dialog')), findsNothing);
    expect(result, '陈奕迅 富士山下');
    expect(activeServer!.closed, isTrue);
  });

  // TV 模式下遥控器焦点可在左侧导航栏、中间页面与底部播放器之间跨区自由切换，不会被锁死在页面内。
  testWidgets(
    'tv mode focus navigates across sidebar, content page, and bottom transport',
    (tester) async {
      final app = await startApp(tester);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 720);
      await app.container
          .read(tvModeChoiceProvider.notifier)
          .select(TvModeChoice.enabled);
      await tester.pumpAndSettle();

      // 从左侧 Tab 0 按右键进入中间内容区
      final nav0 = find.byKey(const ValueKey('tv-nav-0'));
      expect(nav0, findsOneWidget);
      tester
          .widget<InkWell>(
            find.descendant(of: nav0, matching: find.byType(InkWell)),
          )
          .focusNode!
          .requestFocus();
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'tv-sidebar-tab-0',
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        isNot('tv-sidebar-tab-0'),
      );

      // 在中间内容区持续按左键，到达最左边界时自动逃逸回左侧导航栏
      for (
        var i = 0;
        i < 4 &&
            FocusManager.instance.primaryFocus?.debugLabel !=
                'tv-sidebar-tab-0';
        i++
      ) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
      }
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'tv-sidebar-tab-0',
      );

      // 再按右键进内容区，按返回键也能一键拉回左侧导航栏
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'tv-sidebar-tab-0',
      );

      // 在左侧导航栏最后一个 Tab 按下键，跳到底部播放器
      final nav3 = find.byKey(const ValueKey('tv-nav-3'));
      tester
          .widget<InkWell>(
            find.descendant(of: nav3, matching: find.byType(InkWell)),
          )
          .focusNode!
          .requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();

      final transportElement = tester.element(
        find.byKey(const ValueKey('desktop-transport')),
      );
      expect(FocusScope.of(transportElement).hasFocus, isTrue);

      // 在底部播放器按上键，返回中间内容区
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(FocusScope.of(transportElement).hasFocus, isFalse);
    },
  );

  // TV 模式下歌单歌曲行获得遥控器焦点时，应展示明显的亮青色边框与高亮背景。
  testWidgets(
    'song tile highlights with visible border when focused in tv mode',
    (tester) async {
      final app = await startApp(tester);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 720);
      await app.container
          .read(tvModeChoiceProvider.notifier)
          .select(TvModeChoice.enabled);
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: app.container,
          child: MaterialApp(
            home: Scaffold(
              body: SongTile(
                const Song(
                  id: 'tv-song-1',
                  name: '测试歌曲',
                  artist: '测试歌手',
                  album: '测试专辑',
                  duration: Duration(minutes: 3),
                ),
                number: 1,
                onTap: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();

      final container = tester.widget<AnimatedContainer>(
        find.descendant(
          of: find.byType(SongTile),
          matching: find.byType(AnimatedContainer),
        ),
      );
      final decoration = container.decoration as BoxDecoration;
      expect(decoration.color, isNotNull);
      expect((decoration.border as Border).top.width, 2.5);
    },
  );

  // TV 模式下弹出底部弹窗（即使未显式写 autofocus）也必须自动将焦点移入弹窗，并允许遥控器上下切换与确认选择。
  testWidgets(
    'tv mode auto-focuses modal bottom sheet and allows dpad selection',
    (tester) async {
      final app = await startApp(tester);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 720);
      await app.container
          .read(tvModeChoiceProvider.notifier)
          .select(TvModeChoice.enabled);
      await tester.pumpAndSettle();

      // 弹出一个模拟登录方式选择的底部弹窗（刻意不写 autofocus，验证全局自动聚焦）
      String? chosen;
      final hostContext = tester.element(
        find.byKey(const ValueKey('desktop-sidebar')),
      );
      final future = showModalBottomSheet<String>(
        context: hostContext,
        builder: (context) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const ValueKey('sheet-opt-1'),
              title: const Text('QQ 扫码登录'),
              onTap: () => Navigator.pop(context, 'qq'),
            ),
            ListTile(
              key: const ValueKey('sheet-opt-2'),
              title: const Text('微信扫码登录'),
              onTap: () => Navigator.pop(context, 'wechat'),
            ),
          ],
        ),
      ).then((v) => chosen = v);

      await tester.pumpAndSettle();

      // 焦点应自动落到弹窗内的第一项，按下方向键移到第二项，按 OK 确认选择
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();

      await future;
      expect(chosen, 'wechat');
    },
  );
}
