import '../models/base_model.dart';
import '../models/order.dart';
import '../models/price_list.dart';
import '../models/product.dart';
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

  /// Carton rates for this customer's list (wholesale style); retail lists & walk-in see per piece.
  bool ctnRates(String shopId) {
    if (shopId.isEmpty || shopId == 'walk-in') return false;
    return priceList(customerList(shopId)).perCarton;
  }

  // ---------------- Price lists ----------------
  /// Retail + Wholesale (built-in) + custom lists made by the admin.
  List<PriceList> get priceLists {
    final m = db.get(Col.appSettings, 'priceLists');
    final custom = [for (final e in ((m?['lists'] as List?) ?? const [])) PriceList.fromMap(e as Map)]
        .where((l) => !l.builtIn && l.id.isNotEmpty)
        .toList();
    return [
      PriceList(id: PriceList.retail, name: 'Retail', base: PriceList.retail, perCarton: false),
      PriceList(id: PriceList.wholesale, name: 'Wholesale', base: PriceList.wholesale, perCarton: true),
      ...custom,
    ];
  }

  PriceList priceList(String id) =>
      priceLists.firstWhere((l) => l.id == id, orElse: () => priceLists.first);

  String priceListName(String id) => priceList(id).name;

  /// List new customers get (admin can change; Retail by default).
  String get defaultPriceList {
    final v = toS(_general['defaultPriceList']);
    return priceLists.any((l) => l.id == v) ? v : PriceList.retail;
  }

  /// The customer's list ('' shop / walk-in → default list).
  String customerList(String shopId) {
    if (shopId.isEmpty || shopId == 'walk-in') return defaultPriceList;
    final s = shop(shopId);
    if (s == null) return defaultPriceList;
    if (s.priceListId.isNotEmpty && priceLists.any((l) => l.id == s.priceListId)) return s.priceListId;
    return s.isRetail ? PriceList.retail : PriceList.wholesale; // older shops: from price type
  }

  /// Rate per PIECE of a product in a list.
  double listRate(Product p, String listId) {
    final l = priceList(listId);
    final own = l.builtIn ? null : l.rates[p.id];
    if (own != null && own > 0) return own;
    final base = l.builtIn ? l.id : l.base;
    return base == PriceList.retail && p.rp > 0 ? p.rp : p.tp;
  }

  Future<void> _saveLists(List<PriceList> custom) async {
    await db.put(Col.appSettings, {'id': 'priceLists', 'lists': custom.map((e) => e.toMap()).toList()});
  }

  Future<String?> savePriceList(PriceList l) async {
    if (l.builtIn) return 'Retail and Wholesale come from the product prices – edit the products';
    if (l.name.trim().isEmpty) return 'List name is required';
    final custom = priceLists.where((x) => !x.builtIn).toList();
    if (priceLists.any((x) => x.id != l.id && x.name.trim().toLowerCase() == l.name.trim().toLowerCase())) {
      return '"${l.name}" already exists';
    }
    final i = custom.indexWhere((x) => x.id == l.id);
    i < 0 ? custom.add(l) : custom[i] = l;
    await _saveLists(custom);
    await log(i < 0 ? 'created' : 'edited', 'Price list', details: '${l.name} (${l.rates.length} rates)');
    changed();
    return null;
  }

  /// Delete a custom list; its customers go back to the default list.
  Future<String?> deletePriceList(String id) async {
    final l = priceList(id);
    if (l.builtIn) return 'Retail and Wholesale cannot be deleted';
    var moved = 0;
    for (final s in shops.where((x) => x.priceListId == id)) {
      s.priceListId = defaultPriceList == id ? PriceList.retail : defaultPriceList;
      s.priceType = s.priceListId == PriceList.wholesale ? 'wholesale' : 'retail';
      await db.put(Col.shops, s.toMap());
      moved++;
    }
    await _saveLists(priceLists.where((x) => !x.builtIn && x.id != id).toList());
    if (toS(_general['defaultPriceList']) == id) await setRule('defaultPriceList', PriceList.retail);
    await log('deleted', 'Price list', details: '${l.name} ($moved customers moved)');
    changed();
    return null;
  }

  /// Give a list to every shop (of one route, or all).
  Future<int> assignPriceList(String listId, {String? routeId}) async {
    var n = 0;
    for (final s in shops) {
      if (routeId != null && s.routeId != routeId) continue;
      if (customerList(s.id) == listId && s.priceListId == listId) continue;
      s.priceListId = listId;
      s.priceType = listId == PriceList.wholesale ? 'wholesale' : (listId == PriceList.retail ? 'retail' : s.priceType);
      await db.put(Col.shops, s.toMap());
      n++;
    }
    await log('edited', 'Shop price list', details: '$n shops → ${priceListName(listId)}${routeId == null ? '' : ' (route ${routeName(routeId)})'}');
    changed();
    return n;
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
      // only admin decides credit limits and the price list
      s.creditLimit = isNew ? defaultCreditLimit : (old?.creditLimit ?? 0);
      s.priceListId = isNew ? defaultPriceList : (old?.priceListId ?? '');
      s.priceType = isNew ? (defaultPriceList == PriceList.wholesale ? 'wholesale' : 'retail') : (old?.priceType ?? 'wholesale');
    } else if (isNew && s.creditLimit == 0) {
      s.creditLimit = defaultCreditLimit;
    }
    if (s.priceListId == PriceList.wholesale) s.priceType = 'wholesale';
    if (s.priceListId == PriceList.retail) s.priceType = 'retail';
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

  // ---------------- Payment terms & overdue alert (Business rules) ----------------
  /// Bill must be cleared within this many days of the bill date (default 15).
  int get paymentDays {
    final v = toI(_general['paymentDays']);
    return v > 0 ? v : 15;
  }

  /// Bills older than this and not cleared are alerted (default 20 days).
  int get alertDays {
    final v = toI(_general['alertDays']);
    return v > 0 ? v : 20;
  }

  DateTime dueDate(SaleOrder o) {
    final b = o.invoicedAt ?? o.date;
    final d = DateTime(b.year, b.month, b.day);
    return d.add(Duration(days: o.payDays > 0 ? o.payDays : paymentDays));
  }

  /// Unpaid bills older than [alertDays] (field users: only their own).
  List<PendingBill> overdueBills() =>
      allPendingBills().where((b) => b.pending > 0.5 && !b.order.previous && b.ageDays > alertDays).toList()
        ..sort((a, b) => b.ageDays.compareTo(a.ageDays));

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

  /// Company-wise payment scheme, per carton: {companyId: {slabs: [{days, value}], after: value}}.
  /// e.g. Deer: within 20 days → 120/ctn, after that → 90/ctn. Hilal: 50/ctn (any day).
  Map<String, dynamic> get companySchemes => Map<String, dynamic>.from((earlyPay['companies'] as Map?) ?? const {});

  /// (slabs sorted by days, value after the last slab) for a company; null = no scheme.
  (List<(int, double)>, double)? companyScheme(String companyId) {
    final m = companySchemes[companyId];
    if (m is! Map) return null;
    final slabs = <(int, double)>[
      for (final e in (m['slabs'] as List? ?? const []))
        if (e is Map && toI(e['days']) > 0 && toD(e['value']) > 0) (toI(e['days']), toD(e['value'])),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final after = toD(m['after']);
    if (slabs.isEmpty && after <= 0) return null;
    return (slabs, after);
  }

  Future<void> saveCompanyScheme(String companyId, List<(int, double)> slabs, double after) async {
    final all = companySchemes;
    if (slabs.isEmpty && after <= 0) {
      all.remove(companyId);
    } else {
      all[companyId] = {
        'slabs': [for (final s in slabs) {'days': s.$1, 'value': s.$2}],
        'after': after,
      };
    }
    await setRule('earlyPay', {...earlyPay, 'companies': all});
  }

  /// Per-carton scheme of a company for a bill of this age (0 = none).
  double schemePerCtn(String companyId, int ageDays) {
    final sc = companyScheme(companyId);
    if (sc == null) return 0;
    for (final s in sc.$1) {
      if (ageDays <= s.$1) return s.$2;
    }
    return sc.$2;
  }

  /// Scheme / early payment discount this bill earns if it is cleared in full now (0 = none).
  /// Company-wise per carton when company schemes are set; otherwise the old single rule.
  /// Never more than the bill. Days are counted from the invoice date; the day of the FULL clearing decides.
  double earlyDiscountFor(SaleOrder o, [DateTime? at]) {
    if (o.previous || o.invoiceNo <= 0) return 0;
    final age = billAgeDays(o, at);
    double d = 0;
    if (companySchemes.isNotEmpty) {
      final ctnsByCo = <String, double>{};
      for (final i in o.items) {
        final pm = db.get(Col.products, i.productId);
        if (pm == null) continue;
        final ppc = (toI(pm['piecesPerBox']).clamp(1, 1 << 30) * toI(pm['boxesPerCarton']).clamp(1, 1 << 30)).toDouble();
        final co = toS(pm['companyId']);
        ctnsByCo[co] = (ctnsByCo[co] ?? 0) + i.qty / ppc;
      }
      for (final e in ctnsByCo.entries) {
        d += schemePerCtn(e.key, age) * e.value.floorToDouble(); // full cartons only
      }
    } else {
      final slabs = earlyPaySlabs;
      if (slabs.isEmpty) return 0;
      (int, double)? hit;
      for (final s in slabs) {
        if (age <= s.$1) {
          hit = s;
          break;
        }
      }
      if (hit == null) return 0;
      switch (earlyPayType) {
        case 'ctn':
          var ctns = 0.0;
          for (final i in o.items) {
            final pm = db.get(Col.products, i.productId);
            final ppc = pm == null ? 1 : (toI(pm['piecesPerBox']).clamp(1, 1 << 30) * toI(pm['boxesPerCarton']).clamp(1, 1 << 30));
            ctns += i.qty / ppc;
          }
          d = hit.$2 * ctns.floorToDouble();
          break;
        case 'pct':
          d = o.net * hit.$2 / 100;
          break;
        default:
          d = hit.$2;
      }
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
