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
      const path = '/api/v3/song/detail';
      final payload = <String, dynamic>{'c': '[{"id":123}]'};
      final ciphertext = encryptEapi(path, payload);
      // Fixed independently with OpenSSL using the desktop protocol.
      expect(
        ciphertext,
        '11675D69CF25E0559750EF4BF81ECC680607C372872A3914F346ED123220A487'
        'D1D3764D2399095F2190002208159F14E7BDFB3B912B36F9EFCC51D8574386F5'
        '156D118AB32A54FF85D615F6E2986EDE88EB047E6C8B82C16A516D53F80E7F33'
        '376537B84C426D03ACBD8196A0413800',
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
