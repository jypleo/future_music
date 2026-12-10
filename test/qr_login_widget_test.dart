import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:mygo_music_mobile/core/network/netease_repository.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/core/storage/session_store.dart';

import 'library_test_support.dart';
import 'library_widget_test.dart' show mountLibrary;
import 'quality_test_support.dart';

class _Store implements SessionStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String next) async => value = next;
  @override
  Future<void> clear() async => value = null;
}

class _ColdConnection implements HttpClientAdapter {
  int attempts = 0;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    attempts++;
    if (attempts == 1) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
      );
    }
    return ResponseBody.fromString(
      jsonEncode({'code': 200, 'unikey': 'fake-qr-key'}),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  // A first connection error previously forced a second login tap; one tap must now recover and show a QR dialog on either platform.
  testWidgets(
    'one login tap recovers a cold connection and opens QR',
    (tester) async {
      final adapter = _ColdConnection();
      final repository = NeteaseRepository(
        client: Dio()..httpClientAdapter = adapter,
        storage: _Store(),
      );
      final player = PlaybackCoordinator(QualityRepository(), QualityEngine());
      await mountLibrary(
        tester,
        player,
        LibraryFake(),
        profile: null,
        netease: repository,
      );
      await tester.tap(find.text('登录网易云音乐'));
      await tester.pumpAndSettle();
      expect(adapter.attempts, 2);
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      expect(player.state.song, isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
      unawaited(player.dispose());
    },
    variant: TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );
}
