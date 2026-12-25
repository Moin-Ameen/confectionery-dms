import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Google Maps (Map Tiles API) for every map in the app: roads, streets and names everywhere in Pakistan.
/// The API key comes from the build (GitHub secret GMAPS_KEY → --dart-define). Without a key, or when Google
/// cannot be reached, the maps fall back to OpenStreetMap / Esri automatically.
class GoogleTiles {
  GoogleTiles._();
  static final GoogleTiles instance = GoogleTiles._();

  static const _key = String.fromEnvironment('GMAPS_KEY');
  static const _package = 'com.cashlifypos.confectionery_distribution';
  static const _cert = 'D81A96982B81B055FC861522D9E79F4977306AC9'; // SHA-1 of the app signing key

  /// Sent with every request so the key can be locked to this Android app in Google Cloud.
  static const headers = {'X-Android-Package': _package, 'X-Android-Cert': _cert};

  bool get hasKey => _key.isNotEmpty;

  final http.Client _client = http.Client(); // shared, never closed by a map screen

  String? _road; // session tokens
  String? _sat;
  final ValueNotifier<int> ready = ValueNotifier(0); // bumps when sessions arrive → maps rebuild

  bool get roadReady => _road != null;
  bool get satReady => _sat != null;

  /// Get (or reuse saved) sessions. Safe to call many times.
  Future<void> init() async {
    if (!hasKey) return;
    final p = await SharedPreferences.getInstance();
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    String? cached(String k) {
      final exp = p.getInt('gt:$k:exp') ?? 0;
      return exp - now > 3600 ? p.getString('gt:$k') : null; // keep 1 h margin
    }

    _road = cached('road') ?? await _create(p, 'road', {'mapType': 'roadmap', 'language': 'en-US', 'region': 'PK'});
    _sat = cached('sat') ??
        await _create(p, 'sat', {
          'mapType': 'satellite',
          'language': 'en-US',
          'region': 'PK',
          'layerTypes': ['layerRoadmap'], // road + place names on the photo (hybrid)
        });
    ready.value++;
  }

  Future<String?> _create(SharedPreferences p, String name, Map<String, dynamic> body) async {
    try {
      final res = await http
          .post(Uri.parse('https://tile.googleapis.com/v1/createSession?key=$_key'),
              headers: {...headers, 'Content-Type': 'application/json'}, body: jsonEncode(body))
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        debugPrint('Google tiles session failed ${res.statusCode}: ${res.body}');
        return null;
      }
      final m = jsonDecode(res.body) as Map<String, dynamic>;
      final s = m['session'] as String?;
      final exp = int.tryParse('${m['expiry']}') ?? 0;
      if (s != null) {
        await p.setString('gt:$name', s);
        await p.setInt('gt:$name:exp', exp);
      }
      return s;
    } catch (e) {
      debugPrint('Google tiles session error: $e');
      return null;
    }
  }

  TileLayer _layer(String session, {required int maxNative}) => TileLayer(
        urlTemplate: 'https://tile.googleapis.com/v1/2dtiles/{z}/{x}/{y}?session=$session&key=$_key',
        maxZoom: 21,
        maxNativeZoom: maxNative,
        tileProvider: NetworkTileProvider(headers: headers, httpClient: _client, silenceExceptions: true),
      );

  TileLayer? road() => _road == null ? null : _layer(_road!, maxNative: 21);
  TileLayer? satellite() => _sat == null ? null : _layer(_sat!, maxNative: 20);
}
