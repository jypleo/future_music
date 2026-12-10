import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/network/eapi.dart';
import 'package:pointycastle/export.dart';

void main() {
  test(
    'EAPI ciphertext decrypts to the path, compact JSON and matching digest',
    () {
      const path = '/api/song/like/get';
      final payload = <String, dynamic>{'uid': '123'};
      final ciphertext = encryptEapi(path, payload);
      // Fixed independently with Go crypto/aes using the desktop protocol.
      expect(
        ciphertext,
        '50121FC731BE7D2F9D0C7CB4DD74052248B734C591F9703EE2833D7209B55C7E'
        '62960369DBCC8B11956AEF26CA51E2B41715E37F8F78CF539A845B431D6DA3707'
        '9B4EE401C024A7DFC7D2C82DC36815B0CE5E1DF46DC1AE808B0DD91004D09FF',
      );
      final encrypted = Uint8List.fromList([
        for (var i = 0; i < ciphertext.length; i += 2)
          int.parse(ciphertext.substring(i, i + 2), radix: 16),
      ]);
      final plaintext = Uint8List(encrypted.length);
      final cipher = ECBBlockCipher(AESEngine())
        ..init(false, KeyParameter(utf8.encode('e82ckenh8dichen8')));
      for (var offset = 0; offset < encrypted.length; offset += 16) {
        cipher.processBlock(encrypted, offset, plaintext, offset);
      }
      final padding = plaintext.last;
      final decoded = utf8.decode(
        plaintext.sublist(0, plaintext.length - padding),
      );
      final fields = decoded.split('-36cd479b6b5-');

      expect(ciphertext, matches(RegExp(r'^(?:[0-9A-F]{32})+$')));
      expect(fields, hasLength(3));
      expect(fields[0], path);
      expect(jsonDecode(fields[1]), payload);
      expect(
        fields[2],
        md5
            .convert(utf8.encode('nobody${path}use${fields[1]}md5forencrypt'))
            .toString(),
      );
    },
  );
}
