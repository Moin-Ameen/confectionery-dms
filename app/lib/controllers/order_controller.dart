import '../config/app_config.dart';
import '../models/base_model.dart';
import '../models/order.dart';
import '../models/price_list.dart';
import '../models/product.dart';
import '../models/shop.dart';
import '../models/tracking.dart';
import '../models/user.dart';
import '../services/local_db.dart';
import '../services/number_service.dart';
import 'accounts_controller.dart';
import 'base_controller.dart';
import 'inventory_controller.dart';
import 'shop_controller.dart';
import '../services/gps_service.dart';
import 'tracking_controller.dart';

/// Order flow:
///   pending → approved → invoiced (posted to khata) → dispatched (van) → delivered
///   At the shop: deliver as is, or edit invoice for returned items (then delivered / cancelled).
///   Orders booked by owner / manager are approved directly.
class OrderController extends BaseController {
  final InventoryController inv;
  final AccountsController accounts;
  final ShopController shops;
  final TrackingController tracking;

  OrderController(this.inv, this.accounts, this.shops, this.tracking);

  String _money(double v) => '${AppConfig.currency} ${v.toStringAsFixed(0)}';

  // ---------------- Queries ----------------
  /// Orders made in the app (previous / old bills are kept apart – see [previousBills]).
  List<SaleOrder> get orders {
    final l = db.all(Col.orders).where((m) => m['previous'] != true).map(SaleOrder.fromMap).toList();
    l.sort((a, b) => b.date.compareTo(a.date));
    return l;
  }

  SaleOrder? byId(String id) {
    final m = db.get(Col.orders, id);
    return m == null ? null : SaleOrder.fromMap(m);
  }

  List<SaleOrder> byStatus(String status) => orders.where((o) => o.status == status).toList();

  /// Orders visible to the current user (field users see only their own).
  List<SaleOrder> get visibleOrders {
    final u = Session.user;
    if (u == null) return [];
    if (u.role == UserRole.booker) return orders.where((o) => o.bookerId == u.id).toList();
    if (u.role == UserRole.salesman) return orders.where((o) => o.salesmanId == u.id).toList();
    if (u.role == UserRole.vanSalesman) return orders.where((o) => o.salesmanId == u.id || o.bookerId == u.id).toList();
    return orders;
  }

  /// Orders on the salesman's van waiting for delivery.
  List<SaleOrder> deliveriesFor(String salesmanId) => orders
      .where((o) =>
          o.salesmanId == salesmanId && (o.status == OrderStatus.dispatched || o.status == OrderStatus.loaded))
      .toList();

  /// Invoices made on a day (optionally for one salesman).
  List<SaleOrder> invoicesOn(DateTime day, {String? salesmanId}) {
    final k = dayKey(day);
    return orders
        .where((o) =>
            o.isInvoiced &&
            o.invoicedAt != null &&
            dayKey(o.invoicedAt!) == k &&
            (salesmanId == null || o.salesmanId == salesmanId))
        .toList();
  }

  // ---------------- Rates ----------------
  /// List price of a product for a shop (the shop's price list; walk-in → default list).
  double basePrice(Product p, {String? shopId, bool walkIn = false}) =>
      shops.listRate(p, walkIn ? shops.defaultPriceList : shops.customerList(shopId ?? ''));

  bool isRetailShop(String shopId) => shops.customerList(shopId) == PriceList.retail;

  // ---------------- Price lists per channel (Settings → Business rules → Prices) ----------------
  /// Channel rule: 'shop' (customer's own list), 'ws' (Wholesale) or 'rt' (Retail).
  String priceRule(String channel) {
    final g = db.get(Col.appSettings, 'general') ?? const {};
    final v = toS(g['price_$channel']);
    if (channel == 'booking') return const ['ws', 'rt'].contains(v) ? v : 'shop'; // booking: customer's list
    return const ['shop', 'ws', 'rt'].contains(v) ? v : 'shop';
  }

  /// Staff may change the price list on the screen (owner / manager always may).
  bool get canSwitchPrice {
    final u = Session.user;
    if (u == null) return false;
    if (u.role == UserRole.owner || u.role == UserRole.manager) return true;
    return (db.get(Col.appSettings, 'general') ?? const {})['priceSwitch'] != false; // ON unless admin turned it off
  }

  /// Price list used for a sale. [override] = list chosen on the screen (needs canSwitchPrice).
  String listFor({required String channel, String? shopId, bool walkIn = false, String? override}) {
    if (override != null && override.isNotEmpty && canSwitchPrice && shops.priceLists.any((l) => l.id == override)) return override;
    final m = priceRule(channel);
    if (m == 'rt' || m == 'ws') return m;
    return walkIn ? shops.defaultPriceList : shops.customerList(shopId ?? '');
  }

  /// true when the list in use is the Retail list (labels).
  bool useRetail({required String channel, String? shopId, bool walkIn = false, String? override}) =>
      listFor(channel: channel, shopId: shopId, walkIn: walkIn, override: override) == PriceList.retail;

  double channelPrice(Product p, {required String channel, String? shopId, bool walkIn = false, String? override}) =>
      shops.listRate(p, listFor(channel: channel, shopId: shopId, walkIn: walkIn, override: override));

  // ---------------- Best sellers (for "sort: best selling") ----------------
  Map<String, int>? _sold;
  int _soldAt = 0;

