import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'netease_headers.dart';

class ArtworkFailure implements Exception {
  const ArtworkFailure();
  @override
  String toString() => 'Artwork could not be loaded';
}

Future<Uint8List> fetchArtwork(Uri uri) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final request = await client.getUrl(uri);
    // NetworkImage adds to the default User-Agent, making the CDN reject it.
    // Set replaces it, keeping one browser User-Agent on this request only.
    final isQq = uri.host == 'y.gtimg.cn' || uri.host.endsWith('.qq.com');
    final isSoda =
        uri.host.endsWith('.byteimg.com') ||
        uri.host.endsWith('.douyinpic.com') ||
        uri.host.endsWith('.pstatp.com') ||
        uri.host.endsWith('.ibytedtos.com') ||
        uri.host.endsWith('.snssdk.com');
    final headers = isQq
        ? {...neteaseArtworkHeaders, 'Referer': 'https://y.qq.com/'}
        : isSoda
        ? const {'User-Agent': neteaseUserAgent}
        : neteaseArtworkHeaders;
    headers.forEach(request.headers.set);
    final response = await request.close().timeout(const Duration(seconds: 15));
    if (response.statusCode != HttpStatus.ok) throw const ArtworkFailure();
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(const Duration(seconds: 15))) {
      builder.add(chunk);
      if (builder.length > 12 * 1024 * 1024) throw const ArtworkFailure();
    }
    if (builder.isEmpty) throw const ArtworkFailure();
    return builder.takeBytes();
  } catch (_) {
    // Image failures must not put media URLs into Flutter's error logs.
    throw const ArtworkFailure();
  } finally {
    client.close(force: true);
  }
}

class ArtworkImage extends ImageProvider<ArtworkImage> {
  const ArtworkImage(this.uri);
  final Uri uri;
  @override
  Future<ArtworkImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);
  @override
  ImageStreamCompleter loadImage(
    ArtworkImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _decode(key, decode),
    scale: 1,
    debugLabel: 'Music artwork',
  );

  Future<ui.Codec> _decode(
    ArtworkImage key,
    ImageDecoderCallback decode,
  ) async {
    try {
      final bytes = await fetchArtwork(key.uri);
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (_) {
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
      throw const ArtworkFailure();
    }
  }

  @override
  bool operator ==(Object other) => other is ArtworkImage && other.uri == uri;
  @override
  int get hashCode => uri.hashCode;
  @override
  String toString() => 'ArtworkImage';
}
