import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';

import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/network/soda/soda_crypto.dart';
import 'package:mygo_music_mobile/core/network/soda/soda_lyrics.dart';

Uint8List _u32(int v) => Uint8List.fromList([
  (v >> 24) & 0xFF,
  (v >> 16) & 0xFF,
  (v >> 8) & 0xFF,
  v & 0xFF,
]);

Uint8List _box(String type, List<int> payload) {
  final size = 8 + payload.length;
  return Uint8List.fromList([..._u32(size), ...type.codeUnits, ...payload]);
}

/// 构造一个最小可解密的合成加密 MP4（含 stsd(enca+frma=mp4a)、stsz、stsc、stco、tenc、senc、mdat）。
({Uint8List encrypted, Uint8List expectedPlain, Uint8List key})
_buildSyntheticEncryptedMp4() {
  final key = Uint8List.fromList(List<int>.generate(16, (i) => i + 1));
  final iv = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);
  final plainSample = Uint8List.fromList(
    'Hello Soda CENC audio payload 1234567890!'.codeUnits,
  );

  // 用 AES-128-CTR 加密样本载荷
  final fullIv = Uint8List(16)..setRange(0, 8, iv);
  final cipher = CTRStreamCipher(AESEngine())
    ..init(true, ParametersWithIV(KeyParameter(key), fullIv));
  final encryptedSample = Uint8List.fromList(plainSample);
  cipher.processBytes(
    encryptedSample,
    0,
    encryptedSample.length,
    encryptedSample,
    0,
  );

  // 构造 stsd > enca > sinf > frma(mp4a) + schi > tenc(ivSize=8)
  final frma = _box('frma', 'mp4a'.codeUnits);
  final tenc = _box('tenc', [0, 0, 0, 0, 0, 0, 1, 8, ...List.filled(16, 0)]);
  final schi = _box('schi', tenc);
  final sinf = _box('sinf', [...frma, ...schi]);
  final enca = _box('enca', [...List.filled(28, 0), ...sinf]);
  final stsd = _box('stsd', [0, 0, 0, 0, ..._u32(1), ...enca]);

  final stsz = _box('stsz', [
    0,
    0,
    0,
    0,
    ..._u32(0),
    ..._u32(1),
    ..._u32(plainSample.length),
  ]);
  final stsc = _box('stsc', [
    0,
    0,
    0,
    0,
    ..._u32(1),
    ..._u32(1),
    ..._u32(1),
    ..._u32(1),
  ]);
  final senc = _box('senc', [0, 0, 0, 0, ..._u32(1), ...iv]);

  // 先用占位 stco 算出 mdat 载荷的绝对偏移
  Uint8List buildMoov(int mdatPayloadOffset) {
    final stco = _box('stco', [
      0,
      0,
      0,
      0,
      ..._u32(1),
      ..._u32(mdatPayloadOffset),
    ]);
    final stbl = _box('stbl', [...stsd, ...stsz, ...stsc, ...stco, ...senc]);
    final minf = _box('minf', stbl);
    final mdia = _box('mdia', minf);
    final trak = _box('trak', mdia);
    return _box('moov', trak);
  }

  final ftyp = _box('ftyp', 'isom'.codeUnits);
  final dummyMoov = buildMoov(0);
  final mdatPayloadOffset = ftyp.length + dummyMoov.length + 8;
  final moov = buildMoov(mdatPayloadOffset);
  final mdat = _box('mdat', encryptedSample);

  final encrypted = Uint8List.fromList([...ftyp, ...moov, ...mdat]);
  // 期望明文：mdat 替换为 plainSample，enca 还原为 mp4a
  final expectedPlain = Uint8List.fromList([
    ...ftyp,
    ...moov,
    ..._box('mdat', plainSample),
  ]);
  final encaPos = _indexOfAscii(expectedPlain, 'enca');
  expectedPlain.setRange(encaPos, encaPos + 4, 'mp4a'.codeUnits);

  return (encrypted: encrypted, expectedPlain: expectedPlain, key: key);
}

int _indexOfAscii(Uint8List data, String needle) {
  final target = needle.codeUnits;
  for (var i = 0; i <= data.length - target.length; i++) {
    var ok = true;
    for (var j = 0; j < target.length; j++) {
      if (data[i + j] != target[j]) {
        ok = false;
        break;
      }
    }
    if (ok) return i;
  }
  return -1;
}

void main() {
  // 合成加密 MP4 经过 CENC AES-CTR 解密后应还原原始样本载荷并将 enca 修复为 mp4a。
  test('decryptSodaMp4WithKey decrypts CENC sample and restores mp4a box', () {
    final fixture = _buildSyntheticEncryptedMp4();
    final decrypted = decryptSodaMp4WithKey(fixture.encrypted, fixture.key);
    expect(decrypted, fixture.expectedPlain);
    expect(_indexOfAscii(decrypted, 'enca'), -1);
    expect(_indexOfAscii(decrypted, 'mp4a'), greaterThan(0));
  });

  // 畸形或超长样本声明的 MP4 头部必须被防御性拒绝，避免内存暴涨。
  test('decryptSodaMp4WithKey rejects oversized sample size declaration', () {
    final stsz = _box('stsz', [
      0,
      0,
      0,
      0,
      ..._u32(64 * 1024 * 1024),
      ..._u32(1),
    ]);
    final trak = _box('trak', stsz);
    final moov = _box('moov', trak);
    final mdat = _box('mdat', [0, 1, 2, 3]);
    final malformed = Uint8List.fromList([...moov, ...mdat]);
    final key = Uint8List(16);
    expect(
      () => decryptSodaMp4WithKey(malformed, key),
      throwsA(isA<MusicFailure>()),
    );
  });

  // 空或损坏的 play_auth 必须抛出明确异常，不返回空密钥。
  test('extractSodaAesKey rejects empty and malformed play_auth', () {
    expect(() => extractSodaAesKey(''), throwsA(isA<MusicFailure>()));
    expect(
      () => extractSodaAesKey('not-valid-base64!!!'),
      throwsA(isA<MusicFailure>()),
    );
    expect(() => extractSodaAesKey('QQ=='), throwsA(isA<MusicFailure>()));
  });

  // 汽水增强逐字歌词应准确转换为可逐字高亮的 YRC 与标准 LRC，普通 LRC 原样透传。
  test('parseSodaLyrics converts enhanced word-by-word lyrics and preserves plain LRC', () {
    const enhanced =
        '[12000,3000]<0,500,0>你<500,800,0>好<1300,1700,0>汽水\n'
        '[16000,2000]<0,1000,0>世界';
    final lyrics = parseSodaLyrics(enhanced);
    expect(lyrics.lrc, contains('[00:12.00]你好汽水'));
    expect(lyrics.lrc, contains('[00:16.00]世界'));
    expect(
      lyrics.yrc,
      contains('[12000,3000](12000,500,0)你(12500,800,0)好(13300,1700,0)汽水'),
    );

    final parsedLines = parseLyrics(lyrics.lrc, yrc: lyrics.yrc);
    expect(parsedLines.length, 2);
    expect(parsedLines.first.words.length, 3);
    expect(parsedLines.first.words[1].text, '好');
    expect(
      parsedLines.first.words[1].start,
      const Duration(milliseconds: 12500),
    );

    const plain = '[00:05.50]普通歌词行';
    final plainLyrics = parseSodaLyrics(plain);
    expect(plainLyrics.lrc, plain);
    expect(plainLyrics.yrc, isEmpty);
  });
}