  /// Pieces sold per product in the last 90 days (invoiced bills).
  Map<String, int> get soldQty {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_sold != null && now - _soldAt < 60000) return _sold!;
    final from = DateTime.now().subtract(const Duration(days: 90));
    final m = <String, int>{};
    for (final o in orders) {
      if (o.invoiceNo <= 0 || o.date.isBefore(from) || o.status == OrderStatus.cancelled) continue;
      for (final i in o.items) {
        m[i.productId] = (m[i.productId] ?? 0) + i.qty;
      }
    }
    _soldAt = now;
    return _sold = m;
  }

  double minRate(Product p, {double? base}) {
    final b = base ?? p.tp;
    final u = Session.user;
    if (u == null) return b;
    if (u.role.isAdminLevel) return 0.01;
    final pct = u.maxRateDiscountPct.clamp(0, 100);
    return b * (1 - pct / 100);
  }

  /// Highest rate the current user may give for a product.
  double maxRate(Product p, {double? base}) {
    final b = base ?? p.tp;
    final u = Session.user;
    if (u == null) return b;
    if (u.role.isAdminLevel) return double.infinity;
    final pct = u.maxRateIncreasePct.clamp(0, 1000);
    return b * (1 + pct / 100);
  }

  /// Rate text for messages: wholesale per carton, retail per piece.
  String _rt(Product p, double perPiece, double listRate) => p.isWsRate(listRate) && p.ctnPriced
      ? '${(perPiece * p.piecesPerCarton).toStringAsFixed(3)}/ctn'
      : perPiece.toStringAsFixed(2);

  /// Error message if any line is outside the allowed rate range.
  String? rateError(List<OrderItem> items) {
    for (final i in items) {
      final p = inv.product(i.productId);
      if (p == null) continue;
      if (i.rate <= 0) return '${p.name}: rate must be more than zero';
      final base = i.listRate > 0 ? i.listRate : p.tp;
      final min = minRate(p, base: base);
      if (i.rate + 0.0001 < min) {
        return '${p.name}: lowest allowed rate is ${_rt(p, min, base)} (price ${_rt(p, base, base)})';
      }
      final max = maxRate(p, base: base);
      if (i.rate - 0.0001 > max) {
        return '${p.name}: highest allowed rate is ${_rt(p, max, base)} (price ${_rt(p, base, base)})';
      }
    }
    return null;
  }

  /// Rate check against a specific user's limits (used at approval: the booker's limits, not the admin's).
  String? rateErrorFor(AppUser? u, List<OrderItem> items) {
    if (u == null || u.role.isAdminLevel) return null;
    for (final i in items) {
      final p = inv.product(i.productId);
      if (p == null) continue;
      final base = i.listRate > 0 ? i.listRate : p.tp;
      final min = base * (1 - u.maxRateDiscountPct.clamp(0, 100) / 100);
      final max = base * (1 + u.maxRateIncreasePct.clamp(0, 1000) / 100);
      if (i.rate + 0.0001 < min) {
        return '${p.name}: rate ${_rt(p, i.rate, base)} is below ${u.name}\'s limit ${_rt(p, min, base)} – use "Edit rates" first';
      }
      if (i.rate - 0.0001 > max) {
        return '${p.name}: rate ${_rt(p, i.rate, base)} is above ${u.name}\'s limit ${_rt(p, max, base)} – use "Edit rates" first';
      }
    }
    return null;
  }

  AppUser? _user(String id) {
    final m = db.get(Col.users, id);
    return m == null ? null : AppUser.fromMap(m);
  }

  // ---------------- Stock availability ----------------
  /// Pieces (qty + free) per product held by orders in [statuses] (still in the warehouse).
  Map<String, int> committed(Set<String> statuses, {String? exceptOrderId}) {
    final m = <String, int>{};
    for (final d in db.all(Col.orders)) {
      if (d['previous'] == true || !statuses.contains(toS(d['status'])) || d['id'] == exceptOrderId) continue;
      for (final i in SaleOrder.fromMap(d).items) {
        m[i.productId] = (m[i.productId] ?? 0) + i.qty + i.freeQty;
      }
    }
    return m;
  }

  static const _waiting = {OrderStatus.pending, OrderStatus.approved, OrderStatus.invoiced};

  /// What a booker can still book: warehouse − pending − approved − invoiced (not yet dispatched).
  Map<String, int> bookableStock({String? exceptOrderId}) {
    final held = committed(_waiting, exceptOrderId: exceptOrderId);
    return {for (final p in inv.products) p.id: inv.warehouseQty(p.id) - (held[p.id] ?? 0)};
  }

  /// Is the booking stock rule on for the current user?
  bool get stockRuleOn {
    if (!shops.ruleBookStock) return false;
    final u = Session.user;
    if (u != null && u.role.isAdminLevel && shops.ruleAdminNoStock) return false;
    return true;
  }

  /// Error listing every product whose [need] is more than [have].
  String? _shortage(Map<String, int> need, int Function(String pid) have, String title) {
    final short = <String>[];
    need.forEach((pid, q) {
      final h = have(pid);
      if (q > h) {
        final p = inv.product(pid);
        final avail = h < 0 ? 0 : h;
        short.add('${inv.productName(pid)}: available ${p == null ? '$avail pcs' : p.packLabel(avail)}, needed ${p == null ? '$q pcs' : p.packLabel(q)}');
      }
    });
    return short.isEmpty ? null : '$title\n${short.join('\n')}';
  }

  Map<String, int> _need(List<OrderItem> items) {
    final m = <String, int>{};
    for (final i in items) {
      m[i.productId] = (m[i.productId] ?? 0) + i.qty + i.freeQty;
    }
    return m;
  }

  String? _bookingStockError(List<OrderItem> items, {String? exceptOrderId}) {
    if (!stockRuleOn) return null;
    final avail = bookableStock(exceptOrderId: exceptOrderId);
    return _shortage(_need(items), (pid) => avail[pid] ?? 0, 'Not enough stock:');
  }

  /// Duplicate guard: same booker, same shop, same items booked in the last 5 minutes.
  SaleOrder? _recentDuplicate(String shopId, List<OrderItem> items) {
    final now = DateTime.now();
    final key = (items.map((i) => '${i.productId}:${i.qty}').toList()..sort()).join('|');
    for (final o in orders) {
      if (o.shopId != shopId || o.bookerId != Session.userId || o.status != OrderStatus.pending) continue;
      if (now.difference(o.date).inMinutes >= 5) continue;
      final k = (o.items.map((i) => '${i.productId}:${i.qty}').toList()..sort()).join('|');
      if (k == key) return o;
    }
    return null;
  }

  // ---------------- Booking ----------------
  /// Builds an order line using TP (or an adjusted rate) and active schemes.
  /// [base] = list price for this shop (wholesale / retail); defaults to wholesale (TP).
  OrderItem buildItem(Product p, int qty, {double? rate, double? base}) {
    final (free, pct) = shops.applySchemes(p.id, qty);
    final b = base ?? p.tp;
    return OrderItem(productId: p.id, qty: qty, freeQty: free, rate: rate ?? b, discountPct: pct, listRate: b);
  }

  Future<String?> book({
    required String shopId,
    required List<OrderItem> items,
    String notes = '',
    bool requestOverride = false,
    bool allowDuplicate = false,
    String forBookerId = '', // office books on behalf of a booker: order & bill go in the booker's name
  }) async {
    final lines = items.where((i) => i.qty > 0).toList();
    if (shopId.isEmpty) return 'Select a shop';
    final onBehalf = forBookerId.isNotEmpty && forBookerId != Session.userId;
    if (onBehalf && (Session.user?.role.isField ?? true)) return 'Only the office can book for another booker';
    if (lines.isEmpty) return 'Add at least one item';
    final shop = shops.shop(shopId);
    if (shop == null) return 'Shop not found';
    final rErr = rateError(lines);
    if (rErr != null) return rErr;
    final sErr = _bookingStockError(lines);
    if (sErr != null) return sErr;
    if (!allowDuplicate) {
      final dup = _recentDuplicate(shopId, lines);
      if (dup != null) return 'DUPLICATE:${dup.no}';
    }
    final me = Session.user;
    final direct = me != null && me.role.isAdminLevel;

    final o = SaleOrder(
      id: newId(),
      no: db.nextNo(Col.orders),
      shopId: shopId,
      bookerId: onBehalf ? forBookerId : Session.userId,
      routeId: shop.routeId,
      items: lines,
      bookedItems: lines.map((e) => e.copy()).toList(),
      notes: notes,
    );
    final cc = shops.creditCheck(shopId, o.net);
    if (cc.exceeds && !requestOverride) return 'CREDIT_LIMIT';
    // booker's total credit limit (all his shops together)
    var bookerOver = false;
    if (me != null && !me.role.isAdminLevel && me.creditLimit > 0) {
      final exposure = shops.userExposure(me);
      bookerOver = exposure + o.net > me.creditLimit;
      if (bookerOver && !requestOverride) return 'BOOKER_LIMIT';
    }
    if (direct) {
      // owner / manager: approved directly (their own override if limit crossed)
      o.status = OrderStatus.approved;
      o.approvedBy = Session.userId;
      o.creditOverridden = cc.exceeds;
    } else if (cc.exceeds || bookerOver) {
      o.creditHold = true;
    }
    final whoName = me?.name ?? '';
    o.addEvent(
        'booked',
        o.bookerId,
        [
          if (onBehalf) 'Entered by $whoName for the booker',
          if (o.creditHold) bookerOver && !cc.exceeds ? 'Booker credit limit crossed – override requested' : 'Credit limit crossed – override requested',
        ].join(' · '));
    if (direct) o.addEvent('approved', Session.userId, o.creditOverridden ? 'Direct approval (credit limit override)' : 'Direct approval');
    // office entry for a booker: the office is not at the shop → no GPS check-in
    final loc = onBehalf ? null : await tracking.checkIn(PingKind.orderCheckIn, o.id, 'Order #${o.no} – ${shop.name}');
    if (loc != null) {
      o.lat = loc.$1;
      o.lng = loc.$2;
      if (Session.isField) {
        if (shop.lat == null) {
          // first visit: this is where the shop is
          await shops.saveShopLocation(shop.id, loc.$1, loc.$2);
          o.addEvent('note', Session.userId, 'Shop location saved on first visit');
        } else {
          final d = GpsService.distanceMeters(loc.$1, loc.$2, shop.lat!, shop.lng!);
          if (d > 200) o.addEvent('note', Session.userId, 'Booked ${d.toStringAsFixed(0)} m away from the shop');
        }
      }
    }
    await db.put(Col.orders, o.toMap());
    await log('created', 'Order', refId: o.id,
        details: '#${o.no} ${shop.name} ${_money(o.net)}${onBehalf ? ' for booker ${toS(db.get(Col.users, o.bookerId)?['name'])}' : ''}'
            '${direct ? ' (direct approval)' : ''}'
            '${o.creditHold ? ' (credit limit crossed – override requested)' : ''}'
            '${o.rateChanged ? ' (rates changed)' : ''}');
    changed();
    return null;
  }

  // ---------------- Previous (old) bills ----------------
  /// Old bills entered by admin, newest first.
  List<SaleOrder> get previousBills {
    final l = db.all(Col.orders).where((m) => m['previous'] == true).map(SaleOrder.fromMap).toList();
    l.sort((a, b) => b.date.compareTo(a.date));
    return l;
  }

  double recoveredOn(String orderId) =>
      db.all(Col.recoveries).where((r) => r['orderId'] == orderId).fold(0.0, (s, r) => s + toD(r['amount']) + toD(r['discount']));

  /// Add or edit an old bill: goes to the shop khata and counts in the booker's outstanding.
  Future<String?> savePreviousBill({
    SaleOrder? existing,
    required String bookerId,
    required String shopId,
    required String billNo,
    required DateTime date,
    required double amount,
    String notes = '',
  }) async {
    if (bookerId.isEmpty) return 'Choose the booker';
    final shop = shops.shop(shopId);
    if (shop == null) return 'Choose the shop';
    if (amount <= 0) return 'Enter the bill amount';
    if (existing != null) {
      final rec = recoveredOn(existing.id);
      if (amount + 0.5 < rec) return 'Rs ${_money(rec)} is already recovered on this bill – amount cannot be less';
    }
    final o = existing ??
        SaleOrder(id: newId(), no: 0, shopId: shopId, bookerId: bookerId, salesmanId: bookerId, routeId: shop.routeId, items: []);
    o.previous = true;
    o.shopId = shopId;
    o.routeId = shop.routeId;
    o.bookerId = bookerId;
    o.salesmanId = bookerId;
    o.oldBillNo = billNo.trim();
    o.previousAmount = amount;
    o.notes = notes.trim();
    o.date = date;
    o.invoicedAt = date;
    o.deliveredAt = date;
    o.status = OrderStatus.delivered;
    o.approvedBy = Session.userId;
    if (existing == null) o.addEvent('previous', Session.userId, 'Previous bill added by admin');
    await db.put(Col.orders, o.toMap());
    await accounts.postPreviousBill(
      refId: o.id,
      shopId: shopId,
      amount: amount,
      date: date,
      narration: 'Previous bill ${o.oldBillNo.isEmpty ? '' : '#${o.oldBillNo} '}– ${shop.name}',
    );
    await log(existing == null ? 'created' : 'updated', 'Previous bill', refId: o.id, details: '${shop.name} ${_money(amount)}');
    changed();
    return null;
  }

  Future<String?> deletePreviousBill(SaleOrder o) async {
    if (recoveredOn(o.id) > 0.5) return 'Recovery is already taken on this bill – it cannot be deleted';
    await accounts.removePreviousBill(o.id);
    await db.delete(Col.orders, o.id);
    await log('deleted', 'Previous bill', refId: o.id, details: '${shops.shopName(o.shopId)} ${_money(o.net)}');
    changed();
    return null;
  }

  // ---------------- Counter sale / POS ----------------
  static const walkInId = 'walk-in';

  /// The "Walk-in customer" khata used for cash sales at the counter (created once).
  Future<void> _ensureWalkIn() async {
    if (shops.shop(walkInId) != null) return;
    final s = Shop(id: walkInId, name: 'Walk-in Customer', khataNo: 'CASH');
    await db.put(Col.shops, s.toMap());
  }

  /// Rate rule at the counter: not below the user's lowest rate, not above max(allowed, retail price).
  String? counterRateError(List<OrderItem> items) {
    for (final i in items) {
      final p = inv.product(i.productId);
      if (p == null) continue;
      if (i.rate <= 0) return '${p.name}: rate must be more than zero';
      final base = i.listRate > 0 ? i.listRate : p.tp;
      final min = minRate(p, base: base);
      if (i.rate + 0.0001 < min) return '${p.name}: lowest allowed rate is ${_rt(p, min, base)}';
      final max = maxRate(p, base: base) > p.rp ? maxRate(p, base: base) : p.rp;
      if (i.rate - 0.0001 > max) return '${p.name}: highest allowed rate is ${_rt(p, max, base)}';
    }
    return null;
  }

  /// Counter sale: invoice made, stock leaves the warehouse and the order is delivered in one step.
  /// [shopId] empty = walk-in customer (must pay in full). [paid] goes to [payAccountId] (cash / bank).
  /// Returns (error, order). Error 'CREDIT_LIMIT' = shop limit crossed (retry with [override]).
  Future<(String?, SaleOrder?)> counterSale({
    String shopId = '',
    String customerName = '',
    String customerPhone = '',
    String customerAddress = '',
    required List<OrderItem> items,
    required double paid,
    String payAccountId = '',
    double extraDiscount = 0,
    String notes = '',
    bool override = false,
    String vanTripId = '', // van sale: stock comes from the salesman's van, cash stays with him till closing
  }) async {
    final lines = items.where((i) => i.qty > 0).toList();
    if (lines.isEmpty) return ('Add at least one item', null);
    final rErr = counterRateError(lines);
    if (rErr != null) return (rErr, null);
    final need = <String, int>{};
    for (final i in lines) {
      need[i.productId] = (need[i.productId] ?? 0) + i.qty + i.freeQty;
    }
    final van = vanTripId.isNotEmpty;
    final loc = van ? StockLoc.van(Session.userId) : StockLoc.warehouse;
    if (van) {
      final trip = db.get(Col.vanTrips, vanTripId);
      if (trip == null || toS(trip['status']) != 'open') return ('Van trip is closed – ask admin to load the van', null);
      final sErr = _shortage(need, (pid) => inv.qty(pid, loc), 'Not enough stock in your van:');
      if (sErr != null) return (sErr, null);
    } else {
      final held = committed({OrderStatus.invoiced});
      final sErr = _shortage(need, (pid) => inv.warehouseQty(pid) - (held[pid] ?? 0), 'Not enough stock (some is kept for invoices waiting dispatch):');
      if (sErr != null) return (sErr, null);
    }

    final walkIn = shopId.isEmpty;
    if (walkIn) await _ensureWalkIn();
    final sid = walkIn ? walkInId : shopId;
    final shop = shops.shop(sid);
    if (shop == null) return ('Shop not found', null);

    final o = SaleOrder(
      id: newId(),
      no: db.nextNo(Col.orders),
      shopId: sid,
      bookerId: Session.userId,
      salesmanId: Session.userId,
      routeId: shop.routeId,
      items: lines,
      bookedItems: lines.map((e) => e.copy()).toList(),
      notes: notes,
    );
    o.extraDiscount = extraDiscount;
    o.counter = true;
    o.vanTripId = vanTripId;
    o.vanCash = van && payAccountId.isEmpty;
    o.customerName = customerName.trim();
    o.customerPhone = customerPhone.trim();
    o.customerAddress = customerAddress.trim();
    if (o.net <= 0) return ('Total must be more than zero', null);
    final pay = paid.clamp(0, o.net).toDouble();
    if (walkIn && pay + 0.5 < o.net) return ('Walk-in customer must pay in full – choose a shop for credit (udhaar)', null);
    final udhaar = o.net - pay;
    if (!walkIn && udhaar > 0.5) {
      final cc = shops.creditCheck(sid, udhaar);
      if (cc.exceeds && !override) return ('CREDIT_LIMIT', null);
      if (cc.exceeds) o.creditOverridden = true;
    }

    o.status = OrderStatus.delivered;
    o.approvedBy = Session.userId;
    o.paidNow = pay;
    final what = van ? 'Van sale' : 'Counter sale';
    o.addEvent('booked', Session.userId, what);
    o.addEvent('approved', Session.userId, o.creditOverridden ? '$what (credit limit override)' : what);
    await _postInvoice(o);
    o.addEvent('invoiced', Session.userId, o.invoiceLabel);
    for (final i in lines) {
      await inv.consume(i.productId, loc, i.qty + i.freeQty, 'sale', o.id);
    }
    o.deliveredAt = DateTime.now();
    o.addEvent('delivered', Session.userId, pay >= o.net - 0.5 ? 'Paid in full' : 'Paid ${_money(pay)} · udhaar ${_money(udhaar)}');
    await db.put(Col.orders, o.toMap());
    if (van && payAccountId.isEmpty) {
      // cash stays with the van salesman until the evening closing
      await accounts.postVanCash(refId: o.id, shopId: sid, salesmanId: Session.userId, amount: pay,
          narration: 'Van sale ${o.invoiceLabel} – cash with salesman');
    } else {
      await accounts.postCounterReceipt(
        refId: o.id,
        shopId: sid,
        amount: pay,
        accountId: payAccountId,
        narration: '$what ${o.invoiceLabel} – payment',
      );
    }
    await log(van ? 'van sale' : 'counter sale', 'Order', refId: o.id,
        details: '${o.invoiceLabel} ${o.customerName.isNotEmpty ? o.customerName : shop.name} ${_money(o.net)} paid ${_money(pay)}');
    changed();
    return (null, o);
  }

  /// Counter sales made by anyone (newest first).
  List<SaleOrder> get counterSales => orders.where((o) => o.counter && o.vanTripId.isEmpty).toList();

  /// Invoice printed / shared once more → later copies say DUPLICATE COPY.
  Future<void> markPrinted(SaleOrder o) async {
    if (o.invoiceNo <= 0) return;
    final m = db.get(Col.orders, o.id);
    if (m == null) return;
    final cur = SaleOrder.fromMap(m);
    cur.printCount++;
    await db.put(Col.orders, cur.toMap());
    o.printCount = cur.printCount;
  }

  /// Sales made from a van trip.
  List<SaleOrder> vanSales(String tripId) => orders.where((o) => o.vanTripId == tripId).toList();

  /// Booker / admin edit before approval.
  Future<String?> updatePending(SaleOrder o, List<OrderItem> items, {String notes = ''}) async {
    if (o.status != OrderStatus.pending) return 'Only pending orders can be edited';
    final lines = items.where((i) => i.qty > 0).toList();
    if (lines.isEmpty) return 'Add at least one item';
    final rErr = rateError(lines);
    if (rErr != null) return rErr;
    final sErr = _bookingStockError(lines, exceptOrderId: o.id);
    if (sErr != null) return sErr;
    o.items = lines;
    o.bookedItems = lines.map((e) => e.copy()).toList();
    o.notes = notes;
    final cc = shops.creditCheck(o.shopId, o.net);
    var bookerOver = false;
    final me = Session.user;
    if (me != null && !me.role.isAdminLevel && me.creditLimit > 0) {
      // exposure counts approved-but-not-invoiced? no – only khata; this order is not on the khata yet
      bookerOver = shops.userExposure(me) + o.net > me.creditLimit;
    }
    o.creditHold = cc.exceeds || bookerOver;
    o.addEvent('edited', Session.userId, 'Order changed before approval');
    await db.put(Col.orders, o.toMap());
    await log('edited', 'Order', refId: o.id, details: '#${o.no} ${_money(o.net)}');
    changed();
    return null;
  }

  // ---------------- Approval ----------------
  Future<String?> approve(SaleOrder o, {bool override = false, bool notify = true}) async {
    if (o.status != OrderStatus.pending) return 'Order is not pending';
    final rErr = rateErrorFor(_user(o.bookerId), o.items);
    if (rErr != null) return rErr;
    if (shops.ruleBookStock) {
      // stock not already promised to approved / invoiced orders
      final held = committed({OrderStatus.approved, OrderStatus.invoiced}, exceptOrderId: o.id);
      final sErr = _shortage(_need(o.items), (pid) => inv.warehouseQty(pid) - (held[pid] ?? 0), 'Not enough stock to approve #${o.no}:');
      if (sErr != null) return sErr;
    }
    final cc = shops.creditCheck(o.shopId, o.net);
    if (cc.exceeds && !override) return 'CREDIT_LIMIT';
    o.status = OrderStatus.approved;
    o.approvedBy = Session.userId;
    if (cc.exceeds) o.creditOverridden = true;
    o.creditHold = false;
    o.addEvent('approved', Session.userId, o.creditOverridden ? 'Credit limit override' : '');
    await db.put(Col.orders, o.toMap());
    await log('approved', 'Order', refId: o.id,
        details: '#${o.no} ${shops.shopName(o.shopId)}${o.creditOverridden ? ' (credit limit override)' : ''}');
    if (notify) changed();
    return null;
  }

  /// Approves every pending order that is within its credit limit.
  /// Returns (approved, skipped because of credit limit).
  Future<(int, int)> approveAll([List<SaleOrder>? only]) async {
    var ok = 0, skipped = 0;
    for (final o in only ?? byStatus(OrderStatus.pending)) {
      final err = await approve(o, notify: false);
      err == null ? ok++ : skipped++;
    }
    changed();
    return (ok, skipped);
  }

  Future<String?> reject(SaleOrder o, String reason) async {
    if (o.status != OrderStatus.pending && o.status != OrderStatus.approved) {
      return 'Only pending or approved orders can be rejected – use return at delivery for invoices';
    }
    o.status = OrderStatus.rejected;
    o.notes = reason.isEmpty ? o.notes : '${o.notes}\nRejected: $reason'.trim();
    o.addEvent('rejected', Session.userId, reason);
    await db.put(Col.orders, o.toMap());
    await log('rejected', 'Order', refId: o.id, details: '#${o.no} $reason');
    changed();
    return null;
  }

  // ---------------- Invoice (before dispatch) ----------------
  double _cost(List<OrderItem> items) {
    var c = 0.0;
    for (final i in items) {
      c += (i.qty + i.freeQty) * (inv.product(i.productId)?.costPrice ?? 0);
    }
    return c;
  }

  /// Separate invoice series (INV-1001 …), unique across phones via server number blocks.
  int nextInvoiceNo() {
    final n = NumberService.instance.take('invoices');
    if (n != null) return n;
    var max = 0;
    for (final m in db.all(Col.orders)) {
      final v = toI(m['invoiceNo']);
      if (v > max) max = v;
    }
    return max + 1;
  }

  Future<void> _postInvoice(SaleOrder o) async {
    o.invoiceNo = nextInvoiceNo();
    o.invoicedAt = DateTime.now();
    o.payDays = shops.paymentDays; // terms frozen on the bill (due date = bill date + these days)
    await accounts.postSale(
      refId: o.id,
      shopId: o.shopId,
      net: o.net,
      cost: _cost(o.items),
      narration: 'Invoice ${o.invoiceLabel} – ${shops.shopName(o.shopId)}',
    );
  }

  /// Approved order → invoice (posted to shop khata). Stock leaves the warehouse at dispatch.
  /// [deliverer] = salesman / booker / admin who will deliver (set now, so dispatch doesn't ask again).
  Future<String?> invoice(SaleOrder o, {String deliverer = '', double extraDiscount = 0, bool notify = true}) async {
    if (o.status != OrderStatus.approved) return 'Only approved orders can be invoiced';
    if (o.items.isEmpty) return 'Order has no items';
    {
      // never charge a khata for goods that are not in the warehouse
      final held = committed({OrderStatus.invoiced}, exceptOrderId: o.id);
      final sErr = _shortage(_need(o.items), (pid) => inv.warehouseQty(pid) - (held[pid] ?? 0), 'Not enough stock to invoice #${o.no}:');
      if (sErr != null) return sErr;
    }
    if (extraDiscount > o.gross) extraDiscount = o.gross;
    o.extraDiscount = extraDiscount;
    if (deliverer.isNotEmpty) o.salesmanId = deliverer;
    await _postInvoice(o);
    o.status = OrderStatus.invoiced;
    o.addEvent('invoiced', Session.userId, o.invoiceLabel);
    await db.put(Col.orders, o.toMap());
    await log('invoiced', 'Order', refId: o.id, details: '${o.invoiceLabel} ${shops.shopName(o.shopId)} ${_money(o.net)}');
    if (notify) changed();
    return null;
  }

  /// [delivererFor] picks the deliverer for each order (e.g. the salesman of its route).
  /// Why the last bulk invoice skipped an order (shown to the user).
  String lastSkipReason = '';

  Future<int> invoiceAll(List<SaleOrder> list, String Function(SaleOrder) delivererFor) async {
    var n = 0;
    lastSkipReason = '';
    for (final o in list) {
      final e = await invoice(o, deliverer: delivererFor(o), notify: false);
      if (e == null) {
        n++;
      } else if (lastSkipReason.isEmpty) {
        lastSkipReason = e;
      }
    }
    changed();
    return n;
  }

  /// One tap: invoice the orders and put them on the deliverer's van (load sheet made automatically).
  Future<String?> invoiceAndDispatch(List<SaleOrder> list, String deliverer) async {
    if (deliverer.isEmpty) return 'Select who will deliver';
    final invoiced = <SaleOrder>[];
    var reason = '';
    for (final o in list) {
      final err = await invoice(o, deliverer: deliverer, notify: false);
      if (err == null) {
        invoiced.add(o);
      } else if (reason.isEmpty) {
        reason = err;
      }
    }
    if (invoiced.isEmpty) {
      changed();
      return reason.isEmpty ? 'Nothing to invoice' : reason;
    }
    final routes = invoiced.map((o) => o.routeId).toSet();
    final err = await createLoadSheet(deliverer, invoiced, routeId: routes.length == 1 ? routes.first : '');
    if (err != null) {
      changed();
      return 'Invoices made, but dispatch failed: $err';
    }
    if (reason.isNotEmpty) return '${invoiced.length} invoiced & dispatched, ${list.length - invoiced.length} skipped:\n$reason';
    return null;
  }

  /// Change rates (up or down) on an order or an existing invoice.
  /// On an invoice the difference is posted to the shop khata & sales. Every change is tracked.
  Future<String?> editRates(SaleOrder o, Map<String, double> rates, String reason) async {
    if (o.status == OrderStatus.rejected || o.status == OrderStatus.cancelled) return 'This order is closed';
    final oldNet = o.net;
    final changes = <String>[];
    for (final i in o.items) {
      final r = rates[i.productId];
      if (r == null || (r - i.rate).abs() < 0.0001) continue;
      if (r <= 0) return '${inv.productName(i.productId)}: rate must be more than zero';
      changes.add('${inv.productName(i.productId)} ${i.rate.toStringAsFixed(2)} → ${r.toStringAsFixed(2)}');
      i.rate = r;
    }
    if (changes.isEmpty) return 'No rate changed';
    final rErr = rateError(o.items);
    if (rErr != null) return rErr;
    if (o.isInvoiced) {
      await accounts.postInvoiceEdit(
        refId: o.id,
        shopId: o.shopId,
        netDiff: oldNet - o.net,
        costDiff: 0,
        narration: 'Invoice ${o.invoiceLabel} rate change – ${shops.shopName(o.shopId)}',
      );
    }
    o.addEvent('rate', Session.userId,
        '${changes.join(', ')}${reason.trim().isEmpty ? '' : ' – ${reason.trim()}'} · ${_money(oldNet)} → ${_money(o.net)}');
    await db.put(Col.orders, o.toMap());
    await log('edited', o.isInvoiced ? 'Invoice rates' : 'Order rates', refId: o.id,
        details: '${o.isInvoiced ? o.invoiceLabel : '#${o.no}'}: ${changes.join(', ')}');
    changed();
    return null;
  }

  // ---------------- Load sheet & dispatch ----------------
  List<LoadSheet> get loadSheets {
    final l = db.all(Col.loadSheets).map(LoadSheet.fromMap).toList();
    l.sort((a, b) => b.date.compareTo(a.date));
    return l;
  }

  LoadSheet? loadSheet(String id) {
    final m = db.get(Col.loadSheets, id);
    return m == null ? null : LoadSheet.fromMap(m);
  }

  /// Aggregated pieces (qty + free) per product for a set of orders.
  Map<String, int> aggregate(List<SaleOrder> list) {
    final m = <String, int>{};
    for (final o in list) {
      for (final i in o.items) {
        m[i.productId] = (m[i.productId] ?? 0) + i.qty + i.freeQty;
      }
    }
    return m;
  }

  /// Invoiced orders → salesman's van (stock: warehouse → van).
  Future<String?> createLoadSheet(String salesmanId, List<SaleOrder> list, {String routeId = ''}) async {
    if (salesmanId.isEmpty) return 'Select a salesman';
    if (list.isEmpty) return 'Select at least one invoiced order';
    if (list.any((o) => o.status != OrderStatus.invoiced)) return 'Only invoiced orders can be dispatched';
    final items = aggregate(list);
    final short = <String>[];
    items.forEach((pid, q) {
      final have = inv.warehouseQty(pid);
      if (have < q) short.add('${inv.productName(pid)} (need $q, have $have)');
    });
    if (short.isNotEmpty) return 'Short stock in warehouse:\n${short.join('\n')}';

    final ls = LoadSheet(
      id: newId(),
      no: db.nextNo(Col.loadSheets),
      routeId: routeId,
      salesmanId: salesmanId,
      orderIds: list.map((o) => o.id).toList(),
      items: items,
      createdBy: Session.userId,
    );
    await db.put(Col.loadSheets, ls.toMap());
    await inv.loadOut(salesmanId, items, ls.id);
    for (final o in list) {
      o.status = OrderStatus.dispatched;
      o.salesmanId = salesmanId;
      o.loadSheetId = ls.id;
      o.addEvent('dispatched', Session.userId, 'Load sheet #${ls.no}');
      await db.put(Col.orders, o.toMap());
    }
    await log('dispatched', 'Load Sheet', refId: ls.id, details: '#${ls.no} – ${list.length} invoices');
    changed();
    return null;
  }

  /// Returns remaining van stock (incl. returned items) to the warehouse and closes the sheet.
  Future<String?> closeLoadSheet(LoadSheet ls) async {
    if (ls.status == 'closed') return 'Already closed';
    final open = ls.orderIds
        .map(byId)
        .whereType<SaleOrder>()
        .where((o) => o.status == OrderStatus.dispatched || o.status == OrderStatus.loaded);
    if (open.isNotEmpty) return '${open.length} orders are not delivered yet';
    await inv.loadIn(ls.salesmanId, ls.id);
    ls.status = 'closed';
    ls.closedAt = DateTime.now();
    await db.put(Col.loadSheets, ls.toMap());
    await log('closed', 'Load Sheet', refId: ls.id, details: '#${ls.no}');
    changed();
    return null;
  }

  // ---------------- Delivery ----------------
  bool _onVan(SaleOrder o) => o.status == OrderStatus.dispatched || o.status == OrderStatus.loaded;

  /// Old builds put orders on the van before invoicing – invoice them now.
  Future<void> _legacyInvoice(SaleOrder o) async {
    if (o.status == OrderStatus.loaded && o.invoicedAt == null) await _postInvoice(o);
  }

  Future<void> _consumeFromVan(SaleOrder o) async {
    for (final i in o.items) {
      await inv.consume(i.productId, StockLoc.van(o.salesmanId), i.qty + i.freeQty, 'sale', o.id);
    }
  }

  /// Delivered as invoiced – nothing returned.
  Future<String?> markDelivered(SaleOrder o) async {
    if (!_onVan(o)) return 'Order is not on the van';
    await _legacyInvoice(o);
    await _consumeFromVan(o);
    o.status = OrderStatus.delivered;
    o.deliveredAt = DateTime.now();
    o.addEvent('delivered', Session.userId);
    await db.put(Col.orders, o.toMap());
    await tracking.checkIn(PingKind.visit, o.id, 'Delivered ${o.invoiceLabel}');
    await log('delivered', 'Order', refId: o.id, details: '${o.invoiceLabel} ${shops.shopName(o.shopId)} ${_money(o.net)}');
    changed();
    return null;
  }

  /// Shop returned some items at delivery: invoice is edited (only reductions), khata & accounts adjusted,
  /// returned stock stays on the van (goes back to warehouse at load-in). Every change is logged.
  Future<String?> deliverWithReturn(SaleOrder o, Map<String, int> newQty, String reason) async {
    if (!_onVan(o)) return 'Order is not on the van';
    if (reason.trim().isEmpty) return 'Enter the reason for the return';
    await _legacyInvoice(o);

    final oldNet = o.net;
    final oldCost = _cost(o.items);
    final changes = <String>[];
    final newItems = <OrderItem>[];
    for (final i in o.items) {
      final q = newQty[i.productId] ?? i.qty;
      if (q > i.qty) return '${inv.productName(i.productId)}: cannot deliver more than invoiced';
      if (q == i.qty) {
        newItems.add(i);
        continue;
      }
      final name = inv.productName(i.productId);
      changes.add(q == 0 ? 'Returned all $name (${i.qty} pcs)' : '$name ${i.qty} → $q pcs');
      if (q > 0) {
        final p = inv.product(i.productId);
        final (free, pct) = p == null ? (0, i.discountPct) : shops.applySchemes(p.id, q);
        newItems.add(OrderItem(
          productId: i.productId,
          qty: q,
          freeQty: free > i.freeQty ? i.freeQty : free,
          rate: i.rate,
          discountPct: pct,
          listRate: i.listRate,
        ));
      }
    }
    if (changes.isEmpty) return 'Nothing changed – use "Delivered" instead';

    o.items = newItems;
    if (o.items.isEmpty) o.extraDiscount = 0;
    if (o.extraDiscount > o.gross - o.itemDiscount) o.extraDiscount = (o.gross - o.itemDiscount).clamp(0, double.infinity).toDouble();
    final netDiff = oldNet - o.net;
    final costDiff = oldCost - _cost(o.items);
    await accounts.postInvoiceEdit(
      refId: o.id,
      shopId: o.shopId,
      netDiff: netDiff,
      costDiff: costDiff,
      narration: 'Invoice ${o.invoiceLabel} edited at delivery – ${shops.shopName(o.shopId)}',
    );
    o.editLog.add(EditLog(userId: Session.userId, text: '${changes.join(', ')} – $reason'));
    o.addEvent(o.items.isEmpty ? 'cancelled' : 'returned', Session.userId,
        '${changes.join(', ')} – $reason · ${_money(oldNet)} → ${_money(o.net)}');

    if (o.items.isEmpty) {
      o.status = OrderStatus.cancelled; // shop refused everything; stock stays on van
    } else {
      await _consumeFromVan(o);
      o.status = OrderStatus.delivered;
    }
    o.deliveredAt = DateTime.now();
    await db.put(Col.orders, o.toMap());
    await tracking.checkIn(PingKind.visit, o.id, 'Delivered ${o.invoiceLabel} (with return)');
    await log('edited', 'Invoice (return at delivery)', refId: o.id,
        details: '${o.invoiceLabel}: ${changes.join(', ')} – $reason · ${_money(oldNet)} → ${_money(o.net)}');
    changed();
    return null;
  }
}
