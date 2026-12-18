import '../models/base_model.dart';
import '../models/order.dart';
import '../models/shop.dart';
import '../models/user.dart';
import '../services/local_db.dart';
import 'accounts_controller.dart';
import 'base_controller.dart';

class CreditCheck {
  /// Full shop khata – used for the limit rules (never shown to a booker / salesman).
  final double realOutstanding;
  final double limit;
  final double orderAmount;

  /// What the user may see: a booker / salesman sees only his own bills of this shop.
  final double outstanding;
  final bool scoped;
  CreditCheck(this.realOutstanding, this.limit, this.orderAmount, {double? mine})
      : outstanding = mine ?? realOutstanding,
        scoped = mine != null;

  bool get hasLimit => limit > 0;
  double get afterOrder => outstanding + orderAmount;
  bool get exceeds => hasLimit && realOutstanding + orderAmount > limit;
  bool get nearLimit => hasLimit && !exceeds && realOutstanding + orderAmount > limit * 0.85;
  /// Hidden from bookers (it would reveal other bookers' amounts).
  bool get showAvailable => !scoped;
  double get available => hasLimit ? (limit - realOutstanding).clamp(0, double.infinity).toDouble() : double.infinity;
}

class PendingBill {
  final SaleOrder order;
  final double recovered;
  PendingBill(this.order, this.recovered);
  double get pending => order.net - order.paidNow - recovered;
  int get ageDays => DateTime.now().difference(order.invoicedAt ?? order.date).inDays;
}

class ShopController extends BaseController {
  final AccountsController accounts;
  ShopController(this.accounts);

  // ---------------- Routes ----------------
  List<RouteModel> get routes {
    final l = db.all(Col.routes).map(RouteModel.fromMap).toList();
    l.sort((a, b) => a.name.compareTo(b.name));
    return l;
  }

  RouteModel? route(String id) {
    final m = db.get(Col.routes, id);
    return m == null ? null : RouteModel.fromMap(m);
  }

  String routeName(String id) => route(id)?.name ?? '-';

  /// Wholesale shops buy in cartons → rates are shown per carton. Retail shops & walk-in see per piece.
  bool ctnRates(String shopId) {
    if (shopId.isEmpty || shopId == 'walk-in') return false;
    final s = shop(shopId);
    return s != null && !s.isRetail;
  }

  Future<String?> saveRoute(RouteModel r, {bool isNew = false}) async {
    if (r.name.trim().isEmpty) return 'Route name is required';
    await db.put(Col.routes, r.toMap());
    await log(isNew ? 'created' : 'edited', 'Route', refId: r.id, details: r.name);
    changed();
    return null;
  }

  // ---------------- Shops ----------------
  List<Shop> get shops {
    final l = db.all(Col.shops).map(Shop.fromMap).toList();
    l.sort((a, b) => a.name.compareTo(b.name));
    return l;
  }

  List<Shop> get activeShops => shops.where((s) => s.active).toList();

  List<Shop> shopsOnRoute(String routeId) => activeShops.where((s) => s.routeId == routeId).toList();

  Shop? shop(String id) {
    final m = db.get(Col.shops, id);
    return m == null ? null : Shop.fromMap(m);
  }

  String shopName(String id) => shop(id)?.name ?? '-';

  /// Admin: set wholesale / retail for every shop (of one route, or all).
  Future<int> setPriceTypes(String type, {String? routeId}) async {
    var n = 0;
    for (final s in shops) {
      if (routeId != null && s.routeId != routeId) continue;
      if (s.priceType == type) continue;
      s.priceType = type;
      await db.put(Col.shops, s.toMap());
      n++;
    }
    await log('edited', 'Shop price type', details: '$n shops → $type${routeId == null ? '' : ' (route ${routeName(routeId)})'}');
    changed();
    return n;
  }

  Future<String?> saveShop(Shop s, {bool isNew = false}) async {
    if (s.name.trim().isEmpty) return 'Shop name is required';
    if (s.khataNo.trim().isNotEmpty &&
        shops.any((x) => x.id != s.id && x.khataNo.trim().toLowerCase() == s.khataNo.trim().toLowerCase())) {
      return 'Khata no. already used by another shop';
    }
    final old = isNew ? null : shop(s.id);
    final admin = Session.user?.role.isAdminLevel ?? false;
    if (!admin) {
      // only admin decides credit limits and the price type (wholesale / retail)
      s.creditLimit = isNew ? defaultCreditLimit : (old?.creditLimit ?? 0);
      s.priceType = old?.priceType ?? 'wholesale';
    } else if (isNew && s.creditLimit == 0) {
      s.creditLimit = defaultCreditLimit;
    }
    await db.put(Col.shops, s.toMap());
    var details = s.name;
    if (old != null && old.creditLimit != s.creditLimit) {
      details += ' – credit limit ${old.creditLimit.toStringAsFixed(0)} → ${s.creditLimit.toStringAsFixed(0)}';
    }
    await log(isNew ? 'created' : 'edited', 'Shop', refId: s.id, details: details);
    changed();
    return null;
  }

