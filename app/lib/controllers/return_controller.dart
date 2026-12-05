import '../config/app_config.dart';
import '../models/base_model.dart';
import '../models/order.dart';
import '../models/product.dart';
import '../models/sale_return.dart';
import '../models/user.dart';
import '../services/local_db.dart';
import 'accounts_controller.dart';
import 'base_controller.dart';
import 'inventory_controller.dart';
import 'shop_controller.dart';

class ReturnController extends BaseController {
  final InventoryController inv;
  final AccountsController accounts;
  final ShopController shops;
  ReturnController(this.inv, this.accounts, this.shops);

  List<SaleReturn> get returns {
    final l = db.all(Col.returns).map(SaleReturn.fromMap).toList();
    l.sort((a, b) => b.date.compareTo(a.date));
    return l;
  }

  List<SaleReturn> get visibleReturns {
    final u = Session.user;
    if (u != null && u.role.isField) return returns.where((r) => r.userId == u.id).toList();
    return returns;
  }

  List<SaleReturn> get pending => returns.where((r) => r.status == 'pending').toList();

  Future<String?> create(String shopId, List<ReturnItem> items, String note) async {
    if (shopId.isEmpty) return 'Select a shop';
    final lines = items.where((i) => i.qty > 0).toList();
    if (lines.isEmpty) return 'Add at least one item';
    final limitErr = returnLimitError(shopId, lines);
    if (limitErr != null) return limitErr;
    final r = SaleReturn(
      id: newId(),
      no: db.nextNo(Col.returns),
      shopId: shopId,
      userId: Session.userId,
      items: lines,
      note: note,
    );
    await db.put(Col.returns, r.toMap());
    await log('created', 'Sale Return', refId: r.id,
        details: '#${r.no} ${shops.shopName(shopId)} ${AppConfig.currency} ${r.total.toStringAsFixed(0)}');
    // owner / manager: approved directly
    if (Session.user?.role.isAdminLevel ?? false) return approve(r);
    changed();
    return null;
  }

  /// Pieces of each product the shop got (delivered) in the last [days] days.
  Map<String, int> boughtBy(String shopId, int days) {
    final since = DateTime.now().subtract(Duration(days: days));
    final m = <String, int>{};
    for (final d in db.all(Col.orders)) {
      if (toS(d['shopId']) != shopId || d['previous'] == true || toS(d['status']) != OrderStatus.delivered) continue;
      final o = SaleOrder.fromMap(d);
      final when = o.deliveredAt ?? o.invoicedAt ?? o.date;
      if (when.isBefore(since)) continue;
      for (final i in o.items) {
        m[i.productId] = (m[i.productId] ?? 0) + i.qty + i.freeQty;
      }
    }
    return m;
  }

  /// Pieces already returned (pending or approved) in the last [days] days.
  Map<String, int> returnedBy(String shopId, int days) {
    final since = DateTime.now().subtract(Duration(days: days));
    final m = <String, int>{};
    for (final r in returns) {
      if (r.shopId != shopId || r.status == 'rejected' || r.date.isBefore(since)) continue;
      for (final i in r.items) {
        m[i.productId] = (m[i.productId] ?? 0) + i.qty;
      }
    }
    return m;
  }

  /// Admin rule: a shop cannot return more than it bought in the last N days.
  String? returnLimitError(String shopId, List<ReturnItem> lines) {
    if (!shops.ruleReturnLimit) return null;
    final days = shops.ruleReturnDays;
    final bought = boughtBy(shopId, days);
    final back = returnedBy(shopId, days);
    final want = <String, int>{};
    for (final i in lines) {
      want[i.productId] = (want[i.productId] ?? 0) + i.qty;
    }
    final bad = <String>[];
    want.forEach((pid, q) {
      final can = (bought[pid] ?? 0) - (back[pid] ?? 0);
      if (q > can) {
        final p = inv.product(pid);
        final c = can < 0 ? 0 : can;
        bad.add('${inv.productName(pid)}: can return ${p == null ? '$c pcs' : p.packLabel(c)} (bought in last $days days)');
      }
    });
    return bad.isEmpty ? null : 'Return is more than this shop bought:\n${bad.join('\n')}';
  }

  /// Approval moves stock (fresh → warehouse, damaged/expired → damaged store) and credits shop khata.
  Future<String?> approve(SaleReturn r) async {
    if (r.status != 'pending') return 'Already processed';
    var freshCost = 0.0;
    for (final i in r.items) {
      final p = inv.product(i.productId);
      if (i.condition == 'fresh') {
        await inv.receive(i.productId, StockLoc.warehouse, i.qty, 'saleReturn', r.id, note: 'Fresh return');
        freshCost += i.qty * (p?.costPrice ?? 0);
      } else {
        await inv.receive(i.productId, StockLoc.damaged, i.qty, 'saleReturn', r.id, note: i.condition);
      }
    }
    await accounts.postSaleReturn(
      refId: r.id,
      shopId: r.shopId,
      amount: r.total,
      freshCost: freshCost,
      narration: 'Sale return #${r.no} – ${shops.shopName(r.shopId)}',
    );
    r.status = 'approved';
    r.approvedBy = Session.userId;
    r.approvedAt = DateTime.now();
    await db.put(Col.returns, r.toMap());
    await log('approved', 'Sale Return', refId: r.id, details: '#${r.no}');
    changed();
    return null;
  }

  Future<void> reject(SaleReturn r, String reason) async {
    r.status = 'rejected';
    r.approvedBy = Session.userId;
    r.approvedAt = DateTime.now();
    r.note = '${r.note}\nRejected: $reason'.trim();
    await db.put(Col.returns, r.toMap());
    await log('rejected', 'Sale Return', refId: r.id, details: '#${r.no} $reason');
    changed();
  }

  double totalOn(DateTime day, {String? userId}) {
    final k = dayKey(day);
    return returns
        .where((r) => r.status != 'rejected' && dayKey(r.date) == k && (userId == null || r.userId == userId))
        .fold(0.0, (s, r) => s + r.total);
  }
}
