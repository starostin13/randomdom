import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';

import 'todo_logic.dart';
import 'todo_models.dart';

class SyncSettingsException extends FormatException {
  const SyncSettingsException() : super('Укажите корректный URL сервера и ключ синхронизации');
}

Uri? parseSyncSettings(String url, String token) {
  final value = url.trim();
  if (value.isEmpty) return null;
  final uri = Uri.tryParse(value);
  if (uri == null || !uri.hasAuthority || uri.host.isEmpty ||
      !['http', 'https'].contains(uri.scheme) || uri.userInfo.isNotEmpty ||
      uri.hasQuery || uri.hasFragment || token.isEmpty) {
    throw const SyncSettingsException();
  }
  try {
    if (uri.port < 1 || uri.port > 65535) throw const FormatException();
  } on FormatException {
    throw const SyncSettingsException();
  }
  return uri;
}

Future<List<TodoItem>> syncTodos(
  TodoStoreData store, {
  Future<List<ConnectivityResult>> Function()? checkConnectivity,
  HttpClient? client,
  bool? isAndroid,
}) async {
  final url = store.syncUrl.trim();
  final uri = parseSyncSettings(url, store.syncToken);
  if (uri == null) {
    return store.todos;
  }
  if ((isAndroid ?? Platform.isAndroid) && store.syncWifiOnly) {
    final connections = await (checkConnectivity ?? Connectivity().checkConnectivity)();
    if (!connections.contains(ConnectivityResult.wifi)) {
      throw StateError('Для этого сервера требуется подключение по Wi-Fi');
    }
  }
  final http = client ?? HttpClient();
  try {
    final path = uri.path.endsWith('/') ? '${uri.path}sync' : '${uri.path}/sync';
    final request = await http.postUrl(uri.replace(path: path)).timeout(const Duration(seconds: 15));
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${store.syncToken}');
    request.write(jsonEncode({'todos': store.todos.map((todo) => todo.toJson()).toList()}));
    final response = await request.close().timeout(const Duration(seconds: 15));
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('Ошибка синхронизации: HTTP ${response.statusCode}');
    }
    final body = await utf8.decoder.bind(response).join().timeout(const Duration(seconds: 15));
    final json = jsonDecode(body) as Map<String, dynamic>;
    final remote = (json['todos'] as List<dynamic>)
        .map((item) => TodoItem.fromJson(item as Map<String, dynamic>))
        .toList();
    return mergeSyncedTodos(store.todos, remote);
  } finally {
    if (client == null) {
      http.close(force: true);
    }
  }
}