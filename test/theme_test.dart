import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/theme_controller.dart';
import 'package:mygo_music_mobile/core/storage/theme_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ThemeStoreFake implements ThemePreferenceStore {
  ThemeStoreFake([this.theme = ThemeChoice.dark]);
  @override
  ThemeChoice theme;
  Future<void> Function(ThemeChoice)? onSave;
  final writes = <ThemeChoice>[];
  @override
  Future<void> save(ThemeChoice choice) async {
    writes.add(choice);
    await onSave?.call(choice);
    theme = choice;
  }
}

void main() {
  // Each choice survives reopening storage; malformed preferences recover without preventing startup.
  test('theme preferences persist and tolerate malformed storage', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final store = ThemePreferences(preferences);
    for (final choice in ThemeChoice.values) {
      await store.save(choice);
      expect(ThemePreferences(preferences).theme, choice);
    }
    await preferences.setString('appearance.theme', 'unknown');
    expect(store.theme, ThemeChoice.dark);
    await preferences.setInt('appearance.theme', 42);
    expect(store.theme, ThemeChoice.dark);
  });

  // Rapid changes queue disk writes so an earlier slow save cannot overwrite the user's final selection after restart.
  test('rapid changes persist in order and restore the last choice', () async {
    final store = ThemeStoreFake();
    final container = ProviderContainer(
      overrides: [themeStoreProvider.overrideWithValue(store)],
    );
    addTearDown(container.dispose);
    final gate = Completer<void>();
    store.onSave = (choice) =>
        choice == ThemeChoice.light ? gate.future : Future.value();
    final controller = container.read(themeChoiceProvider.notifier);
    final first = controller.select(ThemeChoice.light);
    final last = controller.select(ThemeChoice.system);
    expect(container.read(themeChoiceProvider), ThemeChoice.system);
    await Future<void>.value();
    expect(store.writes, [ThemeChoice.light]);
    gate.complete();
    await Future.wait([first, last]);
    expect(store.writes, [ThemeChoice.light, ThemeChoice.system]);
    final reopened = ProviderContainer(
      overrides: [themeStoreProvider.overrideWithValue(store)],
    );
    addTearDown(reopened.dispose);
    expect(reopened.read(themeChoiceProvider), ThemeChoice.system);
  });

  // A failed save rolls back to the last confirmed choice without poisoning subsequent saves or undoing a newer selection.
  test('save failures roll back safely and allow later selections', () async {
    final store = ThemeStoreFake();
    final container = ProviderContainer(
      overrides: [themeStoreProvider.overrideWithValue(store)],
    );
    addTearDown(container.dispose);
    final controller = container.read(themeChoiceProvider.notifier);
    await controller.select(ThemeChoice.light);
    store.onSave = (_) => Future.error(StateError('disk unavailable'));
    await expectLater(controller.select(ThemeChoice.dark), throwsStateError);
    expect(container.read(themeChoiceProvider), ThemeChoice.light);
    final gate = Completer<void>();
    store.onSave = (choice) =>
        choice == ThemeChoice.dark ? gate.future : Future.value();
    final first = controller.select(ThemeChoice.dark);
    final error = expectLater(first, throwsStateError);
    final last = controller.select(ThemeChoice.system);
    gate.completeError(StateError('disk unavailable'));
    await error;
    expect(container.read(themeChoiceProvider), ThemeChoice.system);
    await last;
    expect(store.theme, ThemeChoice.system);
  });
}
