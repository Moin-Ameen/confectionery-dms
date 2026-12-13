import 'base_model.dart';

class VanStatus {
  static const open = 'open'; // loaded, selling
  static const closing = 'closing'; // salesman submitted the evening closing
  static const closed = 'closed'; // cashier / admin approved: stock back in warehouse, cash settled
}

/// One load put on the van (several loads a day are allowed).
class VanLoad {
  final String productId;
  final int qty; // pieces
  final DateTime at;
  final String by;
  VanLoad(this.productId, this.qty, this.at, this.by);

  Map<String, dynamic> toMap() => {'productId': productId, 'qty': qty, 'at': at.toIso8601String(), 'by': by};
  factory VanLoad.fromMap(Map m) =>
      VanLoad(toS(m['productId']), toI(m['qty']), DateTime.tryParse(toS(m['at'])) ?? DateTime.now(), toS(m['by']));
}

/// Van trip of one day: morning load → spot sales from the van → evening closing (unload + cash).
class VanTrip implements BaseModel {
  @override
  final String id;
  int no;
  String userId; // van salesman
  String day; // yyyy-MM-dd
  String status;
  List<VanLoad> loads;
  Map<String, int> returned; // counted back at closing (pieces)
  double cashHanded; // declared by salesman
  double cashReceived; // counted by cashier
  String note;
  String approvedBy;
  DateTime createdAt;
  DateTime? submittedAt;
  DateTime? closedAt;

  VanTrip({
    required this.id,
    required this.no,
    required this.userId,
    required this.day,
    this.status = VanStatus.open,
    List<VanLoad>? loads,
    Map<String, int>? returned,
    this.cashHanded = 0,
    this.cashReceived = 0,
    this.note = '',
    this.approvedBy = '',
    DateTime? createdAt,
    this.submittedAt,
    this.closedAt,
  })  : loads = loads ?? [],
        returned = returned ?? {},
        createdAt = createdAt ?? DateTime.now();

  String get label => 'VAN-${no.toString().padLeft(4, '0')}';

  Map<String, int> get loaded {
    final m = <String, int>{};
    for (final l in loads) {
      m[l.productId] = (m[l.productId] ?? 0) + l.qty;
    }
    return m;
  }

  @override
  Map<String, dynamic> toMap() => {
        'id': id,
        'no': no,
        'userId': userId,
        'day': day,
        'status': status,
        'loads': loads.map((e) => e.toMap()).toList(),
        'returned': returned,
        'cashHanded': cashHanded,
        'cashReceived': cashReceived,
        'note': note,
        'approvedBy': approvedBy,
        'createdAt': createdAt.toIso8601String(),
        'submittedAt': submittedAt?.toIso8601String(),
        'closedAt': closedAt?.toIso8601String(),
      };

  factory VanTrip.fromMap(Map<String, dynamic> m) => VanTrip(
        id: toS(m['id']),
        no: toI(m['no']),
        userId: toS(m['userId']),
        day: toS(m['day']),
        status: toS(m['status']).isEmpty ? VanStatus.open : toS(m['status']),
        loads: [for (final e in (m['loads'] as List? ?? const [])) VanLoad.fromMap(e as Map)],
        returned: {for (final e in ((m['returned'] as Map?) ?? const {}).entries) e.key.toString(): toI(e.value)},
        cashHanded: toD(m['cashHanded']),
        cashReceived: toD(m['cashReceived']),
        note: toS(m['note']),
        approvedBy: toS(m['approvedBy']),
        createdAt: DateTime.tryParse(toS(m['createdAt'])),
        submittedAt: DateTime.tryParse(toS(m['submittedAt'])),
        closedAt: DateTime.tryParse(toS(m['closedAt'])),
      );
}
