import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import '../../models/music.dart';

const _aesBlockSize = 16;
const _stszHeaderLen = 12;
const _stszEntryLen = 4;
const _sencHeaderLen = 8;

/// 防御性上限：防止损坏或恶意 MP4 头部声明超大样本数触发内存暴涨。
const _maxSampleEntries = 4 * 1024 * 1024;
const _maxSampleBytes = 32 * 1024 * 1024;

/// 计算无符号整数二进制中 1 的个数（等价 Rust u32::count_ones）。
int _bitCount(int value) {
  var v = value & 0xFFFFFFFF;
  var count = 0;
  while (v != 0) {
    v &= v - 1;
    count++;
  }
  return count;
}

int _decodeBase36(int byte) {
  if (byte >= 0x30 && byte <= 0x39) return byte - 0x30;
  if (byte >= 0x61 && byte <= 0x7A) return byte - 0x61 + 10;
  return 0xFF;
}

/// 汽水 spade 内层密钥还原算法。
Uint8List decryptSpadeInner(Uint8List keyBytes) {
  final buff = Uint8List(keyBytes.length + 2);
  buff[0] = 0xFA;
  buff[1] = 0x55;
  buff.setRange(2, buff.length, keyBytes);
  final result = Uint8List(keyBytes.length);
  for (var i = 0; i < keyBytes.length; i++) {
    var value = (keyBytes[i] ^ buff[i]) - _bitCount(i) - 21;
    while (value < 0) {
      value += 255;
    }
    result[i] = value & 0xFF;
  }
  return result;
}

/// 从汽水 `play_auth`（spade_a）还原十六进制 AES 密钥字符串。
String extractSodaHexKey(String playAuth) {
  final trimmed = playAuth.trim();
  if (trimmed.isEmpty) {
    throw const MusicFailure('音频解密密钥为空');
  }
  Uint8List bytesData;
  try {
    bytesData = base64Decode(trimmed);
  } catch (_) {
    throw const MusicFailure('音频解密密钥 Base64 解码失败');
  }
  if (bytesData.length < 3) {
    throw const MusicFailure('音频解密密钥长度不足');
  }
  final paddingLen = (bytesData[0] ^ bytesData[1] ^ bytesData[2]) - 48;
  if (paddingLen < 0 || bytesData.length < paddingLen + 2) {
    throw const MusicFailure('音频解密密钥填充长度无效');
  }
  final innerInput = bytesData.sublist(1, bytesData.length - paddingLen);
  final tmpBuff = decryptSpadeInner(innerInput);
  if (tmpBuff.isEmpty) {
    throw const MusicFailure('音频解密密钥还原失败');
  }
  final skipBytes = _decodeBase36(tmpBuff[0]);
  final endIndex = 1 + (bytesData.length - paddingLen - 2) - skipBytes;
  if (endIndex < 1 || endIndex > tmpBuff.length) {
    throw const MusicFailure('音频解密密钥索引越界');
  }
  return utf8.decode(tmpBuff.sublist(1, endIndex), allowMalformed: true);
}

/// 将 `play_auth` 解码为 16 字节 AES-128 密钥。
Uint8List extractSodaAesKey(String playAuth) {
  final hexKey = extractSodaHexKey(playAuth).trim();
  final keyBytes = hexDecode(hexKey);
  if (keyBytes == null || keyBytes.length != 16) {
    throw const MusicFailure('音频 AES 密钥格式或长度无效');
  }
  return keyBytes;
}

Uint8List? hexDecode(String value) {
  if (value.length.isOdd) return null;
  final out = Uint8List(value.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    final high = int.tryParse(value[i * 2], radix: 16);
    final low = int.tryParse(value[i * 2 + 1], radix: 16);
    if (high == null || low == null) return null;
    out[i] = (high << 4) | low;
  }
  return out;
}

/// MP4 Box 切片视图。
class Mp4Box {
  const Mp4Box({
    required this.type,
    required this.offset,
    required this.headerSize,
    required this.size,
  });
  final String type;
  final int offset;
  final int headerSize;
  final int size;
  int get payloadStart => offset + headerSize;
  int get end => offset + size;
}

class SencSubsample {
  const SencSubsample({required this.clear, required this.encrypted});
  final int clear;
  final int encrypted;
}

class SencSample {
  const SencSample({required this.iv, this.subsamples = const []});
  final Uint8List iv;
  final List<SencSubsample> subsamples;
}

int _u16Be(Uint8List data, int offset) =>
    (data[offset] << 8) | data[offset + 1];

int _u32Be(Uint8List data, int offset) =>
    (data[offset] << 24) |
    (data[offset + 1] << 16) |
    (data[offset + 2] << 8) |
    data[offset + 3];

