import '../config/app_config.dart';
import '../models/base_model.dart';
import '../models/order.dart';
import '../models/recovery.dart';
import '../models/tracking.dart';
import '../services/local_db.dart';
import 'accounts_controller.dart';
import 'base_controller.dart';
import 'shop_controller.dart';
import 'tracking_controller.dart';

class SlipSummary {
  final RecoverySlip slip;
  final List<Recovery> lines;
  SlipSummary(this.slip, this.lines);

  int get bills => lines.length;
  double get totalBill => lines.fold(0, (s, r) => s + r.billAmount);
  double get totalRecovered => lines.fold(0, (s, r) => s + r.amount);
  /// Early payment discounts given on this slip (not cash).
  double get totalDiscount => lines.fold(0, (s, r) => s + r.discount);
  double get pending => lines.fold(0, (s, r) => s + r.pending);
  double get cash => slip.status == SlipStatus.approved ? slip.cashReceived : slip.cashHanded;

  /// + short, - excess
  double get shortExcess => totalRecovered - cash;
}

class AgingRow {
  final String shopId;
  final double balance;
  final double d0to7;
  final double d8to15;
  final double d16to30;
  final double d30plus;
  final int bills;
  AgingRow(this.shopId, this.balance, this.d0to7, this.d8to15, this.d16to30, this.d30plus, this.bills);
}

class RecoveryController extends BaseController {
  final AccountsController accounts;
  final ShopController shops;
  final TrackingController tracking;
  RecoveryController(this.accounts, this.shops, this.tracking);

  List<Recovery> get recoveries => db.all(Col.recoveries).map(Recovery.fromMap).toList();

  List<RecoverySlip> get slips {
    final l = db.all(Col.slips).map(RecoverySlip.fromMap).toList();
    l.sort((a, b) => b.day.compareTo(a.day));
    return l;
  }

  RecoverySlip? slip(String id) {
    final m = db.get(Col.slips, id);
    return m == null ? null : RecoverySlip.fromMap(m);
  }

  /// All slips of a user on a day (a day can have several: a new one opens after one is submitted).
  List<RecoverySlip> slipsFor(String salesmanId, DateTime day) {
    final k = dayKey(day);
    final l = slips.where((s) => s.salesmanId == salesmanId && s.day == k).toList();
    l.sort((a, b) => (b.submittedAt ?? DateTime(2100)).compareTo(a.submittedAt ?? DateTime(2100)));
    return l;
  }

  /// The slip to show: the open one of the day, otherwise the latest.
  RecoverySlip? slipFor(String salesmanId, DateTime day) {
    final l = slipsFor(salesmanId, day);
    for (final s in l) {
      if (s.status == SlipStatus.open) return s;
    }
    return l.isEmpty ? null : l.first;
  }

  /// Today's OPEN slip for the user – a new one is started when the last one was submitted / approved.
  Future<RecoverySlip> todaySlip(String salesmanId) async {
    final existing = slipFor(salesmanId, DateTime.now());
    if (existing != null && existing.status == SlipStatus.open) return existing;
    final s = RecoverySlip(id: newId(), salesmanId: salesmanId, day: dayKey(DateTime.now()));
    await db.put(Col.slips, s.toMap());
    changed();
    return s;
  }

  List<Recovery> linesOf(String slipId) {
    final l = recoveries.where((r) => r.slipId == slipId).toList();
    l.sort((a, b) => a.date.compareTo(b.date));
    return l;
  }

  SlipSummary summary(RecoverySlip s) => SlipSummary(s, linesOf(s.id));

  Future<String?> add({
    required String shopId,
    required String orderId,
    required int billNo,
    String billLabel = '',
    required double billAmount,
    required double amount,
  }) async {
    if (amount < 0) return 'Amount cannot be negative';
    if (amount > billAmount + 0.5) return 'Amount is more than bill pending';
    // early payment discount: only when this payment clears the whole bill inside the days the owner set
    var discount = 0.0;
    if (orderId.isNotEmpty && amount + 0.5 < billAmount) {
      final om = db.get(Col.orders, orderId);
      if (om != null) {
        final o = SaleOrder.fromMap(om);
        final d = shops.earlyDiscountFor(o);
        // real pending of the bill now (all entries so far), not just what the screen showed
        final pending = o.net - o.paidNow - (shops.recoveredByBill()[o.id] ?? 0);
        if (d > 0 && amount + 0.5 < pending && amount + d + 0.5 >= pending) discount = pending - amount;
      }
    }
    final slip = await todaySlip(Session.userId);
    if (linesOf(slip.id).any((r) => r.orderId == orderId && orderId.isNotEmpty)) {
      return 'Bill ${billLabel.isNotEmpty ? billLabel : invoiceLabelOf(billNo)} is already on today\'s slip';
    }
    final shop = shops.shop(shopId);
    final r = Recovery(
      id: newId(),
      salesmanId: Session.userId,
      shopId: shopId,
      orderId: orderId,
      billNo: billNo,
      billLabel: billLabel,
      khataNo: shop?.khataNo ?? '',
      billAmount: billAmount,
      amount: amount,
      discount: discount,
      slipId: slip.id,
    );
    final loc = await tracking.checkIn(PingKind.recoveryCheckIn, r.id, 'Recovery bill ${r.label} – ${shop?.name ?? ''}');
    if (loc != null && shop != null && shop.lat == null && Session.isField) {
      await shops.saveShopLocation(shop.id, loc.$1, loc.$2); // first visit: save where the shop is
    }
    if (loc != null) {
      r.lat = loc.$1;
      r.lng = loc.$2;
    }
    await db.put(Col.recoveries, r.toMap());
    await log('created', 'Recovery', refId: r.id,
        details: 'Bill ${r.label} ${shop?.name ?? ''} ${AppConfig.currency} ${amount.toStringAsFixed(0)}'
            '${discount > 0 ? ' + early payment discount ${discount.toStringAsFixed(0)}' : ''} (${r.status})');
    changed();
    return null;
  }

