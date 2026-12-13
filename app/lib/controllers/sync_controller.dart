import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';

import '../config/app_config.dart';
import '../services/local_db.dart';
import '../services/settings_service.dart';
import '../services/sync_service.dart';
import 'base_controller.dart';

class SyncController extends BaseController with WidgetsBindingObserver {
  final _sync = SyncService.instance;
  final _s = SettingsService.instance;

  bool online = false;
  bool syncing = false;
  int pendingChanges = 0;
  String lastMessage = '';
  Timer? _timer;
  Timer? _debounce;
  bool _foreground = true;
  DateTime _lastRun = DateTime.fromMillisecondsSinceEpoch(0);
  StreamSubscription<List<ConnectivityResult>>? _sub;

  /// Called after new data arrived from the server (e.g. GPS alert notifications).
  void Function()? onPulled;

  bool get configured => _sync.configured;
  DateTime? get lastSyncAt => _s.lastSyncAt;

  Future<void> start() async {
    final r = await Connectivity().checkConnectivity();
    online = !r.contains(ConnectivityResult.none);
    _sub = Connectivity().onConnectivityChanged.listen((res) {
      final was = online;
      online = !res.contains(ConnectivityResult.none);
      notifyListeners();
      if (!was && online) syncNow(); // back online → push offline work
    });
    // Fast sync: a local change is pushed ~2.5 s later (several quick edits go together),
    // the app checks the server every 30 s while open, and at once when it comes back to the screen.
    LocalDb.onLocalChange = _scheduleSoon;
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(AppConfig.fastSyncInterval, (_) {
      final idle = DateTime.now().difference(_lastRun);
      if (!online) return;
      if (_foreground || idle >= AppConfig.syncInterval) syncNow();
    });
    await refreshPending();
    if (online) syncNow();
  }

  void _scheduleSoon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 2500), () {
      if (online) {
        syncNow();
      } else {
        refreshPending();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground && online && DateTime.now().difference(_lastRun) > const Duration(seconds: 5)) syncNow();
  }

  Future<void> refreshPending() async {
    pendingChanges = await LocalDb.instance.dirtyCount();
    notifyListeners();
  }

  Future<bool>? _current;

  /// Runs a sync (or joins the one already running). Returns true on success.
  Future<bool> syncNow() => _current ??= _run().whenComplete(() => _current = null);

  Future<bool> _run() async {
    if (!configured) {
      lastMessage = 'Offline mode – server not configured';
      await refreshPending();
      return false;
    }
    syncing = true;
    notifyListeners();
    _lastRun = DateTime.now();
    var r = await _sync.syncNow();
    // something changed on this phone while we were syncing → send it now too
    if (r.ok && await LocalDb.instance.dirtyCount() > 0) {
      final r2 = await _sync.syncNow();
      r = SyncResult(r2.ok, r.pushed + r2.pushed, r.pulled + r2.pulled, r2.message);
    }
    syncing = false;
    lastMessage = r.ok ? 'Synced: ${r.pushed} sent, ${r.pulled} received' : r.message;
    await refreshPending();
    if (r.pulled > 0) {
      BaseController.notifyAll();
      onPulled?.call();
    }
    notifyListeners();
    return r.ok;
  }

  void saveServer(String url, String token) {
    _s.apiBaseUrl = url;
    _s.apiToken = token;
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _debounce?.cancel();
    _sub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    if (LocalDb.onLocalChange == _scheduleSoon) LocalDb.onLocalChange = null;
    super.dispose();
  }
}
