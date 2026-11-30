import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/base_model.dart';
import 'settings_service.dart';

/// Product photos: picked & compressed on the phone, cached locally, uploaded to the server
/// (PUT /api/files/:id) when online, downloaded on other phones on first view.
class ImageService {
  ImageService._();
  static final ImageService instance = ImageService._();

  final _s = SettingsService.instance;
  final Map<String, Future<File?>> _pending = {};
  static const _queueKey = 'imageUploadQueue';

  Future<Directory> _dir() async {
    final d = Directory('${(await getApplicationDocumentsDirectory()).path}/product_images');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  Future<File> _path(String id) async => File('${(await _dir()).path}/$id.jpg');

  String _url(String path) {
    var base = _s.apiBaseUrl;
    if (base.endsWith('/')) base = base.substring(0, base.length - 1);
    return '$base$path';
  }

  Map<String, String> get _headers => {if (_s.apiToken.isNotEmpty) 'Authorization': 'Bearer ${_s.apiToken}'};

  /// Camera or gallery → small JPEG saved on the phone; returns the new image id (or null if cancelled).
  Future<String?> pick({required bool camera}) async {
    final x = await ImagePicker().pickImage(
      source: camera ? ImageSource.camera : ImageSource.gallery,
      maxWidth: 700,
      maxHeight: 700,
      imageQuality: 70,
    );
    if (x == null) return null;
    final id = newId();
    final f = await _path(id);
    await f.writeAsBytes(await x.readAsBytes());
    await _enqueue(id);
    uploadPending(); // fire & forget; retried on every sync
    return id;
  }

  /// Local file for an image id; downloads it from the server the first time.
  Future<File?> file(String id) {
    if (id.isEmpty) return Future.value(null);
    return _pending.putIfAbsent(id, () => _load(id)).then((f) {
      if (f == null) _pending.remove(id); // allow retry later
      return f;
    });
  }

  Future<File?> _load(String id) async {
    final f = await _path(id);
    if (await f.exists() && await f.length() > 0) return f;
    if (_s.apiBaseUrl.isEmpty) return null;
    try {
      final res = await http.get(Uri.parse(_url('/api/files/$id')), headers: _headers).timeout(const Duration(seconds: 30));
      if (res.statusCode != 200 || res.bodyBytes.isEmpty) return null;
      await f.writeAsBytes(res.bodyBytes);
      return f;
    } catch (_) {
      return null;
    }
  }

  Future<void> _enqueue(String id) async {
    final p = await SharedPreferences.getInstance();
    final q = p.getStringList(_queueKey) ?? [];
    if (!q.contains(id)) q.add(id);
    await p.setStringList(_queueKey, q);
  }

  bool _uploading = false;

  /// Uploads photos taken offline. Called on every sync.
  Future<void> uploadPending() async {
    if (_uploading || _s.apiBaseUrl.isEmpty) return;
    _uploading = true;
    try {
      final p = await SharedPreferences.getInstance();
      final q = List<String>.from(p.getStringList(_queueKey) ?? []);
      for (final id in List<String>.from(q)) {
        final f = await _path(id);
        if (!await f.exists()) {
          q.remove(id);
          continue;
        }
        final res = await http
            .put(Uri.parse(_url('/api/files/$id')),
                headers: {..._headers, 'Content-Type': 'image/jpeg'}, body: await f.readAsBytes())
            .timeout(const Duration(seconds: 60));
        if (res.statusCode == 200) q.remove(id);
      }
      await p.setStringList(_queueKey, q);
    } catch (_) {
      // offline – try again next sync
    } finally {
      _uploading = false;
    }
  }
}
