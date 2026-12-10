import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/network/lan_companion_server.dart';

void main() {
  // 扫码文本输入服务必须校验 token，接收有效文本并拒绝空内容或非法请求。
  test(
    'lan text input server validates token and forwards submitted text',
    () async {
      String? received;
      final server = LanCompanionServer(
        mode: LanCompanionMode.textInput,
        title: '手机扫码输入搜索词',
        hint: '输入歌曲名',
        bindAddress: InternetAddress.loopbackIPv4,
        addressResolver: () async => ['127.0.0.1'],
        onTextSubmitted: (text) async {
          received = text;
        },
      );
      addTearDown(server.close);

      final hosts = await server.start();
      expect(hosts, ['127.0.0.1']);
      expect(server.port, greaterThan(0));
      expect(server.token, isNotEmpty);

      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      // 无效 token 被拒绝
      final forbiddenReq = await client.getUrl(
        Uri.parse('http://127.0.0.1:${server.port}/?t=wrong'),
      );
      final forbiddenRes = await forbiddenReq.close();
      expect(forbiddenRes.statusCode, HttpStatus.forbidden);

      // 有效 token 返回 HTML 表单页面
      final pageReq = await client.getUrl(server.urlForHost('127.0.0.1'));
      final pageRes = await pageReq.close();
      final pageBody = await utf8.decodeStream(pageRes);
      expect(pageRes.statusCode, HttpStatus.ok);
      expect(pageBody, contains('手机扫码输入搜索词'));

      // 提交空文本返回 400
      final emptyReq = await client.postUrl(
        Uri.parse('http://127.0.0.1:${server.port}/api/text?t=${server.token}'),
      );
      emptyReq.headers.contentType = ContentType.json;
      emptyReq.write(jsonEncode({'text': '   '}));
      final emptyRes = await emptyReq.close();
      expect(emptyRes.statusCode, HttpStatus.badRequest);
      expect(received, isNull);

      // 提交有效文本返回 200 并触发回调
      final okReq = await client.postUrl(
        Uri.parse('http://127.0.0.1:${server.port}/api/text?t=${server.token}'),
      );
      okReq.headers.contentType = ContentType.json;
      okReq.write(jsonEncode({'text': '周杰伦 晴天'}));
      final okRes = await okReq.close();
      final okJson = jsonDecode(await utf8.decodeStream(okRes)) as Map;
      expect(okRes.statusCode, HttpStatus.ok);
      expect(okJson['ok'], isTrue);
      expect(received, '周杰伦 晴天');
    },
  );

  // 扫码上传音源服务应支持脚本代码与下载链接，并将业务校验失败返回给手机端。
  test(
    'lan source upload server accepts script code and url and reports errors',
    () async {
      final payloads = <LanSourcePayload>[];
      var failNext = false;
      final server = LanCompanionServer(
        mode: LanCompanionMode.musicSource,
        title: '局域网扫码上传音乐源',
        bindAddress: InternetAddress.loopbackIPv4,
        addressResolver: () async => ['127.0.0.1'],
        onSourceSubmitted: (payload) async {
          if (failNext) {
            throw const MusicFailure('脚本格式不受支持');
          }
          payloads.add(payload);
        },
      );
      addTearDown(server.close);

      await server.start();
      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      // 上传脚本文本
      final codeReq = await client.postUrl(
        Uri.parse(
          'http://127.0.0.1:${server.port}/api/source?t=${server.token}',
        ),
      );
      codeReq.headers.contentType = ContentType.json;
      codeReq.write(
        jsonEncode({
          'name': '客厅电视音源',
          'code': '/*! @name Demo */\nglobalThis.lx.send("inited", {});',
        }),
      );
      final codeRes = await codeReq.close();
      expect(codeRes.statusCode, HttpStatus.ok);
      expect(payloads.single.name, '客厅电视音源');
      expect(payloads.single.code, contains('globalThis.lx'));

      // 推送下载链接
      final urlReq = await client.postUrl(
        Uri.parse(
          'http://127.0.0.1:${server.port}/api/source?t=${server.token}',
        ),
      );
      urlReq.headers.contentType = ContentType.json;
      urlReq.write(jsonEncode({'url': 'https://example.com/source.js'}));
      final urlRes = await urlReq.close();
      expect(urlRes.statusCode, HttpStatus.ok);
      expect(payloads.length, 2);
      expect(payloads.last.url, 'https://example.com/source.js');

      // 业务校验失败时返回 400 和可读中文原因
      failNext = true;
      final errReq = await client.postUrl(
        Uri.parse(
          'http://127.0.0.1:${server.port}/api/source?t=${server.token}',
        ),
      );
      errReq.headers.contentType = ContentType.json;
      errReq.write(jsonEncode({'code': 'invalid script'}));
      final errRes = await errReq.close();
      final errJson = jsonDecode(await utf8.decodeStream(errRes)) as Map;
      expect(errRes.statusCode, HttpStatus.badRequest);
      expect(errJson['ok'], isFalse);
      expect(errJson['message'], '脚本格式不受支持');
    },
  );
}
