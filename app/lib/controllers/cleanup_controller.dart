import '../models/base_model.dart';
import '../models/order.dart';
import '../models/product.dart';
import '../models/user.dart';
import '../services/backup_service.dart';
import '../services/local_db.dart';
import 'auth_controller.dart';
import 'base_controller.dart';
import 'inventory_controller.dart';
import 'sync_controller.dart';

/// What can be cleaned (owner only).
enum CleanupMode { range, user, resetTransactions, resetAll, single }

/// Transaction groups for date-range cleanup.
class CleanupCat {
  static const orders = 'orders'; // orders, invoices, counter sales (+ their load sheets, recoveries, khata, stock)
  static const previous = 'previous'; // previous (old) bills
  static const recovery = 'recovery'; // wasooli slips + recoveries
  static const returns = 'returns';
  static const purchases = 'purchases';
  static const adjust = 'adjust'; // stock adjustments
  static const expenses = 'expenses'; // manual vouchers / expenses
  static const gps = 'gps'; // GPS pings + alerts
  static const logs = 'logs'; // activity log
  static const all = [orders, previous, recovery, returns, purchases, adjust, expenses, gps, logs];
  static const titles = {
    orders: 'Orders, invoices & counter sales',
    previous: 'Previous (old) bills',
    recovery: 'Recoveries & wasooli slips',
    returns: 'Sale returns',
    purchases: 'Purchases & supplier payments',
    adjust: 'Stock adjustments',
    expenses: 'Expenses & manual vouchers',
    gps: 'GPS tracking & alerts',
    logs: 'Activity log',
  };
}

class CleanupRequest {
  final CleanupMode mode;
  final DateTime? from, to;
  final Set<String> cats;
  final String userId; // user mode
  final bool deleteUser; // user mode: delete the user account too
  final String singleCol, singleId; // single mode (shops / products / routes / users / companies / schemes)
  final bool keepStock; // resetTransactions: keep today's stock as opening stock
  const CleanupRequest({
    required this.mode,
    this.from,
    this.to,
    this.cats = const {},
    this.userId = '',
    this.deleteUser = false,
    this.singleCol = '',
    this.singleId = '',
    this.keepStock = true,
  });
}

/// Everything one cleanup will delete (linked records included) – shown as a preview first.
class CleanupPlan {
  final CleanupRequest req;
  final Map<String, Set<String>> ids = {};
  final List<String> notes = [];
  String? blocked; // reason the cleanup is not allowed
  Map<String, int> openingStock = {}; // '<productId>|<location>' -> qty (keepStock)
  CleanupPlan(this.req);

  bool add(String col, String id) => (ids[col] ??= <String>{}).add(id);
  bool has(String col, String id) => ids[col]?.contains(id) ?? false;
  int count(String col) => ids[col]?.length ?? 0;
  int get total => ids.values.fold(0, (s, v) => s + v.length);

  static const colTitles = {
    Col.orders: 'Orders / invoices',
    Col.loadSheets: 'Load sheets',
    Col.recoveries: 'Recovery entries',
    Col.slips: 'Wasooli slips',
    Col.returns: 'Sale returns',
    Col.purchases: 'Purchases',
    Col.vouchers: 'Khata / account entries',
    Col.stockMoves: 'Stock movements',
    Col.pings: 'GPS points',
    Col.alerts: 'GPS alerts',
    Col.logs: 'Activity log entries',
    Col.users: 'Users',
    Col.shops: 'Shops',
    Col.products: 'Products',
    Col.routes: 'Routes',
    Col.companies: 'Companies',
    Col.schemes: 'Schemes',
  };

  /// e.g. ["Orders / invoices: 120", "Khata / account entries: 260", ...]
  List<String> get lines => [
        for (final e in ids.entries)
          if (e.value.isNotEmpty) '${colTitles[e.key] ?? e.key}: ${e.value.length}',
      ];
}

/// One deleted record (kept forever; numbers are never reused).
class DeletedRecord {
  final String col, refId, label, byName, reason;
  final DateTime at;
  DeletedRecord(this.col, this.refId, this.label, this.byName, this.reason, this.at);
}

/// Owner-only data cleanup: preview → owner password + "DELETE" → server backup → delete + sync.
class CleanupController extends BaseController {
  final InventoryController inv;
  final SyncController sync;
  CleanupController(this.inv, this.sync);