  /// Save only the GPS point of a shop (standing at the shop). Other shop details are never touched.
  Future<String?> saveShopLocation(String shopId, double lat, double lng, {double accuracy = 0}) async {
    final m = db.get(Col.shops, shopId);
    if (m == null) return 'Shop not found';
    final s = Shop.fromMap(m);
    final had = s.lat != null;
    s.lat = lat;
    s.lng = lng;
    await db.put(Col.shops, s.toMap());
    await log(had ? 'location updated' : 'location saved', 'Shop', refId: s.id,
        details: '${s.name} (${routeName(s.routeId)}) ${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}'
            '${accuracy > 0 ? ' ±${accuracy.toStringAsFixed(0)} m' : ''}');
    changed();
    return null;
  }

  // ---------------- Own portal (booker / salesman see only their shops) ----------------
  /// null = sees everything (owner, manager, office staff).
  Set<String>? get _myRouteIds {
    final u = Session.user;
    if (u == null || !u.role.isField) return null;
    return u.allRouteIds;
  }

  /// Shops of invoices this field user has to deliver (even if not on their route).
  Set<String> get _myDeliveryShops {
    final me = Session.userId;
    return {
      for (final m in db.all(Col.orders))
        if (toS(m['salesmanId']) == me) toS(m['shopId'])
    };
  }

  List<Shop> get myShops {
    final r = _myRouteIds;
    if (r == null) return shops;
    final extra = _myDeliveryShops;
    return shops.where((s) => r.contains(s.routeId) || extra.contains(s.id)).toList();
  }

  List<Shop> get myActiveShops => myShops.where((s) => s.active).toList();

  bool canSeeShop(String shopId) {
    final r = _myRouteIds;
    if (r == null) return true;
    final s = shop(shopId);
    return s != null && (r.contains(s.routeId) || _myDeliveryShops.contains(shopId));
  }

  List<RouteModel> get myRoutes {
    final r = _myRouteIds;
    if (r == null) return routes;
    return routes.where((x) => r.contains(x.id)).toList();
  }

  /// Total outstanding of a booker's shops (for the booker credit limit).
  /// A booker's own udhaar in the market: pending on bills he booked / delivered (for his credit limit).
  double userExposure(AppUser u) => pendingOfUser(u.id);

  /// Credit limit given automatically to new shops (set by admin, synced to all phones).
  // ---------------- Business rules (admin, Settings → Business rules) ----------------
  Map<String, dynamic> get _general => db.get(Col.appSettings, 'general') ?? const {};
  /// Bookers can book only the stock that is available (warehouse − already booked / invoiced).
  bool get ruleBookStock => _general['ruleBookStock'] != false;
  /// Owner / manager may still book without stock (e.g. goods arriving).
  bool get ruleAdminNoStock => _general['ruleAdminNoStock'] == true;
  /// A shop cannot return more than it bought in the last [ruleReturnDays] days.
  bool get ruleReturnLimit => _general['ruleReturnLimit'] != false;
  int get ruleReturnDays => toI(_general['ruleReturnDays']) > 0 ? toI(_general['ruleReturnDays']) : 90;

  Object? generalRule(String key) => _general[key];

  Future<void> setRule(String key, Object value) async {
    final m = Map<String, dynamic>.from(db.get(Col.appSettings, 'general') ?? {'id': 'general'});
    m['id'] = 'general';
    m[key] = value;
    await db.put(Col.appSettings, m);
    await log('edited', 'Business rule', details: '$key = $value');
    changed();
  }

  /// Recovered amount per bill. [approvedOnly] = only slips approved by cashier/admin (what the khata shows).
  Map<String, double> recoveredByBill({bool approvedOnly = false}) {
    final approvedSlips = approvedOnly
        ? {for (final s in db.all(Col.slips)) if (s['status'] == 'approved') toS(s['id'])}
        : const <String>{};
    final out = <String, double>{};
    for (final r in db.all(Col.recoveries)) {
      final oid = toS(r['orderId']);
      if (oid.isEmpty) continue;
      if (approvedOnly && !approvedSlips.contains(toS(r['slipId']))) continue;
      out[oid] = (out[oid] ?? 0) + toD(r['amount']) + toD(r['discount']); // early payment discount also clears the bill
    }
    return out;
  }

