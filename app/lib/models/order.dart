import 'base_model.dart';

class OrderStatus {
  static const pending = 'pending'; // booked, waiting approval
  static const approved = 'approved'; // approved, waiting invoice
  static const invoiced = 'invoiced'; // invoice made (posted to khata), waiting dispatch
  static const dispatched = 'dispatched'; // on salesman's van (load sheet)
  static const delivered = 'delivered'; // delivered to shop (final)
  static const rejected = 'rejected';
  static const cancelled = 'cancelled'; // shop refused the whole invoice
  static const loaded = 'loaded'; // legacy (old builds) – treated like dispatched without invoice

  static const all = [pending, approved, invoiced, dispatched, delivered, rejected, cancelled];

  /// Statuses where the invoice exists and is posted to the shop khata.
  static const billed = [invoiced, dispatched, delivered];
}

class OrderItem {
  String productId;
  int qty; // pieces
  int freeQty; // scheme free pieces
  double rate; // per piece (TP or booker-adjusted)
  double discountPct;
  double listRate; // TP at the time of booking (to show rate changes)

  OrderItem({
    required this.productId,
    this.qty = 0,
    this.freeQty = 0,
    this.rate = 0,
    this.discountPct = 0,
    double? listRate,
  }) : listRate = listRate ?? rate;

  bool get rateChanged => (rate - listRate).abs() > 0.0001;

  double get gross => qty * rate;
  double get discount => gross * discountPct / 100;
  double get amount => gross - discount;

  OrderItem copy() =>
      OrderItem(productId: productId, qty: qty, freeQty: freeQty, rate: rate, discountPct: discountPct, listRate: listRate);

  Map<String, dynamic> toMap() => {
        'productId': productId,
        'qty': qty,
        'freeQty': freeQty,
        'rate': rate,
        'discountPct': discountPct,
        'listRate': listRate,
      };

  factory OrderItem.fromMap(Map<String, dynamic> m) => OrderItem(
        productId: toS(m['productId']),
        qty: toI(m['qty']),
        freeQty: toI(m['freeQty']),
        rate: toD(m['rate']),
        discountPct: toD(m['discountPct']),
        listRate: m['listRate'] == null ? null : toD(m['listRate']),
      );
}

/// Log of every change a salesman makes before invoicing.
class EditLog {
  String userId;
  DateTime time;
  String text;

  EditLog({required this.userId, required this.text, DateTime? time}) : time = time ?? DateTime.now();

  Map<String, dynamic> toMap() => {'userId': userId, 'time': time.toIso8601String(), 'text': text};

  factory EditLog.fromMap(Map<String, dynamic> m) =>
      EditLog(userId: toS(m['userId']), text: toS(m['text']), time: toDt(m['time']));
}

/// One step in an order / invoice's life (for tracking).
class OrderEvent {
  String status; // booked, approved, rejected, invoiced, dispatched, delivered, returned, cancelled
  String userId;
  DateTime time;
  String note;

  OrderEvent({required this.status, required this.userId, DateTime? time, this.note = ''}) : time = time ?? DateTime.now();

  Map<String, dynamic> toMap() => {'status': status, 'userId': userId, 'time': time.toIso8601String(), 'note': note};

  factory OrderEvent.fromMap(Map<String, dynamic> m) =>
      OrderEvent(status: toS(m['status']), userId: toS(m['userId']), time: toDt(m['time']), note: toS(m['note']));
}

/// Invoice numbers 1001+ are the separate invoice series (INV-1001); older ones were the order no.
/// INV-0001 style (4 digits; bigger numbers just grow: INV-12345).
String invoiceLabelOf(int n) => n <= 0 ? '-' : 'INV-${n.toString().padLeft(4, '0')}';

class SaleOrder implements BaseModel {
  @override
  final String id;
  int no; // order / bill no.
  String shopId;
  String bookerId;
  String salesmanId;
  String routeId;
  DateTime date;
  String status;
  List<OrderItem> items;