int _u64Be(Uint8List data, int offset) {
  final high = _u32Be(data, offset);
  final low = _u32Be(data, offset + 4);
  return (high << 32) | low;
}

String _boxType(Uint8List data, int offset) =>
    String.fromCharCodes(data.sublist(offset, offset + 4));

int? _boxChildStart(String type, int offset, int headerSize) => switch (type) {
  'moov' ||
  'trak' ||
  'mdia' ||
  'minf' ||
  'stbl' ||
  'sinf' ||
  'schi' => offset + headerSize,
  'stsd' => offset + headerSize + 8,
  'enca' || 'mp4a' || 'alac' || 'fLaC' => offset + headerSize + 28,
  _ => null,
};

List<Mp4Box> _iterBoxes(Uint8List data, int start, int end) {
  final limit = min(end, data.length);
  final boxes = <Mp4Box>[];
  var pos = start;
  while (pos + 8 <= limit) {
    var size = _u32Be(data, pos);
    var headerSize = 8;
    if (size == 1) {
      if (pos + 16 > limit) break;
      size = _u64Be(data, pos + 8);
      headerSize = 16;
    } else if (size == 0) {
      size = limit - pos;
    }
    if (size < headerSize || pos + size > limit) break;
    boxes.add(
      Mp4Box(
        type: _boxType(data, pos + 4),
        offset: pos,
        headerSize: headerSize,
        size: size,
      ),
    );
    pos += size;
  }
  return boxes;
}

Mp4Box? findMp4Box(Uint8List data, String type, int start, int end) {
  for (final box in _iterBoxes(data, start, end)) {
    if (box.type == type) return box;
  }
  return null;
}

Mp4Box? findMp4BoxDeep(Uint8List data, String type, int start, int end) {
  for (final box in _iterBoxes(data, start, end)) {
    if (box.type == type) return box;
    final childStart = _boxChildStart(box.type, box.offset, box.headerSize);
    if (childStart != null && childStart < box.end) {
      final found = findMp4BoxDeep(data, type, childStart, box.end);
      if (found != null) return found;
    }
  }
  return null;
}

int _defaultPerSampleIvSize(Uint8List data, int start, int end) {
  final tenc = findMp4BoxDeep(data, 'tenc', start, end);
  if (tenc == null || tenc.end - tenc.payloadStart < 8) return 8;
  final ivSize = data[tenc.payloadStart + 7];
  return ivSize == 8 || ivSize == 16 ? ivSize : 8;
}

/// 解析 `stsz` 样本尺寸表，裁剪条目数上限防止 OOM。
List<int> parseStsz(Uint8List data, Mp4Box stsz) {
  final payloadLen = stsz.end - stsz.payloadStart;
  if (payloadLen < _stszHeaderLen) return const [];
  final fixedSize = _u32Be(data, stsz.payloadStart + 4);
  final declaredCount = _u32Be(data, stsz.payloadStart + 8);
  if (declaredCount == 0) return const [];
  if (fixedSize != 0) {
    if (fixedSize > _maxSampleBytes) {
      throw const MusicFailure('音频样本大小超出允许上限');
    }
    final count = min(declaredCount, _maxSampleEntries);
    return List<int>.filled(count, fixedSize);
  }
  final available = (payloadLen - _stszHeaderLen) ~/ _stszEntryLen;
  final count = min(min(declaredCount, available), _maxSampleEntries);
  final sizes = List<int>.filled(count, 0);
  for (var i = 0; i < count; i++) {
    final sz = _u32Be(
      data,
      stsz.payloadStart + _stszHeaderLen + i * _stszEntryLen,
    );
    if (sz > _maxSampleBytes) {
      throw const MusicFailure('音频样本大小超出允许上限');
    }
    sizes[i] = sz;
  }
  return sizes;
}

/// 解析 `senc` 样本加密元数据（IV 与可选 subsample 明/密文段）。
List<SencSample> parseSenc(Uint8List data, Mp4Box senc, int ivSize) {
  final effectiveIvSize = ivSize == 8 || ivSize == 16 ? ivSize : 8;
  final payloadLen = senc.end - senc.payloadStart;
  if (payloadLen < _sencHeaderLen) return const [];
  final flags = _u32Be(data, senc.payloadStart) & 0x00FFFFFF;
  final hasSubsamples = (flags & 0x02) != 0;
  final declaredCount = _u32Be(data, senc.payloadStart + 4);
  final perSampleMin = hasSubsamples ? effectiveIvSize + 2 : effectiveIvSize;
  final maxByData = (payloadLen - _sencHeaderLen) ~/ max(perSampleMin, 1);
  final count = min(min(declaredCount, maxByData), _maxSampleEntries);
  final samples = <SencSample>[];
  var ptr = senc.payloadStart + _sencHeaderLen;
  for (var i = 0; i < count; i++) {
    if (ptr + effectiveIvSize > senc.end) break;
    final iv = Uint8List.sublistView(data, ptr, ptr + effectiveIvSize);
    ptr += effectiveIvSize;
    var subsamples = const <SencSubsample>[];
    if (hasSubsamples) {
      if (ptr + 2 > senc.end) break;
      final subCount = _u16Be(data, ptr);
      ptr += 2;
      if (ptr + subCount * 6 > senc.end) break;
      subsamples = List<SencSubsample>.generate(subCount, (_) {
        final clear = _u16Be(data, ptr);
        final encrypted = _u32Be(data, ptr + 2);
        ptr += 6;
        return SencSubsample(clear: clear, encrypted: encrypted);
      });
    }
    samples.add(SencSample(iv: iv, subsamples: subsamples));
  }
  return samples;
}