  // ---------------- helpers ----------------
  DateTime? _date(Map<String, dynamic> m) {
    for (final k in const ['date', 'time', 'from', 'submittedAt', 'day']) {
      final v = m[k];
      if (v == null) continue;
      if (v is int) return DateTime.fromMillisecondsSinceEpoch(v);
      final d = DateTime.tryParse('$v');
      if (d != null) return d;
    }
    return null;
  }

  bool _inRange(Map<String, dynamic> m, CleanupRequest r) {
    final d = _date(m);
    if (d == null) return false;
    final from = r.from == null ? null : DateTime(r.from!.year, r.from!.month, r.from!.day);
    final to = r.to == null ? null : DateTime(r.to!.year, r.to!.month, r.to!.day).add(const Duration(days: 1));
    return (from == null || !d.isBefore(from)) && (to == null || d.isBefore(to));
  }

  Iterable<Map<String, dynamic>> _all(String col) => db.all(col);

  void _refLinked(CleanupPlan p, String refId) {
    for (final v in _all(Col.vouchers)) {
      if (toS(v['refId']) == refId) p.add(Col.vouchers, toS(v['id']));
    }
    for (final m in _all(Col.stockMoves)) {
      if (toS(m['refId']) == refId) p.add(Col.stockMoves, toS(m['id']));
    }
  }

  void _addOrder(CleanupPlan p, String id) {
    if (!p.add(Col.orders, id)) return;
    _refLinked(p, id);
    for (final r in _all(Col.recoveries)) {
      if (toS(r['orderId']) == id) {
        final slip = toS(r['slipId']);
        if (slip.isNotEmpty) {
          _addSlip(p, slip);
        } else {
          p.add(Col.recoveries, toS(r['id']));
        }
      }
    }
    for (final ls in _all(Col.loadSheets)) {
      final ids = (ls['orderIds'] as List? ?? const []).map((e) => '$e');
      if (ids.contains(id)) _addLoadSheet(p, toS(ls['id']));
    }
  }

  void _addLoadSheet(CleanupPlan p, String id) {
    if (!p.add(Col.loadSheets, id)) return;
    _refLinked(p, id);
    final ls = db.get(Col.loadSheets, id);
    for (final o in (ls?['orderIds'] as List? ?? const [])) {
      _addOrder(p, '$o');
    }
  }

  void _addSlip(CleanupPlan p, String id) {
    if (!p.add(Col.slips, id)) return;
    _refLinked(p, id);
    for (final r in _all(Col.recoveries)) {
      if (toS(r['slipId']) == id) p.add(Col.recoveries, toS(r['id']));
    }
  }

  void _addRef(CleanupPlan p, String col, String id) {
    if (!p.add(col, id)) return;
    _refLinked(p, id);
  }

  void _addAdjustMove(CleanupPlan p, Map<String, dynamic> m) {
    final ref = toS(m['refId']);
    p.add(Col.stockMoves, toS(m['id']));
    if (ref.isNotEmpty) _refLinked(p, ref);
  }

  // ---------------- preview ----------------
  CleanupPlan preview(CleanupRequest r) {
    final p = CleanupPlan(r);
    switch (r.mode) {
      case CleanupMode.range:
        _range(p, r);
      case CleanupMode.user:
        _user(p, r);
      case CleanupMode.resetTransactions:
        _resetTransactions(p);
      case CleanupMode.resetAll:
        _resetTransactions(p);
        _resetMasters(p);
      case CleanupMode.single:
        _single(p, r);
    }
    if (p.blocked == null && p.total == 0) p.notes.add('Nothing found to delete.');
    return p;
  }

