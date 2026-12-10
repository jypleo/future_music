import 'package:flutter/material.dart';

import 'theme.dart';

/// Owns local initialization once; no network result or artificial timer holds the splash open.
class StartupApp extends StatefulWidget {
  const StartupApp({super.key, required this.initialize, this.onVisualReady});
  final Future<Widget> Function() initialize;
  final VoidCallback? onVisualReady;
  @override
  State<StartupApp> createState() => _StartupAppState();
}

class _StartupAppState extends State<StartupApp> {
  late Future<Widget> _ready;
  bool _preparingImages = false;
  @override
  void initState() {
    super.initState();
    _ready = Future<Widget>.sync(widget.initialize);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_preparingImages || widget.onVisualReady == null) return;
    _preparingImages = true;
    Future.wait([
      precacheImage(const AssetImage('assets/branding/mark.png'), context),
      precacheImage(const AssetImage('assets/branding/wordmark.png'), context),
    ]).whenComplete(() => widget.onVisualReady?.call());
  }

  void _retry() => setState(() {
    _ready = Future<Widget>.sync(widget.initialize);
  });

  @override
  Widget build(BuildContext context) => FutureBuilder<Widget>(
    future: _ready,
    builder: (context, state) {
      final done = state.connectionState == ConnectionState.done;
      if (done && state.hasData) return state.requireData;
      return MaterialApp(
        title: 'FutureMusic',
        debugShowCheckedModeBanner: false,
        theme: musicTheme(),
        home: BrandSplash(onRetry: done && state.hasError ? _retry : null),
      );
    },
  );
}

class BrandSplash extends StatelessWidget {
  const BrandSplash({super.key, this.onRetry});
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: MusicColors.background,
    body: LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 500;
        return Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: compact ? 32 : 96,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Image.asset(
                      'assets/branding/mark.png',
                      width: onRetry != null || compact ? 160 : 220,
                      height: onRetry != null || compact ? 160 : 220,
                      semanticLabel: 'FutureMusic',
                    ),
                    if (onRetry != null) ...[
                      const Text('启动遇到问题', style: TextStyle(fontSize: 20)),
                      const SizedBox(height: 12),
                      const Text(
                        '请重试以继续使用。',
                        style: TextStyle(color: MusicColors.muted),
                      ),
                      const SizedBox(height: 20),
                      FilledButton(
                        key: const ValueKey('startup-retry'),
                        onPressed: onRetry,
                        child: const Text('重新启动'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (!compact)
              Align(
                alignment: Alignment.bottomCenter,
                child: SafeArea(
                  top: false,
                  minimum: const EdgeInsets.fromLTRB(24, 0, 24, 36),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Image.asset(
                        'assets/branding/wordmark.png',
                        width: 200,
                        height: 31,
                        excludeFromSemantics: true,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        '只为好音乐',
                        style: TextStyle(
                          color: MusicColors.muted,
                          fontSize: 12,
                          letterSpacing: 3,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );
}