class _StscEntry {
  const _StscEntry(this.firstChunk, this.samplesPerChunk);
  final int firstChunk;
  final int samplesPerChunk;
}

List<_StscEntry> _parseStsc(Uint8List data, Mp4Box stsc) {
  final payloadLen = stsc.end - stsc.payloadStart;
  if (payloadLen < 8) return const [];
  final count = min(
    _u32Be(data, stsc.payloadStart + 4),
    (payloadLen - 8) ~/ 12,
  );
  final entries = <_StscEntry>[];
  for (var i = 0; i < count; i++) {
    final pos = stsc.payloadStart + 8 + i * 12;
    final firstChunk = _u32Be(data, pos);
    final samplesPerChunk = _u32Be(data, pos + 4);
    if (firstChunk > 0 && samplesPerChunk > 0) {
      entries.add(_StscEntry(firstChunk, samplesPerChunk));
    }
  }
  return entries;
}

List<int> _parseChunkOffsets(Uint8List data, Mp4Box trak) {
  final stco = findMp4BoxDeep(data, 'stco', trak.payloadStart, trak.end);
  if (stco != null) {
    final payloadLen = stco.end - stco.payloadStart;
    if (payloadLen < 8) return const [];
    final count = min(
      _u32Be(data, stco.payloadStart + 4),
      (payloadLen - 8) ~/ 4,
    );
    return List<int>.generate(
      count,
      (i) => _u32Be(data, stco.payloadStart + 8 + i * 4),
    );
  }
  final co64 = findMp4BoxDeep(data, 'co64', trak.payloadStart, trak.end);
  if (co64 != null) {
    final payloadLen = co64.end - co64.payloadStart;
    if (payloadLen < 8) return const [];
    final count = min(
      _u32Be(data, co64.payloadStart + 4),
      (payloadLen - 8) ~/ 8,
    );
    return List<int>.generate(
      count,
      (i) => _u64Be(data, co64.payloadStart + 8 + i * 8),
    );
  }
  return const [];
}

/// 根据 `stsc` + `stco/co64` 计算每个样本在文件中的绝对偏移；缺失表时回退到 mdat 连续偏移。
List<int> _computeSampleOffsets(
  Uint8List data,
  Mp4Box trak,
  List<int> sizes,
  int fallbackStart,
) {
  final stscBox = findMp4BoxDeep(data, 'stsc', trak.payloadStart, trak.end);
  final chunkOffsets = _parseChunkOffsets(data, trak);
  if (stscBox != null && chunkOffsets.isNotEmpty) {
    final stsc = _parseStsc(data, stscBox);
    if (stsc.isNotEmpty) {
      final offsets = <int>[];
      var sampleIdx = 0;
      for (
        var chunkIdx = 0;
        chunkIdx < chunkOffsets.length && sampleIdx < sizes.length;
        chunkIdx++
      ) {
        final chunkNumber = chunkIdx + 1;
        var spc = stsc.first.samplesPerChunk;
        for (final entry in stsc) {
          if (entry.firstChunk <= chunkNumber) {
            spc = entry.samplesPerChunk;
          } else {
            break;
          }
        }
        var cursor = chunkOffsets[chunkIdx];
        for (var j = 0; j < spc && sampleIdx < sizes.length; j++) {
          offsets.add(cursor);
          cursor += sizes[sampleIdx];
          sampleIdx++;
        }
      }
      if (offsets.length == sizes.length) {
        return offsets;
      }
    }
  }
  // 回退：连续样本布局。
  final offsets = List<int>.filled(sizes.length, 0);
  var cursor = fallbackStart;
  for (var i = 0; i < sizes.length; i++) {
    offsets[i] = cursor;
    cursor += sizes[i];
  }
  return offsets;
}