  void _range(CleanupPlan p, CleanupRequest r) {
    final c = r.cats;
    if (c.contains(CleanupCat.orders) || c.contains(CleanupCat.previous)) {
      for (final o in _all(Col.orders)) {
        final prev = o['previous'] == true;
        if ((prev && !c.contains(CleanupCat.previous)) || (!prev && !c.contains(CleanupCat.orders))) continue;
        if (_inRange(o, r)) _addOrder(p, toS(o['id']));
      }
    }
    if (c.contains(CleanupCat.recovery)) {
      for (final s in _all(Col.slips)) {
        if (_inRange(s, r)) _addSlip(p, toS(s['id']));
      }
      for (final x in _all(Col.recoveries)) {
        if (toS(x['slipId']).isEmpty && _inRange(x, r)) p.add(Col.recoveries, toS(x['id']));
      }
    }
    if (c.contains(CleanupCat.returns)) {
      for (final x in _all(Col.returns)) {
        if (_inRange(x, r)) _addRef(p, Col.returns, toS(x['id']));
      }
    }
    if (c.contains(CleanupCat.purchases)) {
      for (final x in _all(Col.purchases)) {
        if (_inRange(x, r)) _addRef(p, Col.purchases, toS(x['id']));
      }
    }
    if (c.contains(CleanupCat.adjust)) {
      for (final m in _all(Col.stockMoves)) {
        if (toS(m['type']) == 'adjust' && _inRange(m, r)) _addAdjustMove(p, m);
      }
    }
    if (c.contains(CleanupCat.expenses)) {
      for (final v in _all(Col.vouchers)) {
        if (v['auto'] == false && _inRange(v, r)) p.add(Col.vouchers, toS(v['id']));
      }
    }
    if (c.contains(CleanupCat.gps)) {
      for (final x in _all(Col.pings)) {
        if (_inRange(x, r)) p.add(Col.pings, toS(x['id']));
      }
      for (final x in _all(Col.alerts)) {
        if (_inRange(x, r)) p.add(Col.alerts, toS(x['id']));
      }
    }
    if (c.contains(CleanupCat.logs)) {
      for (final x in _all(Col.logs)) {
        if (_inRange(x, r)) p.add(Col.logs, toS(x['id']));
      }
    }
    if (_crossesLinks(p)) {
      p.notes.add('Linked records outside the dates (load sheets, slips, khata entries) are included so khata & stock stay correct.');
    }
  }

  bool _crossesLinks(CleanupPlan p) => p.count(Col.loadSheets) > 0 || p.count(Col.slips) > 0;

  void _user(CleanupPlan p, CleanupRequest r) {
    final id = r.userId;
    final u = db.get(Col.users, id);
    if (u == null) {
      p.blocked = 'User not found';
      return;
    }
    if (toS(u['role']) == UserRole.owner.name) {
      p.blocked = 'The owner account cannot be cleaned or deleted';
      return;
    }
    for (final o in _all(Col.orders)) {
      if (toS(o['bookerId']) == id || toS(o['salesmanId']) == id) _addOrder(p, toS(o['id']));
    }
    for (final s in _all(Col.slips)) {
      if (toS(s['salesmanId']) == id) _addSlip(p, toS(s['id']));
    }
    for (final x in _all(Col.recoveries)) {
      if (toS(x['salesmanId']) == id && toS(x['slipId']).isEmpty) p.add(Col.recoveries, toS(x['id']));
    }
    for (final x in _all(Col.returns)) {
      if (toS(x['userId']) == id) _addRef(p, Col.returns, toS(x['id']));
    }
    for (final ls in _all(Col.loadSheets)) {
      if (toS(ls['salesmanId']) == id) _addLoadSheet(p, toS(ls['id']));
    }
    for (final x in _all(Col.pings)) {
      if (toS(x['userId']) == id) p.add(Col.pings, toS(x['id']));
    }
    for (final x in _all(Col.alerts)) {
      if (toS(x['userId']) == id) p.add(Col.alerts, toS(x['id']));
    }
    for (final x in _all(Col.logs)) {
      if (toS(x['userId']) == id) p.add(Col.logs, toS(x['id']));
    }
    if (r.deleteUser) {
      if (id == Session.userId) {
        p.blocked = 'You cannot delete your own account';
        return;
      }
      p.add(Col.users, id);
    }
    // van stock of a deleted salesman would be lost
    if (r.deleteUser) {
      final van = inv.products.where((pr) => inv.qty(pr.id, StockLoc.van(id)) > 0).length;
      if (van > 0) p.notes.add('This user still has stock on the van ($van products) – load it back before deleting.');
    }
  }

  static const _txCols = [
    Col.orders, Col.loadSheets, Col.returns, Col.recoveries, Col.slips, Col.vouchers,
    Col.stockMoves, Col.purchases, Col.pings, Col.alerts, Col.logs,
  ];

  void _resetTransactions(CleanupPlan p) {
    if (p.req.keepStock && p.req.mode == CleanupMode.resetTransactions) {
      for (final pr in inv.products) {
        for (final loc in inv.locations) {
          final q = inv.qty(pr.id, loc);
          if (q > 0) p.openingStock['${pr.id}|$loc'] = q;
        }
      }
      if (p.openingStock.isNotEmpty) {
        p.notes.add('Current stock of ${p.openingStock.length} product/locations will be saved again as opening stock.');
      }
    }
    for (final col in _txCols) {
      for (final m in _all(col)) {
        p.add(col, toS(m['id']));
      }
    }
  }

