// Protocol ported from internal/netease/eapi.go (repository licence applies).
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart';
import 'package:pointycastle/asn1.dart';

String encryptEapi(String path, Map<String, dynamic> data) {
  final json = jsonEncode(data);
  final digest = md5.convert(
    utf8.encode('nobody${path}use${json}md5forencrypt'),
  );
  final plain = utf8.encode('$path-36cd479b6b5-$json-36cd479b6b5-$digest');
  final pad = 16 - plain.length % 16;
  final bytes = Uint8List.fromList([...plain, ...List.filled(pad, pad)]);
  final cipher = ECBBlockCipher(AESEngine())
    ..init(
      true,
      KeyParameter(Uint8List.fromList(utf8.encode('e82ckenh8dichen8'))),
    );
  final output = Uint8List(bytes.length);
  for (var offset = 0; offset < bytes.length; offset += 16) {
    cipher.processBlock(bytes, offset, output, offset);
  }
  return output
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join()
      .toUpperCase();
}

const _weapiPresetKey = '0CoJUm6Qyw8W8jud';
const _weapiIv = '0102030405060708';
const _weapiBase62 =
    'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
const _weapiPublicKey = '''-----BEGIN PUBLIC KEY-----
MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDgtQn2JZ34ZC28NWYpAUd98iZ37BUrX/aKzmFbt7clFSs6sXqHauqKWqdtLkF2KexO40H1YTX8z2lSgBBOAxLsvaklV8k4cBFK9snQXE9/DDaFt6Rr7iVZMldczhC0JNgTz+SHXT6CBHuX3e9SdB1Ua44oncaTWz7OBGLbCiK45wIDAQAB
-----END PUBLIC KEY-----''';

Uint8List _aesCbcEncrypt(String value, String key, String iv) {
  final input = utf8.encode(value);
  final pad = 16 - input.length % 16;
  final bytes = Uint8List.fromList([...input, ...List.filled(pad, pad)]);
  final cipher = CBCBlockCipher(AESEngine())
    ..init(
      true,
      ParametersWithIV(
        KeyParameter(Uint8List.fromList(utf8.encode(key))),
        Uint8List.fromList(utf8.encode(iv)),
      ),
    );
  final output = Uint8List(bytes.length);
  for (var offset = 0; offset < bytes.length; offset += 16) {
    cipher.processBlock(bytes, offset, output, offset);
  }
  return output;
}

String _rsaEncrypt(String value) {
  final pem = _weapiPublicKey
      .replaceAll('-----BEGIN PUBLIC KEY-----', '')
      .replaceAll('-----END PUBLIC KEY-----', '')
      .replaceAll(RegExp(r'\s+'), '');
  final top = ASN1Parser(base64Decode(pem)).nextObject() as ASN1Sequence;
  final bitString = top.elements!.last as ASN1BitString;
  final rsa =
      ASN1Parser(Uint8List.fromList(bitString.stringValues!)).nextObject()
          as ASN1Sequence;
  final modulus = (rsa.elements!.first as ASN1Integer).integer!;
  final exponent = (rsa.elements!.last as ASN1Integer).integer!;
  final cipher = RSAEngine()
    ..init(
      true,
      PublicKeyParameter<RSAPublicKey>(RSAPublicKey(modulus, exponent)),
    );
  final encrypted = cipher.process(Uint8List.fromList(utf8.encode(value)));
  return encrypted.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

Map<String, String> encryptWeapi(Map<String, dynamic> data, {Random? random}) {
  final source = jsonEncode(data);
  final rng = random ?? Random.secure();
  final secret = List.generate(
    16,
    (_) => _weapiBase62[rng.nextInt(_weapiBase62.length)],
  ).join();
  final first = base64Encode(_aesCbcEncrypt(source, _weapiPresetKey, _weapiIv));
  final second = base64Encode(_aesCbcEncrypt(first, secret, _weapiIv));
  return {
    'params': second,
    'encSecKey': _rsaEncrypt(secret.split('').reversed.join()),
  };
}
