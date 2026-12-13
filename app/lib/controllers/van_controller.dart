import '../models/base_model.dart';
import '../models/order.dart';
import '../models/product.dart';
import '../models/user.dart';
import '../models/van.dart';
import '../services/local_db.dart';
import 'accounts_controller.dart';
import 'base_controller.dart';
import 'inventory_controller.dart';
import 'order_controller.dart';

/// One product line of a van trip.
class VanLine {
  final Product product;
  final int loaded, sold;
  final int? returned; // counted at closing (null = not counted yet)
  VanLine(this.product, this.loaded, this.sold, this.returned);
  int get shouldRemain => loaded - sold;
  int get short => returned == null ? 0 : shouldRemain - returned!; // + short, - excess
}

class VanSummary {
  final VanTrip trip;
  final List<VanLine> lines;
  final List<SaleOrder> sales;
  VanSummary(this.trip, this.lines, this.sales);

  double get saleTotal => sales.fold(0.0, (s, o) => s + o.net);
  /// Cash with the salesman = cash part of every van sale (bank receipts went straight to the bank).
  double get cash => sales.fold(0.0, (s, o) => s + (o.vanCash ? o.paidNow : 0));
  double get bank => sales.fold(0.0, (s, o) => s + (o.vanCash ? 0 : o.paidNow));
  double get credit => sales.fold(0.0, (s, o) => s + (o.net - o.paidNow).clamp(0, double.infinity).toDouble());
  int get shortPieces => lines.fold(0, (s, l) => s + (l.short > 0 ? l.short : 0));
  double get shortValue => lines.fold(0.0, (s, l) => s + (l.short > 0 ? l.short * l.product.costPrice : 0));
}

class VanController extends BaseController {
  final InventoryController inv;
  final OrderController orders;
  final AccountsController accounts;
  VanController(this.inv, this.orders, this.accounts);

  List<VanTrip> get trips {
    final l = db.all(Col.vanTrips).map(VanTrip.fromMap).toList();
    l.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return l;
  }

  /// Field user sees only his own trips.
  List<VanTrip> get visibleTrips {
    final u = Session.user;
    if (u == null) return [];
    if (u.role.isField) return trips.where((t) => t.userId == u.id).toList();
    return trips;
  }

  VanTrip? trip(String id) {
    final m = db.get(Col.vanTrips, id);
    return m == null ? null : VanTrip.fromMap(m);
  }

  /// The open trip of a van salesman (one at a time).
  VanTrip? openTrip(String userId) {
    for (final t in trips) {
      if (t.userId == userId && t.status == VanStatus.open) return t;
    }
    return null;
  }

  VanSummary summary(VanTrip t) {
    final sales = orders.vanSales(t.id);
    final sold = <String, int>{};
    for (final o in sales) {
      for (final i in o.items) {
        sold[i.productId] = (sold[i.productId] ?? 0) + i.qty + i.freeQty;
      }
    }
    final loaded = t.loaded;
    final ids = {...loaded.keys, ...sold.keys};
    final lines = <VanLine>[
      for (final id in ids)
        if (inv.product(id) != null)
          VanLine(inv.product(id)!, loaded[id] ?? 0, sold[id] ?? 0,
              t.status == VanStatus.open ? null : (t.returned[id] ?? 0)),
    ]..sort((a, b) => a.product.name.toLowerCase().compareTo(b.product.name.toLowerCase()));
    return VanSummary(t, lines, sales);
  }