  void _resetMasters(CleanupPlan p) {
    for (final col in const [Col.shops, Col.products, Col.routes, Col.companies, Col.schemes]) {
      for (final m in _all(col)) {
        p.add(col, toS(m['id']));
      }
    }
    for (final u in _all(Col.users)) {
      if (toS(u['role']) != UserRole.owner.name) p.add(Col.users, toS(u['id']));
    }
    p.notes.add('Only owner accounts, the chart of accounts and settings are kept.');
  }

  void _single(CleanupPlan p, CleanupRequest r) {
    final col = r.singleCol, id = r.singleId;
    final m = db.get(col, id);
    if (m == null) {
      p.blocked = 'Record not found';
      return;
    }
    int ordersWith(bool Function(Map<String, dynamic>) f) => _all(Col.orders).where(f).length;
    switch (col) {
      case Col.shops:
        final n = ordersWith((o) => toS(o['shopId']) == id);
        final khata = _all(Col.vouchers).any((v) => (v['lines'] as List? ?? const []).any((l) => l is Map && toS(l['partyId']) == id));
        if (n > 0 || khata) {
          p.blocked = 'This shop has $n orders / khata entries. Delete them first (date range or user cleanup), or make the shop inactive.';
          return;
        }
      case Col.products:
        final moves = _all(Col.stockMoves).any((s) => toS(s['productId']) == id);
        final used = ordersWith((o) => (o['items'] as List? ?? const []).any((i) => i is Map && toS(i['productId']) == id));
        if (moves || used > 0) {
          p.blocked = 'This product has stock entries or is on $used orders. Delete those first, or make the product inactive.';
          return;
        }
      case Col.routes:
        final shops = _all(Col.shops).where((s) => toS(s['routeId']) == id).length;
        if (shops > 0) {
          p.blocked = '$shops shops are on this route. Move or delete them first.';
          return;
        }
      case Col.users:
        if (toS(m['role']) == UserRole.owner.name) {
          p.blocked = 'The owner account cannot be deleted';
          return;
        }
        final n = ordersWith((o) => toS(o['bookerId']) == id || toS(o['salesmanId']) == id);
        if (n > 0) {
          p.blocked = 'This user has $n orders. Use "One user\'s data" to delete his data with the account.';
          return;
        }
      case Col.companies:
        final n = _all(Col.products).where((x) => toS(x['companyId']) == id).length;
        if (n > 0) {
          p.blocked = '$n products belong to this company. Delete or move them first.';
          return;
        }
    }
    p.add(col, id);
  }

  // ---------------- deleted records (searchable forever) ----------------
  static const _logged = {Col.orders, Col.returns, Col.purchases, Col.loadSheets, Col.slips, Col.shops, Col.products, Col.users, Col.routes};

  (String, String) _labelOf(String col, Map<String, dynamic> m) {
    final no = toI(m['no']);
    switch (col) {
      case Col.orders:
        final o = SaleOrder.fromMap(m);
        final shop = toS(db.get(Col.shops, o.shopId)?['name']);
        final parts = <String>[
          if (o.previous) o.invoiceLabel else 'Order #${o.no}',
          if (!o.previous && o.invoiceNo > 0) o.invoiceLabel,
          if (shop.isNotEmpty) shop,
          'Rs ${o.net.toStringAsFixed(0)}',
        ];
        final search = [
          'order', '#${o.no}', '${o.no}', if (o.invoiceNo > 0) ...[o.invoiceLabel, '${o.invoiceNo}'],
          if (o.oldBillNo.isNotEmpty) o.oldBillNo, shop,
        ].join(' ');
        return (parts.join(' · '), search);
      case Col.returns:
        return ('Return #$no', 'return #$no $no');
      case Col.purchases:
        return ('Purchase #$no', 'purchase #$no $no');
      case Col.loadSheets:
        return ('Load sheet #$no', 'load sheet #$no $no');
      case Col.slips:
        return ('Wasooli slip ${toS(m['day'])}', 'slip wasooli ${toS(m['day'])}');
      default:
        final name = toS(m['name']).isNotEmpty ? toS(m['name']) : toS(m['username']);
        return ('${CleanupPlan.colTitles[col] ?? col}: $name', name);
    }
  }