  // ---------------- Early payment discount (Business rules) ----------------
  /// {type: bill | ctn | pct, slabs: [{days, value}]} – bill paid in full within [days] gets [value] off.
  Map<String, dynamic> get earlyPay => Map<String, dynamic>.from((_general['earlyPay'] as Map?) ?? const {});

  String get earlyPayType {
    final t = toS(earlyPay['type']);
    return const ['bill', 'ctn', 'pct'].contains(t) ? t : 'bill';
  }

  /// Slabs sorted by days (shortest first), only valid ones.
  List<(int, double)> get earlyPaySlabs {
    final l = <(int, double)>[
      for (final e in (earlyPay['slabs'] as List? ?? const []))
        if (e is Map && toI(e['days']) > 0 && toD(e['value']) > 0) (toI(e['days']), toD(e['value'])),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return l;
  }

  Future<void> saveEarlyPay(String type, List<(int, double)> slabs) async {
    await setRule('earlyPay', {
      'type': type,
      'slabs': [for (final s in slabs) {'days': s.$1, 'value': s.$2}],
    });
  }

  /// Days since the bill was made (calendar days, bill day = 0).
  int billAgeDays(SaleOrder o, [DateTime? at]) {
    final b = o.invoicedAt ?? o.date;
    final t = at ?? DateTime.now();
    return DateTime(t.year, t.month, t.day).difference(DateTime(b.year, b.month, b.day)).inDays;
  }

  /// Early payment discount this bill earns if it is cleared now (0 = none). Never more than the bill.
  double earlyDiscountFor(SaleOrder o, [DateTime? at]) {
    if (o.previous || o.invoiceNo <= 0) return 0;
    final slabs = earlyPaySlabs;
    if (slabs.isEmpty) return 0;
    final age = billAgeDays(o, at);
    (int, double)? hit;
    for (final s in slabs) {
      if (age <= s.$1) {
        hit = s;
        break;
      }
    }
    if (hit == null) return 0;
    double d;
    switch (earlyPayType) {
      case 'ctn':
        var ctns = 0.0;
        for (final i in o.items) {
          final pm = db.get(Col.products, i.productId);
          final ppc = pm == null ? 1 : (toI(pm['piecesPerBox']).clamp(1, 1 << 30) * toI(pm['boxesPerCarton']).clamp(1, 1 << 30));
          ctns += i.qty / ppc;
        }
        d = hit.$2 * ctns.floorToDouble(); // full cartons only
        break;
      case 'pct':
        d = o.net * hit.$2 / 100;
        break;
      default:
        d = hit.$2;
    }
    d = (d * 100).roundToDouble() / 100;
    return d > o.net ? o.net : d;
  }

  double get defaultCreditLimit => toD(db.get(Col.appSettings, 'general')?['defaultCreditLimit']);

  Future<void> setDefaultCreditLimit(double v) async {
    final m = Map<String, dynamic>.from(db.get(Col.appSettings, 'general') ?? {'id': 'general'});
    m['id'] = 'general';
    m['defaultCreditLimit'] = v;
    await db.put(Col.appSettings, m);
    await log('edited', 'Credit limit', details: 'Default for new shops: ${v.toStringAsFixed(0)}');
    changed();
  }

  /// Admin: set many shops' limits at once.
  Future<void> setLimits(Map<String, double> limits) async {
    final changedNames = <String>[];
    for (final e in limits.entries) {
      final s = shop(e.key);
      if (s == null || (s.creditLimit - e.value).abs() < 0.5) continue;
      changedNames.add('${s.name}: ${s.creditLimit.toStringAsFixed(0)} → ${e.value.toStringAsFixed(0)}');
      s.creditLimit = e.value;
      await db.put(Col.shops, s.toMap());
    }
    if (changedNames.isNotEmpty) {
      await log('edited', 'Credit limits', details: changedNames.join('; '));
      changed();
    }
  }

  // ---------------- Credit ----------------
  double outstanding(String shopId) => accounts.shopBalance(shopId);

  CreditCheck creditCheck(String shopId, double orderAmount) {
    final s = shop(shopId);
    return CreditCheck(outstanding(shopId), s?.creditLimit ?? 0, orderAmount, mine: isScoped ? myOutstanding(shopId) : null);
  }

  // ---------------- Booker / salesman privacy ----------------
  /// Field users (booker / salesman) see only their own bills, never another booker's.
  bool get isScoped => Session.user?.role.isField ?? false;

  bool _ownsOrder(Map<String, dynamic> m) {
    final me = Session.userId;
    return toS(m['bookerId']) == me || toS(m['salesmanId']) == me;
  }

  /// Shop balances the current user may see: full khata for office staff, own bills for field users.
  Map<String, double> myShopBalances() {
    if (!isScoped) return accounts.allShopBalances();
    final rec = recoveredByBill();
    final out = <String, double>{};
    for (final m in db.all(Col.orders)) {
      if (!OrderStatus.billed.contains(toS(m['status'])) || !_ownsOrder(m)) continue;
      final o = SaleOrder.fromMap(m);
      final left = o.net - o.paidNow - (rec[o.id] ?? 0);
      if (left > 0.5) out[o.shopId] = (out[o.shopId] ?? 0) + left;
    }
    return out;
  }

  double myOutstanding(String shopId) => isScoped ? (myShopBalances()[shopId] ?? 0) : outstanding(shopId);

  /// Delivered bills of a shop that are not fully recovered (bill-wise).
  /// Every unpaid invoice of every shop (one pass) – for booker-wise outstanding.
  /// Counts only approved recoveries, so it matches the shop khata ("By shop" tab).
  List<PendingBill> allPendingBills() {
    final recovered = recoveredByBill(approvedOnly: true);
    final out = <PendingBill>[];
    final scoped = isScoped;
    for (final m in db.all(Col.orders)) {
      if (!OrderStatus.billed.contains(toS(m['status']))) continue;
      if (scoped && !_ownsOrder(m)) continue;
      final o = SaleOrder.fromMap(m);
      final pb = PendingBill(o, recovered[o.id] ?? 0);
      if (pb.pending > 0.5) out.add(pb);
    }
    return out;
  }

  /// Everything still owed on bills booked / delivered by [userId] (all recoveries counted, incl. today's slip).
  double pendingOfUser(String userId) {
    final rec = recoveredByBill();
    var t = 0.0;
    for (final m in db.all(Col.orders)) {
      if (!OrderStatus.billed.contains(toS(m['status']))) continue;
      if (toS(m['bookerId']) != userId && toS(m['salesmanId']) != userId) continue;
      final o = SaleOrder.fromMap(m);
      final left = o.net - o.paidNow - (rec[o.id] ?? 0);
      if (left > 0.5) t += left;
    }
    return t;
  }

  List<PendingBill> pendingBills(String shopId) {
    final recovered = <String, double>{};
    for (final r in db.all(Col.recoveries)) {
      final oid = toS(r['orderId']);
      if (oid.isEmpty) continue;
      recovered[oid] = (recovered[oid] ?? 0) + toD(r['amount']) + toD(r['discount']);
    }
    final out = <PendingBill>[];
    final scoped = isScoped;
    for (final m in db.all(Col.orders)) {
      if (toS(m['shopId']) != shopId || !OrderStatus.billed.contains(toS(m['status']))) continue;
      if (scoped && !_ownsOrder(m)) continue; // a booker never sees another booker's bill
      final o = SaleOrder.fromMap(m);
      final pb = PendingBill(o, recovered[o.id] ?? 0);
      if (pb.pending > 0.5) out.add(pb);
    }
    out.sort((a, b) => a.order.invoiceNo.compareTo(b.order.invoiceNo));
    return out;
  }

  // ---------------- Schemes ----------------
  List<Scheme> get schemes => db.all(Col.schemes).map(Scheme.fromMap).toList()..sort((a, b) => a.name.compareTo(b.name));

  Future<String?> saveScheme(Scheme s, {bool isNew = false}) async {
    if (s.name.trim().isEmpty) return 'Scheme name is required';
    if (s.type != SchemeType.discount && s.minQty <= 0) return 'Minimum quantity is required';
    await db.put(Col.schemes, s.toMap());
    await log(isNew ? 'created' : 'edited', 'Scheme', refId: s.id, details: '${s.name}: ${s.description}');
    changed();
    return null;
  }

  /// Returns (freeQty, discountPct) for a product & quantity.
  (int, double) applySchemes(String productId, int qty) {
    var free = 0;
    var pct = 0.0;
    var slab = 0.0;
    for (final s in schemes.where((s) => s.active && (s.productId.isEmpty || s.productId == productId))) {
      switch (s.type) {
        case SchemeType.free:
          if (s.minQty > 0 && qty >= s.minQty) free += (qty ~/ s.minQty) * s.freeQty;
          break;
        case SchemeType.slab:
          if (qty >= s.minQty && s.percent > slab) slab = s.percent;
          break;
        case SchemeType.discount:
          pct += s.percent;
          break;
      }
    }
    return (free, pct + slab);
  }
}