  /// Original booked items (kept for comparison after salesman edit)
  List<OrderItem> bookedItems;
  double extraDiscount;
  String notes;
  double? lat;
  double? lng;
  bool creditHold; // exceeded credit limit, needs admin override
  bool counter; // counter sale / POS (walk-in or shop at the counter)
  String vanTripId; // spot sale from a van (Van Sale module) – '' otherwise
  bool vanCash; // van sale paid in cash (money with the salesman till closing); false = bank
  int printCount; // invoice printed / shared this many times (2nd time on = DUPLICATE COPY)
  int payDays; // payment terms fixed at invoice time: clear within this many days (0 = not set)
  double paidNow; // paid at the counter (cash / bank) – reduces the bill's pending
  String customerName; // walk-in customer name (counter sale)
  String customerPhone;
  bool previous; // old bill entered by admin (before the app) – no items, fixed amount
  double previousAmount;
  String oldBillNo;
  String customerAddress;
  bool creditOverridden;
  String approvedBy;
  String loadSheetId;
  int invoiceNo;
  DateTime? invoicedAt;
  DateTime? deliveredAt;
  List<EditLog> editLog;
  List<OrderEvent> history;

  SaleOrder({
    required this.id,
    required this.no,
    required this.shopId,
    this.bookerId = '',
    this.salesmanId = '',
    this.routeId = '',
    DateTime? date,
    this.status = OrderStatus.pending,
    List<OrderItem>? items,
    List<OrderItem>? bookedItems,
    this.extraDiscount = 0,
    this.notes = '',
    this.lat,
    this.lng,
    this.creditHold = false,
    this.counter = false,
    this.vanTripId = '',
    this.vanCash = false,
    this.printCount = 0,
    this.payDays = 0,
    this.paidNow = 0,
    this.customerName = '',
    this.customerPhone = '',
    this.previous = false,
    this.previousAmount = 0,
    this.oldBillNo = '',
    this.customerAddress = '',
    this.creditOverridden = false,
    this.approvedBy = '',
    this.loadSheetId = '',
    this.invoiceNo = 0,
    this.invoicedAt,
    this.deliveredAt,
    List<EditLog>? editLog,
    List<OrderEvent>? history,
  })  : date = date ?? DateTime.now(),
        items = items ?? [],
        bookedItems = bookedItems ?? [],
        editLog = editLog ?? [],
        history = history ?? [];

  double get gross => items.fold(0, (s, i) => s + i.gross);
  double get itemDiscount => items.fold(0, (s, i) => s + i.discount);
  double get net => previous ? previousAmount : gross - itemDiscount - extraDiscount;
  int get totalPieces => items.fold(0, (s, i) => s + i.qty + i.freeQty);
  bool get isInvoiced => OrderStatus.billed.contains(status);
  bool get rateChanged => items.any((i) => i.rateChanged);
  String get invoiceLabel => previous ? (oldBillNo.isNotEmpty ? 'Old #$oldBillNo' : 'Old bill') : invoiceLabelOf(invoiceNo);

  void addEvent(String status, String userId, [String note = '']) =>
      history.add(OrderEvent(status: status, userId: userId, note: note));

  @override
  Map<String, dynamic> toMap() => {
        'id': id,
        'no': no,
        'shopId': shopId,
        'bookerId': bookerId,
        'salesmanId': salesmanId,
        'routeId': routeId,
        'date': date.toIso8601String(),
        'status': status,
        'items': items.map((e) => e.toMap()).toList(),
        'bookedItems': bookedItems.map((e) => e.toMap()).toList(),
        'extraDiscount': extraDiscount,
        'notes': notes,
        'lat': lat,
        'lng': lng,
        'creditHold': creditHold,
        'counter': counter,
        'vanTripId': vanTripId,
        'vanCash': vanCash,
        'printCount': printCount,
        'payDays': payDays,
        'paidNow': paidNow,
        'customerName': customerName,
        'customerPhone': customerPhone,
        'previous': previous,
        'previousAmount': previousAmount,
        'oldBillNo': oldBillNo,
        'customerAddress': customerAddress,
        'creditOverridden': creditOverridden,
        'approvedBy': approvedBy,
        'loadSheetId': loadSheetId,
        'invoiceNo': invoiceNo,
        'invoicedAt': invoicedAt?.toIso8601String(),
        'deliveredAt': deliveredAt?.toIso8601String(),
        'editLog': editLog.map((e) => e.toMap()).toList(),
        'history': history.map((e) => e.toMap()).toList(),
      };

