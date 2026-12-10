import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:pointycastle/export.dart';
import 'package:pointycastle/asn1.dart';

Object lxCodec(List<dynamic> args) {
  Uint8List data(dynamic value) =>
      Uint8List.fromList((value as List).cast<int>());
  switch (args[0]) {
    case 'md5':
      return hash.md5.convert(utf8.encode(args[1] as String)).toString();
    case 'random':
      final length = (args[1] as num).toInt();
      if (length < 0 || length > 65536) throw const FormatException();
      final random = Random.secure();
      return List.generate(length, (_) => random.nextInt(256));
    case 'encode':
      final value = args[1] as String;
      if (value.length > 2 * 1024 * 1024) throw const FormatException();
      return switch (args[2]) {
        'base64' => base64Decode(value).toList(),
        'hex' => [
          for (var i = 0; i < value.length; i += 2)
            int.parse(value.substring(i, i + 2), radix: 16),
        ],
        _ => utf8.encode(value),
      };
    case 'decode':
      final value = data(args[1]);
      return switch (args[2]) {
        'base64' => base64Encode(value),
        'hex' => value.map((v) => v.toRadixString(16).padLeft(2, '0')).join(),
        _ => utf8.decode(value, allowMalformed: true),
      };
    case 'aes':
      var value = data(args[1]);
      final key = data(args[3]);
      if (args[2] == 'aes-128-cbc') {
        final padding = PKCS7Padding();
        final padded = Uint8List((value.length ~/ 16 + 1) * 16)
          ..setAll(0, value);
        padding.addPadding(padded, value.length);
        value = padded;
        final cipher = CBCBlockCipher(AESEngine())
          ..init(true, ParametersWithIV(KeyParameter(key), data(args[4])));
        final result = Uint8List(value.length);
        for (var i = 0; i < value.length; i += 16) {
          cipher.processBlock(value, i, result, i);
        }
        return result.toList();
      }
      if (args[2] != 'aes-128-ecb' || value.length % 16 != 0) {
        throw const FormatException();
      }
      final cipher = ECBBlockCipher(AESEngine())..init(true, KeyParameter(key));
      final result = Uint8List(value.length);
      for (var i = 0; i < value.length; i += 16) {
        cipher.processBlock(value, i, result, i);
      }
      return result.toList();
    case 'rsa':
      final pem = (args[2] as String).replaceAll(
        RegExp(r'-----[^-]+-----|\s'),
        '',
      );
      final sequence =
          ASN1Parser(base64Decode(pem)).nextObject() as ASN1Sequence;
      final bits = sequence.elements!.last as ASN1BitString;
      final rsa =
          ASN1Parser(Uint8List.fromList(bits.stringValues!)).nextObject()
              as ASN1Sequence;
      final key = RSAPublicKey(
        (rsa.elements!.first as ASN1Integer).integer!,
        (rsa.elements!.last as ASN1Integer).integer!,
      );
      final engine = RSAEngine()
        ..init(true, PublicKeyParameter<RSAPublicKey>(key));
      return engine.process(data(args[1])).toList();
    default:
      throw const FormatException();
  }
}
