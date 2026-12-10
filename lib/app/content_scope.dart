import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/music_platform.dart';
import 'platform_controller.dart';
import 'providers.dart';

// All surfaces browsing the same platform share account and mutation state.
// The registry belongs to the root container, even when read from a detail page.
final contentContainerProvider =
    Provider.family<ProviderContainer, MusicPlatform>((ref, platform) {
      final current = ref.watch(currentPlatformProvider);
      if (current == platform) return ref.container;
      final container = ProviderContainer(
        parent: ref.container,
        overrides: [contentPlatformProvider.overrideWithValue(platform)],
      );
      ref.onDispose(container.dispose);
      return container;
    });

/// Browse and mutate a result's own catalog/account without changing app mode.
class ContentScope extends ConsumerWidget {
  const ContentScope({super.key, required this.id, required this.child});
  final String id;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final platform = platformForId(id);
    if (ref.watch(platformControllerProvider) == null ||
        ref.watch(contentPlatformProvider) == platform) {
      return child;
    }
    return UncontrolledProviderScope(
      container: ref.watch(contentContainerProvider(platform)),
      child: child,
    );
  }
}

/// Navigator overlays live above page scopes; carry the initiating account in.
Widget inheritContentScope(BuildContext context, Widget child) =>
    UncontrolledProviderScope(
      container: ProviderScope.containerOf(context),
      child: child,
    );

Future<T?> showContentBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool useSafeArea = false,
}) {
  final container = ProviderScope.containerOf(context);
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    useSafeArea: useSafeArea,
    builder: (context) => UncontrolledProviderScope(
      container: container,
      child: Builder(builder: builder),
    ),
  );
}
