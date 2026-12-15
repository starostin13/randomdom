import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:randomdom_flutter/domain/todo_models.dart';
import 'package:randomdom_flutter/domain/todo_sync.dart';

void main() {
  test('sync settings allow disabling and reject malformed URLs or missing tokens', () {
    expect(parseSyncSettings('', ''), isNull);
    expect(parseSyncSettings('http://192.168.1.125:8765', 'secret')!.host, '192.168.1.125');
    for (final url in ['bad url', 'http://', 'http://example.com:99999', 'http://example.com?x=1']) {
      expect(() => parseSyncSettings(url, 'secret'), throwsFormatException);
    }
    expect(() => parseSyncSettings('https://example.com', ''), throwsFormatException);
  });

  test('empty URL disables sync', () async {
    expect(await syncTodos(const TodoStoreData()), isEmpty);
  });

  test('Android Wi-Fi-only setting blocks mobile connections', () async {
    expect(
      () => syncTodos(const TodoStoreData(syncUrl: 'http://192.168.1.1:8765', syncToken: 'secret', syncWifiOnly: true),
          isAndroid: true,
          checkConnectivity: () async => [ConnectivityResult.mobile]),
      throwsStateError,
    );
  });

  test('Wi-Fi setting is opt-in and persists in existing stores', () {
    expect(TodoStoreData.fromJson({}).syncWifiOnly, isFalse);
    final settings = const TodoStoreData().copyWith(syncWifiOnly: true);
    expect(TodoStoreData.fromJson(settings.toJson()).syncWifiOnly, isTrue);
  });

  test('non-Android sync ignores the Wi-Fi-only setting', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final handled = server.first.then((request) async {
      await request.drain<void>();
      request.response.write('{"todos":[]}');
      await request.response.close();
    });
    var checked = false;
    final result = await syncTodos(
      TodoStoreData(syncUrl: 'http://127.0.0.1:${server.port}', syncToken: 'secret', syncWifiOnly: true),
      isAndroid: false,
      checkConnectivity: () async {
        checked = true;
        return [ConnectivityResult.ethernet];
      },
    );
    await handled;
    expect(checked, isFalse);
    expect(result, isEmpty);
  });

  for (final wifiOnly in [false, true]) {
    test('Android sync allows ${wifiOnly ? 'Wi-Fi when enabled' : 'mobile when disabled'}', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final handled = server.first.then((request) async {
        await request.drain<void>();
        request.response.write('{"todos":[]}');
        await request.response.close();
      });
      var checked = false;
      final result = await syncTodos(
        TodoStoreData(syncUrl: 'http://127.0.0.1:${server.port}', syncToken: 'secret', syncWifiOnly: wifiOnly),
        isAndroid: true,
        checkConnectivity: () async {
          checked = true;
          return [wifiOnly ? ConnectivityResult.wifi : ConnectivityResult.mobile];
        },
      );
      await handled;
      expect(checked, wifiOnly);
      expect(result, isEmpty);
    });
  }

  test('sends authenticated tasks and merges the server response', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final at = DateTime.utc(2024);
    final local = TodoItem(id: 'one', title: 'old', category: 'home', createdAt: at, updatedAt: at);
    final remote = local.copyWith(deleted: true, updatedAt: at.add(const Duration(seconds: 1)));
    final handled = server.first.then((request) async {
      expect(request.uri.path, '/sync');
      expect(request.headers.value('authorization'), 'Bearer secret');
      expect(request.headers.chunkedTransferEncoding, isTrue);
      expect(request.contentLength, -1);
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map<String, dynamic>;
      expect((body['todos'] as List).length, 1);
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'todos': [remote.toJson()]}));
      await request.response.close();
    });
    final result = await syncTodos(TodoStoreData(
      todos: [local], syncUrl: 'http://127.0.0.1:${server.port}', syncToken: 'secret',
    ));
    await handled;
    expect(result.single.deleted, isTrue);
  });
}