  factory SaleOrder.fromMap(Map<String, dynamic> m) => SaleOrder(
        id: toS(m['id']),
        no: toI(m['no']),
        shopId: toS(m['shopId']),
        bookerId: toS(m['bookerId']),
        salesmanId: toS(m['salesmanId']),
        routeId: toS(m['routeId']),
        date: toDt(m['date']),
        status: toS(m['status']).isEmpty ? OrderStatus.pending : toS(m['status']),
        items: toMapList(m['items']).map(OrderItem.fromMap).toList(),
        bookedItems: toMapList(m['bookedItems']).map(OrderItem.fromMap).toList(),
        extraDiscount: toD(m['extraDiscount']),
        notes: toS(m['notes']),
        lat: m['lat'] == null ? null : toD(m['lat']),
        lng: m['lng'] == null ? null : toD(m['lng']),
        creditHold: m['creditHold'] == true,
        counter: m['counter'] == true,
        vanTripId: toS(m['vanTripId']),
        vanCash: m['vanCash'] == true,
        printCount: toI(m['printCount']),
        payDays: toI(m['payDays']),
        paidNow: toD(m['paidNow']),
        customerName: toS(m['customerName']),
        customerPhone: toS(m['customerPhone']),
        previous: m['previous'] == true,
        previousAmount: toD(m['previousAmount']),
        oldBillNo: toS(m['oldBillNo']),
        customerAddress: toS(m['customerAddress']),
        creditOverridden: m['creditOverridden'] == true,
        approvedBy: toS(m['approvedBy']),
        loadSheetId: toS(m['loadSheetId']),
        invoiceNo: toI(m['invoiceNo']),
        invoicedAt: toDtN(m['invoicedAt']),
        deliveredAt: toDtN(m['deliveredAt']),
        editLog: toMapList(m['editLog']).map(EditLog.fromMap).toList(),
        history: toMapList(m['history']).map(OrderEvent.fromMap).toList(),
      );
}

class LoadSheet implements BaseModel {
  @override
  final String id;
  int no;
  DateTime date;
  String routeId;
  String salesmanId;
  List<String> orderIds;

  /// productId -> pieces loaded on van
  Map<String, int> items;
  String status; // loaded, closed
  String createdBy;
  DateTime? closedAt;

  LoadSheet({
    required this.id,
    required this.no,
    DateTime? date,
    this.routeId = '',
    required this.salesmanId,
    List<String>? orderIds,
    Map<String, int>? items,
    this.status = 'loaded',
    this.createdBy = '',
    this.closedAt,
  })  : date = date ?? DateTime.now(),
        orderIds = orderIds ?? [],
        items = items ?? {};

  @override
  Map<String, dynamic> toMap() => {
        'id': id,
        'no': no,
        'date': date.toIso8601String(),
        'routeId': routeId,
        'salesmanId': salesmanId,
        'orderIds': orderIds,
        'items': items,
        'status': status,
        'createdBy': createdBy,
        'closedAt': closedAt?.toIso8601String(),
      };

  factory LoadSheet.fromMap(Map<String, dynamic> m) => LoadSheet(
        id: toS(m['id']),
        no: toI(m['no']),
        date: toDt(m['date']),
        routeId: toS(m['routeId']),
        salesmanId: toS(m['salesmanId']),
        orderIds: toSList(m['orderIds']),
        items: (m['items'] is Map)
            ? (m['items'] as Map).map((k, v) => MapEntry(k.toString(), toI(v)))
            : <String, int>{},
        status: toS(m['status']).isEmpty ? 'loaded' : toS(m['status']),
        createdBy: toS(m['createdBy']),
        closedAt: toDtN(m['closedAt']),
      );
}
