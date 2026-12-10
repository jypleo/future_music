import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/widgets/music_widgets.dart';
import '../features/discover/discover_screen.dart';
import '../features/discover/daily_screen.dart';
import '../features/search/search_screen.dart';
import '../features/search/search_user_screen.dart';
import '../core/models/music.dart';
import '../features/library/library_screen.dart';
import '../features/library/library_songs_screen.dart';
import '../features/library/update_setting.dart';
import '../features/playlist/playlist_screen.dart';
import '../features/now_playing/player_screen.dart';
import '../features/catalog/artist_screen.dart';
import '../features/catalog/album_screen.dart';
import '../features/charts/charts_screen.dart';
import '../features/radio/radio_screen.dart';
import 'theme.dart';
import 'adaptive_frame.dart';
import 'theme_controller.dart';
import 'tv_mode_controller.dart';
import 'tv_popup_focus.dart';
import 'providers.dart';
import 'content_scope.dart';
import 'platform_controller.dart';

final routerProvider = Provider<GoRouter>((ref) {
  ref.watch(currentPlatformProvider);
  final popupFocus = ref.read(tvPopupFocusProvider);
  final router = GoRouter(
    observers: [popupFocus.createObserver()],
    routes: [
      ShellRoute(
        observers: [popupFocus.createObserver()],
        builder: (_, state, child) => AutoUpdateGate(
          child: AdaptiveFrame(location: state.uri.path, child: child),
        ),
        routes: [
          StatefulShellRoute.indexedStack(
            builder: (_, _, shell) => MainShell(shell),
            branches: [
              StatefulShellBranch(
                observers: [popupFocus.createObserver()],
                routes: [
                  GoRoute(path: '/', builder: (_, _) => const DiscoverScreen()),
                ],
              ),
              StatefulShellBranch(
                observers: [popupFocus.createObserver()],
                routes: [
                  GoRoute(
                    path: '/search',
                    builder: (_, _) => const ContentWidth(
                      maxWidth: 1100,
                      child: SearchScreen(),
                    ),
                  ),
                ],
              ),
              StatefulShellBranch(
                observers: [popupFocus.createObserver()],
                routes: [
                  GoRoute(
                    path: '/radio',
                    builder: (_, _) =>
                        const ContentWidth(maxWidth: 760, child: RadioScreen()),
                  ),
                ],
              ),
              StatefulShellBranch(
                observers: [popupFocus.createObserver()],
                routes: [
                  GoRoute(
                    path: '/library',
                    builder: (_, _) => const ContentWidth(
                      maxWidth: 900,
                      child: LibraryScreen(),
                    ),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: '/charts',
            pageBuilder: (_, state) => MaterialPage<void>(
              key: state.pageKey,
              child: const ChartsScreen(),
            ),
          ),
          GoRoute(
            path: '/recent',
            pageBuilder: (_, state) => MaterialPage<void>(
              key: state.pageKey,
              child: const LibrarySongsScreen(recent: true),
            ),
          ),
          GoRoute(
            path: '/liked',
            pageBuilder: (_, state) => MaterialPage<void>(
              key: state.pageKey,
              child: const LibrarySongsScreen(),
            ),
          ),
          GoRoute(
            path: '/playlist/:id',
            pageBuilder: (_, state) => MaterialPage<void>(
              key: state.pageKey,
              child: ContentScope(
                id: state.pathParameters['id']!,
                child: PlaylistScreen(id: state.pathParameters['id']!),
              ),
            ),
          ),
          GoRoute(
            path: '/daily',
            pageBuilder: (_, state) => MaterialPage<void>(
              key: state.pageKey,
              child: const DailyScreen(),
            ),
          ),
          GoRoute(
            path: '/artist/:id',
            pageBuilder: (_, state) => MaterialPage<void>(
              key: state.pageKey,
              child: ContentScope(
                id: state.pathParameters['id']!,
                child: ArtistScreen(
                  key: ValueKey('artist-${state.pathParameters['id']}'),
                  id: state.pathParameters['id']!,
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/album/:id',
            pageBuilder: (_, state) => MaterialPage<void>(
              key: state.pageKey,
              child: ContentScope(
                id: state.pathParameters['id']!,
                child: AlbumScreen(id: state.pathParameters['id']!),
              ),
            ),
          ),
          GoRoute(
            path: '/user/:id',
            pageBuilder: (_, state) => MaterialPage<void>(
              key: state.pageKey,
              child: ContentScope(
                id: state.pathParameters['id']!,
                child: SearchUserScreen(
                  id: state.pathParameters['id']!,
                  profile: state.extra is Profile
                      ? state.extra as Profile
                      : null,
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/player',
            pageBuilder: (context, state) => MaterialPage<void>(
              key: state.pageKey,
              // iOS dialog routes disable the native interactive back gesture.
              fullscreenDialog:
                  Theme.of(context).platform != TargetPlatform.iOS,
              child: const PlayerScreen(),
            ),
          ),
        ],
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});

class MusicApp extends ConsumerStatefulWidget {
  const MusicApp({super.key, this.startupNotice});
  final String? startupNotice;
  @override
  ConsumerState<MusicApp> createState() => _MusicAppState();
}

class _MusicAppState extends ConsumerState<MusicApp>
    with WidgetsBindingObserver {
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.startupNotice != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _messengerKey.currentState?.showSnackBar(
          SnackBar(content: Text(widget.startupNotice!)),
        );
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      unawaited(ref.read(playerProvider).checkpoint());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tvMode = ref.watch(isTvModeProvider);
    return MaterialApp.router(
      title: 'FutureMusic',
      scrollBehavior: const MusicScrollBehavior(),
      debugShowCheckedModeBanner: false,
      shortcuts: <ShortcutActivator, Intent>{
        ...WidgetsApp.defaultShortcuts,
        // 映射 Android TV 遥控器 OK / 确认键为标准激活操作。
        const SingleActivator(LogicalKeyboardKey.select):
            const ActivateIntent(),
      },
      theme: musicTheme(brightness: Brightness.light, tvMode: tvMode),
      darkTheme: musicTheme(tvMode: tvMode),
      themeMode: ref.watch(themeChoiceProvider).mode,
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value:
            (Theme.of(context).brightness == Brightness.light
                    ? SystemUiOverlayStyle.dark
                    : SystemUiOverlayStyle.light)
                .copyWith(
                  statusBarColor: Colors.transparent,
                  systemNavigationBarColor: context.musicColors.background,
                ),
        child: Stack(
          children: [
            child!,
            if (ref.watch(platformBusyProvider).value == true) ...[
              const ModalBarrier(dismissible: false, color: Color(0x66000000)),
              const Center(child: CircularProgressIndicator()),
            ],
          ],
        ),
      ),
      scaffoldMessengerKey: _messengerKey,
      routerConfig: ref.watch(routerProvider),
    );
  }
}

class MainShell extends ConsumerWidget {
  const MainShell(this.shell, {super.key});
  final StatefulNavigationShell shell;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    body: AuroraBackground(child: shell),
    bottomNavigationBar:
        ref.watch(isTvModeProvider) ||
            MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint
        ? null
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (MediaQuery.viewInsetsOf(context).bottom == 0)
                const MiniPlayer(),
              NavigationBar(
                selectedIndex: shell.currentIndex,
                onDestinationSelected: (i) => shell.goBranch(i),
                destinations: [
                  const NavigationDestination(
                    icon: Icon(Icons.explore_outlined),
                    selectedIcon: Icon(Icons.explore_rounded),
                    label: '发现',
                  ),
                  const NavigationDestination(
                    icon: Icon(Icons.search_rounded),
                    label: '搜索',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.sensors_rounded),
                    label: ref.watch(currentPlatformProvider).radioLabel,
                  ),
                  const NavigationDestination(
                    icon: Icon(Icons.library_music_outlined),
                    selectedIcon: Icon(Icons.library_music_rounded),
                    label: '我的',
                  ),
                ],
              ),
            ],
          ),
  );
}
