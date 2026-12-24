import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/base_controller.dart';
import '../../controllers/inventory_controller.dart';
import '../../controllers/order_controller.dart';
import '../../controllers/shop_controller.dart';
import '../../models/price_list.dart';
import '../../models/product.dart';
import '../../models/user.dart';

/// Filter used on Book Order, Counter Sale, Van Sale and Products.
class ProductFilter {
  String companyId;
  String category;
  bool inStock;
  bool schemeOnly;
  String sort; // name | rate | rateDesc | best

  ProductFilter({this.companyId = '', this.category = '', this.inStock = false, this.schemeOnly = false, this.sort = 'name'});

  ProductFilter copy() =>
      ProductFilter(companyId: companyId, category: category, inStock: inStock, schemeOnly: schemeOnly, sort: sort);

  int get activeCount =>
      (companyId.isNotEmpty ? 1 : 0) + (category.isNotEmpty ? 1 : 0) + (inStock ? 1 : 0) + (schemeOnly ? 1 : 0) + (sort != 'name' ? 1 : 0);

  static const sorts = {'name': 'Name A–Z', 'rate': 'Rate low → high', 'rateDesc': 'Rate high → low', 'best': 'Best selling'};

  /// Search + filter + sort. [stockOf] gives the stock shown on the screen; [priceOf] the price shown.
  List<Product> apply(
    BuildContext context,
    List<Product> all, {
    String q = '',
    required int Function(Product) stockOf,
    double Function(Product)? priceOf,
  }) {
    final inv = context.read<InventoryController>();
    final shops = context.read<ShopController>();
    final schemes = shops.schemes.where((s) => s.active).toList();
    final anyAll = schemes.any((s) => s.productId.isEmpty);
    final schemeIds = {for (final s in schemes) s.productId};
    final query = q.trim().toLowerCase();
    final l = all.where((p) {
      if (companyId.isNotEmpty && p.companyId != companyId) return false;
      if (category.isNotEmpty && p.category.trim() != category) return false;
      if (inStock && stockOf(p) <= 0) return false;
      if (schemeOnly && !(anyAll || schemeIds.contains(p.id))) return false;
      if (query.isNotEmpty &&
          !(p.name.toLowerCase().contains(query) ||
              p.category.toLowerCase().contains(query) ||
              inv.companyName(p.companyId).toLowerCase().contains(query))) {
        return false;
      }
      return true;
    }).toList();
    final double Function(Product) price = priceOf ?? ((Product p) => p.tp);
    switch (sort) {
      case 'rate':
        l.sort((a, b) => price(a).compareTo(price(b)));
        break;
      case 'rateDesc':
        l.sort((a, b) => price(b).compareTo(price(a)));
        break;
      case 'best':
        final sold = context.read<OrderController>().soldQty;
        l.sort((a, b) => (sold[b.id] ?? 0).compareTo(sold[a.id] ?? 0));
        break;
      default:
        // in-stock first, then name
        l.sort((a, b) {
          final sa = stockOf(a) > 0 ? 0 : 1, sb = stockOf(b) > 0 ? 0 : 1;
          return sa != sb ? sa - sb : a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
    }
    return l;
  }
}

/// Bottom sheet to pick company / category / in stock / scheme / sort.
Future<ProductFilter?> showProductFilterSheet(BuildContext context, ProductFilter current) {
  final f = current.copy();
  final inv = context.read<InventoryController>();
  final companies = inv.companies.where((c) => c.active).toList();
  final cats = inv.categories;
  // company filter is for the office only (owner / admin staff)
  final fieldUser = Session.user?.role.isField ?? false;
  return showModalBottomSheet<ProductFilter>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        Widget chips(List<MapEntry<String, String>> items, String value, void Function(String) onPick) => Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final e in items)
                  ChoiceChip(
                    label: Text(e.value),
                    selected: value == e.key,
                    onSelected: (_) => set(() => onPick(e.key)),
                  ),
              ],
            );
        Widget title(String t) => Padding(
              padding: const EdgeInsets.only(top: 14, bottom: 6),
              child: Text(t, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppColors.muted)),
            );
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Flexible(
                child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), children: [
                  const Text('Filter products', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  if (!fieldUser) ...[
                    title('Company'),
                    chips([const MapEntry('', 'All'), for (final c in companies) MapEntry(c.id, c.name)], f.companyId,
                        (v) => f.companyId = v),
                  ],
                  title('Category'),
                  chips([const MapEntry('', 'All'), for (final c in cats) MapEntry(c, c)], f.category, (v) => f.category = v),
                  title('Show'),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    FilterChip(
                      label: const Text('In stock only'),
                      selected: f.inStock,
                      onSelected: (v) => set(() => f.inStock = v),
                    ),
                    FilterChip(
                      label: const Text('Scheme items'),
                      selected: f.schemeOnly,
                      onSelected: (v) => set(() => f.schemeOnly = v),
                    ),
                  ]),
                  title('Sort by'),
                  chips([for (final e in ProductFilter.sorts.entries) e], f.sort, (v) => f.sort = v),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Row(children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, ProductFilter()),
                      child: const Text('Clear'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton(onPressed: () => Navigator.pop(ctx, f), child: const Text('Apply')),
                  ),
                ]),
              ),
            ]),
          ),
        );
      },
    ),
  );
}

