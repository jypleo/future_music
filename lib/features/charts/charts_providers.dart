import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/models/charts.dart';

final chartsRepositoryProvider = Provider<ChartsRepository>(
  (ref) => ref.watch(repositoryProvider) as ChartsRepository,
  dependencies: [repositoryProvider],
);

final chartsProvider = FutureProvider.autoDispose<List<MusicChart>>(
  (ref) {
    ref.watch(accountProvider);
    return ref.watch(chartsRepositoryProvider).charts();
  },
  dependencies: [accountProvider, chartsRepositoryProvider],
  retry: (_, _) => null,
);
