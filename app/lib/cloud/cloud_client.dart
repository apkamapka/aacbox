import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'linked_box.dart';

/// Adres serwera powiadomień (supabase/functions/aacbox). Pusty = aplikacja
/// działa bez powiadomień.
const cloudUrl = String.fromEnvironment('AACBOX_SERVER', defaultValue: '');

/// Serwer nie odpowiedział albo odmówił ([code] z odpowiedzi, `offline`, `server`).
class CloudException implements Exception {
  final String code;
  const CloudException(this.code);

  @override
  String toString() => 'CloudException($code)';
}

/// Wezwanie: karta z powiadomieniem leży (albo leżała) na pudełku.
class Call {
  final String boxId;
  final String id;
  final String card;
  final String label;
  final String boxName;
  final bool test;
  final bool acked;
  final String ackedBy;
  final bool ended;
  final Duration age; // jak długo karta leży

  const Call({
    required this.boxId,
    required this.id,
    this.card = '',
    this.label = '',
    this.boxName = '',
    this.test = false,
    this.acked = false,
    this.ackedBy = '',
    this.ended = false,
    this.age = Duration.zero,
  });

  /// Dane dołączone do powiadomienia.
  static Call? fromPush(Map<String, dynamic> data) {
    final box = '${data['box'] ?? ''}', id = '${data['call'] ?? ''}';
    if (box.isEmpty || id.isEmpty) return null;
    final ack = data['type'] == 'ack';
    return Call(
      boxId: box,
      id: id,
      card: '${data['card'] ?? ''}',
      label: '${data['label'] ?? ''}',
      boxName: '${data['name'] ?? ''}',
      test: data['test'] == '1',
      acked: ack,
      ackedBy: ack ? '${data['by'] ?? ''}' : '',
    );
  }

  static Call fromServer(String boxId, Map<String, dynamic> json) => Call(
        boxId: boxId,
        id: '${json['call'] ?? ''}',
        card: '${json['card'] ?? ''}',
        label: '${json['label'] ?? ''}',
        boxName: '${json['name'] ?? ''}',
        test: json['test'] == true,
        acked: json['acked'] == true,
        ackedBy: '${json['by'] ?? ''}',
        ended: json['ended'] == true,
        age: Duration(seconds: json['seconds'] is num ? (json['seconds'] as num).toInt() : 0),
      );
}

/// Rozmowa z serwerem powiadomień: POST z JSON-em, opis w docs/protocol.md.
class CloudClient {
  CloudClient(String url) : _url = url.isEmpty ? null : Uri.parse(url);

  final Uri? _url;
  final HttpClient _http = HttpClient()..connectionTimeout = const Duration(seconds: 8);

  bool get isConfigured => _url != null;

  Future<Map<String, dynamic>> _post(LinkedBox box, Map<String, dynamic> body) async {
    final url = _url;
    if (url == null) throw const CloudException('noserver');
    final Map<String, dynamic> reply;
    try {
      final request = await _http.postUrl(url);
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode({'box': box.id, 'key': box.key, ...body})));
      final response = await request.close().timeout(const Duration(seconds: 12));
      final text = await response.transform(utf8.decoder).join().timeout(const Duration(seconds: 12));
      final decoded = jsonDecode(text);
      if (decoded is! Map<String, dynamic>) throw const CloudException('server');
      reply = decoded;
    } on CloudException {
      rethrow;
    } on FormatException {
      throw const CloudException('server'); // np. strona błędu zamiast JSON-a
    } catch (_) {
      throw const CloudException('offline'); // brak internetu, zły adres, za długo
    }
    if (reply['ok'] != true) throw CloudException('${reply['err'] ?? 'server'}');
    return reply;
  }

  /// Ten telefon ma dostawać powiadomienia. Zwraca false, gdy serwer nie ma klucza Firebase.
  Future<bool> register(
    LinkedBox box, {
    required String phoneId,
    required String pushToken,
    required String language,
    required String phoneName,
  }) async {
    final reply = await _post(box, {
      'op': 'register',
      'phone': phoneId,
      'token': pushToken,
      'lang': language,
      'name': phoneName,
    });
    return reply['fcm'] == true;
  }

  Future<void> unregister(LinkedBox box, {required String phoneId}) =>
      _post(box, {'op': 'unregister', 'phone': phoneId});

  /// Pudełko zmieniło klucz: stare dane na serwerze są niepotrzebne.
  Future<void> drop(LinkedBox box) => _post(box, {'op': 'drop'});

  /// Trwające wezwania albo to jedno [callId] (także zakończone).
  Future<List<Call>> calls(LinkedBox box, {String? callId}) async {
    final reply = await _post(box, {'op': 'calls', if (callId != null) 'call': callId});
    final list = reply['calls'];
    return [
      if (list is List)
        for (final item in list)
          if (item is Map<String, dynamic>) Call.fromServer(box.id, item),
    ];
  }

  /// „Idę”.
  Future<void> ack(LinkedBox box, {required String phoneId, required String callId}) =>
      _post(box, {'op': 'ack', 'phone': phoneId, 'call': callId});
}