  // ---------------- Morning: load ----------------
  /// Office loads the van from the warehouse (adds to today's open trip, or starts one).
  Future<String?> load(String userId, Map<String, int> qty) async {
    final lines = qty.entries.where((e) => e.value > 0).toList();
    if (lines.isEmpty) return 'Add at least one product';
    // stock check: warehouse minus invoices waiting dispatch
    final held = orders.committed({OrderStatus.invoiced});
    final short = <String>[];
    for (final e in lines) {
      final p = inv.product(e.key);
      final free = inv.warehouseQty(e.key) - (held[e.key] ?? 0);
      if (p != null && e.value > free) short.add('${p.name}: only ${p.packLabel(free < 0 ? 0 : free)}');
    }
    if (short.isNotEmpty) return 'Not enough stock in warehouse:\n${short.join('\n')}';

    var t = openTrip(userId);
    if (t == null) {
      t = VanTrip(id: newId(), no: db.nextNo(Col.vanTrips), userId: userId, day: dayKey(DateTime.now()));
    }
    final now = DateTime.now();
    for (final e in lines) {
      await inv.transfer(e.key, StockLoc.warehouse, StockLoc.van(userId), e.value, 'vanLoad', t.id, note: 'Van load ${t.label}');
      t.loads.add(VanLoad(e.key, e.value, now, Session.userId));
    }
    await db.put(Col.vanTrips, t.toMap());
    await log('loaded', 'Van', refId: t.id, details: '${t.label} ${lines.length} products');
    changed();
    return null;
  }

  // ---------------- Evening: closing ----------------
  /// Van salesman counts what is left and the cash in hand, then submits.
  Future<String?> submitClosing(VanTrip t, Map<String, int> returned, double cashHanded) async {
    if (t.status != VanStatus.open) return 'Closing already submitted';
    t.returned = {for (final e in returned.entries) if (e.value >= 0) e.key: e.value};
    t.cashHanded = cashHanded;
    t.status = VanStatus.closing;
    t.submittedAt = DateTime.now();
    await db.put(Col.vanTrips, t.toMap());
    await log('submitted', 'Van closing', refId: t.id, details: '${t.label} cash ${cashHanded.toStringAsFixed(0)}');
    changed();
    return null;
  }

  /// Office sends it back for correction.
  Future<String?> reopen(VanTrip t) async {
    if (t.status != VanStatus.closing) return 'Only a submitted closing can be reopened';
    t.status = VanStatus.open;
    await db.put(Col.vanTrips, t.toMap());
    await log('reopened', 'Van closing', refId: t.id, details: t.label);
    changed();
    return null;
  }

  /// Cashier / admin: counts cash, checks stock → remaining stock back to warehouse, short / excess booked.
  Future<String?> approveClosing(VanTrip t, double cashReceived, {String note = ''}) async {
    if (t.status != VanStatus.closing) return 'Van salesman has not submitted the closing yet';
    final sum = summary(t);
    final van = StockLoc.van(t.userId);
    for (final l in sum.lines) {
      final back = l.returned ?? 0;
      final inVan = inv.qty(l.product.id, van);
      // match the van to what was really counted (short = loss, excess = found)
      final delta = back - inVan;
      if (delta != 0) {
        await inv.adjust(l.product.id, van, delta, 'Van closing ${t.label} ${delta < 0 ? 'short' : 'excess'}');
      }
      if (back > 0) {
        await inv.transfer(l.product.id, van, StockLoc.warehouse, back, 'vanUnload', t.id, note: 'Van unload ${t.label}');
      }
    }
    await accounts.postVanSettlement(
      refId: t.id,
      salesmanId: t.userId,
      expected: sum.cash,
      received: cashReceived,
      narration: 'Van closing ${t.label} ${t.day}',
    );
    t.cashReceived = cashReceived;
    t.note = note;
    t.status = VanStatus.closed;
    t.approvedBy = Session.userId;
    t.closedAt = DateTime.now();
    await db.put(Col.vanTrips, t.toMap());
    final diff = sum.cash - cashReceived;
    await log('approved', 'Van closing', refId: t.id,
        details: '${t.label} sale ${sum.saleTotal.toStringAsFixed(0)} cash ${cashReceived.toStringAsFixed(0)}'
            '${diff.abs() > 0.5 ? (diff > 0 ? ' short ${diff.toStringAsFixed(0)}' : ' excess ${(-diff).toStringAsFixed(0)}') : ''}');
    changed();
    return null;
  }
}