/// 使用 AES-128-CTR 解密单个 CENC 样本（支持 subsample 明文/密文混合）。
Uint8List decryptSencSample(Uint8List key, Uint8List chunk, SencSample sample) {
  final iv = Uint8List(_aesBlockSize);
  final copyLen = min(sample.iv.length, _aesBlockSize);
  iv.setRange(0, copyLen, sample.iv);
  final cipher = CTRStreamCipher(AESEngine())
    ..init(false, ParametersWithIV(KeyParameter(key), iv));
  final dst = Uint8List.fromList(chunk);
  if (sample.subsamples.isEmpty) {
    cipher.processBytes(dst, 0, dst.length, dst, 0);
    return dst;
  }
  var pos = 0;
  for (final sub in sample.subsamples) {
    pos += min(sub.clear, dst.length - pos);
    if (pos >= dst.length) break;
    final encLen = min(sub.encrypted, dst.length - pos);
    if (encLen > 0) {
      cipher.processBytes(dst, pos, encLen, dst, pos);
      pos += encLen;
    }
    if (pos >= dst.length) break;
  }
  return dst;
}

/// 从 `stsd` 中读取 `frma` 的原始编码四字节（如 `mp4a` / `fLaC` / `alac`），失败回退 `mp4a`。
Uint8List _originalFormatFromStsd(Uint8List data, int start, int end) {
  final frma = findMp4BoxDeep(data, 'frma', start, end);
  if (frma != null && frma.end - frma.payloadStart >= 4) {
    return Uint8List.sublistView(
      data,
      frma.payloadStart,
      frma.payloadStart + 4,
    );
  }
  return Uint8List.fromList(const [0x6D, 0x70, 0x34, 0x61]); // mp4a
}

/// 将 `stsd` 内的 `enca` Box 类型还原为原始音频编码标识。
void _restoreOriginalFormat(Uint8List data, Mp4Box stsd) {
  final childStart = stsd.payloadStart + 8;
  if (childStart >= stsd.end) return;
  final original = _originalFormatFromStsd(data, childStart, stsd.end);
  final enca = findMp4BoxDeep(data, 'enca', childStart, stsd.end);
  if (enca != null && enca.offset + 8 <= data.length) {
    data.setRange(enca.offset + 4, enca.offset + 8, original);
  }
}

/// 使用 `play_auth` 解密汽水加密 MP4/M4A 音频字节。
Uint8List decryptSodaMp4(Uint8List fileData, String playAuth) {
  final key = extractSodaAesKey(playAuth);
  return decryptSodaMp4WithKey(fileData, key);
}

/// 使用 16 字节 AES-128 密钥解密 MP4/CENC 音频字节。
Uint8List decryptSodaMp4WithKey(Uint8List fileData, Uint8List key) {
  if (key.length != 16) {
    throw const MusicFailure('音频 AES 密钥长度必须为 16 字节');
  }
  final moov = findMp4Box(fileData, 'moov', 0, fileData.length);
  if (moov == null) {
    throw const MusicFailure('加密音频缺少 moov 元数据');
  }
  final mdat = findMp4Box(fileData, 'mdat', 0, fileData.length);
  if (mdat == null) {
    throw const MusicFailure('加密音频缺少 mdat 音频载荷');
  }
  final out = Uint8List.fromList(fileData);
  var fallbackCursor = mdat.payloadStart;
  for (final box in _iterBoxes(out, moov.payloadStart, moov.end)) {
    if (box.type != 'trak') continue;
    final stsz = findMp4BoxDeep(out, 'stsz', box.payloadStart, box.end);
    if (stsz == null) continue;
    final sizes = parseStsz(out, stsz);
    if (sizes.isEmpty) continue;
    final senc = findMp4BoxDeep(out, 'senc', box.payloadStart, box.end);
    final offsets = _computeSampleOffsets(out, box, sizes, fallbackCursor);
    fallbackCursor += sizes.fold<int>(0, (sum, s) => sum + s);
    if (senc != null) {
      final ivSize = _defaultPerSampleIvSize(out, box.payloadStart, box.end);
      final samples = parseSenc(out, senc, ivSize);
      final count = min(sizes.length, samples.length);
      for (var i = 0; i < count; i++) {
        final start = offsets[i];
        final end = start + sizes[i];
        if (start < 0 || end > out.length) {
          throw const MusicFailure('加密音频样本偏移越界');
        }
        final plain = decryptSencSample(
          key,
          Uint8List.sublistView(out, start, end),
          samples[i],
        );
        out.setRange(start, end, plain);
      }
    }
    final stsd = findMp4BoxDeep(out, 'stsd', box.payloadStart, box.end);
    if (stsd != null) {
      _restoreOriginalFormat(out, stsd);
    }
  }
  return out;
}