  Future<String?> remove(Recovery r) async {
    final s = slip(r.slipId);
    if (s != null && s.status != SlipStatus.open) return 'Slip already submitted';
    await db.delete(Col.recoveries, r.id);
    await log('deleted', 'Recovery', refId: r.id, details: 'Bill ${r.label}');
    changed();
    return null;
  }

  Future<String?> submit(RecoverySlip s, double cashHanded) async {
    if (s.status != SlipStatus.open) return 'Slip already submitted';
    if (linesOf(s.id).isEmpty) return 'No recovery on this slip';
    s.cashHanded = cashHanded;
    s.status = SlipStatus.submitted;
    s.submittedAt = DateTime.now();
    await db.put(Col.slips, s.toMap());
    await log('submitted', 'Recovery Slip', refId: s.id, details: '${s.day} cash ${cashHanded.toStringAsFixed(0)}');
    changed();
    return null;
  }

  /// Reopen a submitted slip for corrections (admin / cashier).
  Future<String?> reopen(RecoverySlip s) async {
    if (s.status != SlipStatus.submitted) return 'Only submitted slips can be reopened';
    s.status = SlipStatus.open;
    await db.put(Col.slips, s.toMap());
    await log('reopened', 'Recovery Slip', refId: s.id, details: s.day);
    changed();
    return null;
  }

  /// Cashier / admin counts cash & approves. Khata updates only now.
  Future<String?> approve(RecoverySlip s, double cashReceived, {String note = ''}) async {
    if (s.status != SlipStatus.submitted) return 'Slip must be submitted by salesman first';
    final sum = summary(s);
    final perShop = <String, double>{};
    for (final r in sum.lines) {
      if (r.amount <= 0) continue;
      perShop[r.shopId] = (perShop[r.shopId] ?? 0) + r.amount;
    }
    s.cashReceived = cashReceived;
    s.status = SlipStatus.approved;
    s.approvedBy = Session.userId;
    s.approvedAt = DateTime.now();
    s.note = note;
    await accounts.postRecovery(
      refId: s.id,
      salesmanId: s.salesmanId,
      shopAmounts: perShop,
      cashReceived: cashReceived,
      narration: 'Recovery slip ${s.day}',
    );
    final discShop = <String, double>{};
    for (final r in sum.lines) {
      if (r.discount > 0) discShop[r.shopId] = (discShop[r.shopId] ?? 0) + r.discount;
    }
    await accounts.postEarlyDiscount(refId: s.id, shopAmounts: discShop, narration: 'Early payment discount – slip ${s.day}');
    await db.put(Col.slips, s.toMap());
    final diff = sum.totalRecovered - cashReceived;
    await log('approved', 'Recovery Slip', refId: s.id,
        details: '${s.day} recovered ${sum.totalRecovered.toStringAsFixed(0)}, cash ${cashReceived.toStringAsFixed(0)}'
            '${diff.abs() > 0.5 ? (diff > 0 ? ', short ${diff.toStringAsFixed(0)}' : ', excess ${(-diff).toStringAsFixed(0)}') : ''}');
    changed();
    return null;
  }

  double recoveredOn(DateTime day, {String? salesmanId}) {
    final k = dayKey(day);
    return recoveries
        .where((r) => dayKey(r.date) == k && (salesmanId == null || r.salesmanId == salesmanId))
        .fold(0.0, (s, r) => s + r.amount);
  }

  // ---------------- Outstanding & aging ----------------
  List<AgingRow> aging() {
    final balances = accounts.allShopBalances();
    final rows = <AgingRow>[];
    for (final shop in shops.shops) {
      final bal = balances[shop.id] ?? 0;
      final bills = shops.pendingBills(shop.id);
      if (bal.abs() < 0.5 && bills.isEmpty) continue;
      double a = 0, b = 0, c = 0, d = 0;
      for (final pb in bills) {
        final age = pb.ageDays;
        if (age <= 7) {
          a += pb.pending;
        } else if (age <= 15) {
          b += pb.pending;
        } else if (age <= 30) {
          c += pb.pending;
        } else {
          d += pb.pending;
        }
      }
      rows.add(AgingRow(shop.id, bal, a, b, c, d, bills.length));
    }
    rows.sort((x, y) => y.balance.compareTo(x.balance));
    return rows;
  }
}
