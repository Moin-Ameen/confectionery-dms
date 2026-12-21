import 'base_model.dart';

/// A rate list. Built-in: 'rt' (Retail = product retail price) and 'ws' (Wholesale = product carton price).
/// Custom lists keep their own rate per product; a product not in the list uses the [base] list's rate.
class PriceList {
  static const retail = 'rt';
  static const wholesale = 'ws';

  final String id;
  String name;
  String base; // 'rt' / 'ws' – rate for products not written in this list
  bool perCarton; // rates typed & shown per carton (wholesale style) or per piece
  Map<String, double> rates; // productId → rate per PIECE

  PriceList({required this.id, required this.name, this.base = retail, this.perCarton = false, Map<String, double>? rates})
      : rates = rates ?? {};

  bool get builtIn => id == retail || id == wholesale;

  Map<String, dynamic> toMap() => {'id': id, 'name': name, 'base': base, 'perCarton': perCarton, 'rates': rates};

  factory PriceList.fromMap(Map m) => PriceList(
        id: toS(m['id']),
        name: toS(m['name']),
        base: toS(m['base']) == wholesale ? wholesale : retail,
        perCarton: m['perCarton'] == true,
        rates: {for (final e in ((m['rates'] as Map?) ?? const {}).entries) e.key.toString(): toD(e.value)},
      );
}
