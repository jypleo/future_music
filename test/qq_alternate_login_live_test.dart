import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/music_platform.dart';
import 'package:mygo_music_mobile/core/network/qq_repository.dart';

import 'qq_test_support.dart';

class _RealHttp extends HttpOverrides {}

void main() {
  for (final method in [QqLoginMethod.wechat, QqLoginMethod.app]) {
    // Opt-in only: prepare a real QR and, for App login, finish the push subscription without saving credentials or displaying tokens.
    test(
      'LIVE QQ prepares ${method.name} authorization',
      () async {
        await HttpOverrides.runWithHttpOverrides(() async {
          final repo = QqRepository(storage: QqMemorySession());
          try {
            final qr = await repo.createQqLoginQr(method);
            expect(qr.image?.length, greaterThan(100));
            expect(qr.key.isNotEmpty, isTrue);
            expect(await repo.pollLoginQr(qr.key), anyOf(801, 802));
          } finally {
            repo.cancelLogin();
          }
        }, _RealHttp());
      },
      skip: Platform.environment['LIVE_QQ_LOGIN'] != '1',
      timeout: const Timeout(Duration(seconds: 90)),
    );
  }
}