  List<DeletedRecord> deletedRecords({String q = ''}) {
    final s = q.trim().toLowerCase();
    final list = <DeletedRecord>[];
    final field = Session.user?.role.isField ?? false;
    for (final m in _all(Col.deletedLog)) {
      // a booker sees only his own deleted bills
      if (field && !((m['owners'] as List? ?? const []).contains(Session.userId))) continue;
      if (s.isNotEmpty && !'${toS(m['label'])} ${toS(m['search'])}'.toLowerCase().contains(s)) continue;
      list.add(DeletedRecord(
        toS(m['col']),
        toS(m['refId']),
        toS(m['label']),
        toS(m['byName']),
        toS(m['reason']),
        DateTime.tryParse(toS(m['at'])) ?? DateTime(2000),
      ));
    }
    list.sort((a, b) => b.at.compareTo(a.at));
    return list;
  }

  // ---------------- run ----------------
  String? checkOwner(String password) {
    final u = Session.user;
    if (u == null || u.role != UserRole.owner) return 'Only the owner can delete data';
    if (u.passwordHash != hashPassword(password)) return 'Wrong password';
    return null;
  }

  /// Online only: sync → server backup → write deleted-records → delete → sync.
  Future<String?> execute(CleanupPlan p, {required String password, required String reason, void Function(String)? progress}) async {
    final err = checkOwner(password);
    if (err != null) return err;
    if (p.blocked != null) return p.blocked;
    if (p.total == 0) return 'Nothing to delete';
    progress?.call('Syncing…');
    if (!await sync.syncNow()) return 'Internet is needed to delete data (so the server and all phones are cleaned together)';
    progress?.call('Taking a safety backup…');
    final bErr = await BackupService.instance.runNow();
    if (bErr != null) return 'Backup failed – nothing was deleted. $bErr';

    // the plan was built before sync – rebuild so records that just arrived are included
    final fresh = preview(p.req);
    if (fresh.blocked != null) return fresh.blocked;

    progress?.call('Deleting…');
    final me = Session.user!;
    final now = DateTime.now().toIso8601String();
    final batch = newId();
    for (final e in fresh.ids.entries) {
      final col = e.key;
      for (final id in e.value) {
        final m = db.get(col, id);
        if (m != null && _logged.contains(col)) {
          final (label, search) = _labelOf(col, m);
          await db.put(Col.deletedLog, {
            'id': 'del-$col-$id',
            'col': col,
            'refId': id,
            'label': label,
            'search': search,
            'byId': me.id,
            'byName': me.name,
            'reason': reason,
            'at': now,
            'batch': batch,
            if (col == Col.orders) 'owners': [toS(m['bookerId']), toS(m['salesmanId'])],
          });
        }
        await db.delete(col, id);
      }
    }
    if (fresh.openingStock.isNotEmpty) {
      progress?.call('Saving opening stock…');
      for (final e in fresh.openingStock.entries) {
        final parts = e.key.split('|');
        await inv.receive(parts[0], parts[1], e.value, 'opening', 'reset-$batch', note: 'Opening stock after reset');
      }
    }
    await db.put(Col.logs, {
      'id': newId(),
      'userId': me.id,
      'action': 'deleted',
      'entity': 'Data cleanup',
      'refId': batch,
      'details': '${fresh.req.mode.name}: ${fresh.lines.join(', ')}${reason.isEmpty ? '' : ' – $reason'}',
      'time': now,
    });
    progress?.call('Sending to server…');
    await sync.syncNow();
    changed();
    return null;
  }

  /// Owner: invoices become INV-0001 … in date order (server side), then sync.
  Future<String?> renumberInvoices({required String password}) async {
    final err = checkOwner(password);
    if (err != null) return err;
    if (!await sync.syncNow()) return 'Internet is needed';
    final r = await BackupService.instance.renumberInvoices(username: Session.user!.username, password: password);
    if (r != null) return r;
    await sync.syncNow();
    changed();
    return null;
  }

  /// Owner restores a server backup (server checks the owner password again).
  Future<String?> restore(BackupFile f, {required String password}) async {
    final err = checkOwner(password);
    if (err != null) return err;
    final r = await BackupService.instance.restore(f, username: Session.user!.username, password: password);
    if (r != null) return r;
    await sync.syncNow();
    changed();
    return null;
  }
}