/// "Filter" button with a count badge – sits beside the search box.
class FilterButton extends StatelessWidget {
  final ProductFilter filter;
  final ValueChanged<ProductFilter> onChanged;
  const FilterButton({super.key, required this.filter, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final n = filter.activeCount;
    return Badge(
      isLabelVisible: n > 0,
      label: Text('$n'),
      child: IconButton.filledTonal(
        tooltip: 'Filter',
        icon: const Icon(Icons.tune_rounded),
        onPressed: () async {
          final r = await showProductFilterSheet(context, filter);
          if (r != null) onChanged(r);
        },
      ),
    );
  }
}

/// Removable chips showing the active filter (hidden when nothing is set).
class FilterChipsRow extends StatelessWidget {
  final ProductFilter filter;
  final ValueChanged<ProductFilter> onChanged;
  const FilterChipsRow({super.key, required this.filter, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    if (filter.activeCount == 0) return const SizedBox.shrink();
    final inv = context.read<InventoryController>();
    Widget chip(String label, void Function(ProductFilter) clear) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: InputChip(
            label: Text(label, style: const TextStyle(fontSize: 12)),
            visualDensity: VisualDensity.compact,
            onDeleted: () {
              final f = filter.copy();
              clear(f);
              onChanged(f);
            },
          ),
        );
    return SizedBox(
      height: 40,
      child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.only(top: 4), children: [
        if (filter.companyId.isNotEmpty) chip(inv.companyName(filter.companyId), (f) => f.companyId = ''),
        if (filter.category.isNotEmpty) chip(filter.category, (f) => f.category = ''),
        if (filter.inStock) chip('In stock', (f) => f.inStock = false),
        if (filter.schemeOnly) chip('Scheme', (f) => f.schemeOnly = false),
        if (filter.sort != 'name') chip(ProductFilter.sorts[filter.sort] ?? filter.sort, (f) => f.sort = 'name'),
      ]),
    );
  }
}

/// Small "WS | Retail" switch. [value]: 'ws' or 'rt'.
class PriceModeSwitch extends StatelessWidget {
  final String value;
  final ValueChanged<String> onChanged;
  const PriceModeSwitch({super.key, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) => SegmentedButton<String>(
        showSelectedIcon: false,
        style: const ButtonStyle(visualDensity: VisualDensity.compact),
        segments: const [
          ButtonSegment(value: 'ws', label: Text('WS')),
          ButtonSegment(value: 'rt', label: Text('Retail')),
        ],
        selected: {value},
        onSelectionChanged: (s) => onChanged(s.first),
      );
}


/// Price list chooser: "Retail | Wholesale" switch, or a dropdown when the admin made more lists.
class PriceListPicker extends StatelessWidget {
  final String value; // list id in use
  final ValueChanged<String> onChanged;
  const PriceListPicker({super.key, required this.value, required this.onChanged});

  // A small, discreet round button: shows only a letter (R / W, or the first
  // letter of a custom list) so a customer looking at the screen can't tell
  // which rate is in use. One tap switches Retail <-> Wholesale.
  Widget _dot(String letter, Color c, String tip) => Tooltip(
        message: tip,
        child: Container(
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: c.withValues(alpha: 0.16),
            border: Border.all(color: c.withValues(alpha: 0.55), width: 1.4),
          ),
          child: Text(letter, style: TextStyle(color: c, fontWeight: FontWeight.w800, fontSize: 14)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final lists = context.watch<ShopController>().priceLists;
    if (lists.length <= 2) {
      final ws = value == PriceList.wholesale;
      return InkWell(
        customBorder: const CircleBorder(),
        onTap: () {
          HapticFeedback.selectionClick();
          onChanged(ws ? PriceList.retail : PriceList.wholesale);
        },
        child: ws ? _dot('W', AppColors.amber, 'Wholesale – tap for Retail') : _dot('R', AppColors.teal, 'Retail – tap for Wholesale'),
      );
    }
    final cur = lists.firstWhere((l) => l.id == value, orElse: () => lists.first);
    final letter = cur.id == PriceList.wholesale
        ? 'W'
        : cur.id == PriceList.retail
            ? 'R'
            : (cur.name.trim().isEmpty ? '?' : cur.name.trim()[0].toUpperCase());
    final color = cur.id == PriceList.wholesale
        ? AppColors.amber
        : cur.id == PriceList.retail
            ? AppColors.teal
            : AppColors.purple;
    return PopupMenuButton<String>(
      tooltip: 'Price list',
      onSelected: onChanged,
      itemBuilder: (_) => [
        for (final l in lists) CheckedPopupMenuItem(value: l.id, checked: l.id == cur.id, child: Text(l.name)),
      ],
      child: _dot(letter, color, cur.name),
    );
  }
}
