import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/inventory_controller.dart';
import '../../controllers/shop_controller.dart';
import '../../models/base_model.dart';
import '../../models/price_list.dart';
import '../../models/product.dart';
import '../widgets/common.dart';
import '../widgets/product_filter.dart';
import '../widgets/product_image.dart';

/// Price lists: Retail, Wholesale + custom lists. Each customer is on one list; bookers get its rates.
class PriceListsView extends StatelessWidget {
  const PriceListsView({super.key});

  @override
  Widget build(BuildContext context) {
    final shops = context.watch<ShopController>();
    final lists = shops.priceLists;
    final def = shops.defaultPriceList;
    int customers(String id) => shops.shops.where((s) => shops.customerList(s.id) == id).length;

    return Scaffold(
      appBar: AppBar(title: const Text('Price Lists')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PriceListEditView())),
        icon: const Icon(Icons.add_rounded),
        label: const Text('New list'),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 90), children: [
        const Text(
          'Every customer gets one list (Shops → edit shop, or many shops at once). When the booker selects a customer, '
          'that list\'s rates come by themselves. New customers get the default list.',
          style: TextStyle(color: AppColors.muted, fontSize: 12),
        ),
        const Gap(10),
        for (final l in lists)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AppCard(
              onTap: l.builtIn
                  ? null
                  : () => Navigator.push(context, MaterialPageRoute(builder: (_) => PriceListEditView(list: l))),
              child: Row(children: [
                Icon(l.builtIn ? Icons.sell_outlined : Icons.sell_rounded, color: l.id == def ? AppColors.green : AppColors.blue),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Flexible(child: Text(l.name, style: const TextStyle(fontWeight: FontWeight.w700))),
                      if (l.id == def) ...[
                        const SizedBox(width: 6),
                        const StatusChip('default', color: AppColors.green),
                      ],
                    ]),
                    Text(
                      l.builtIn
                          ? (l.id == PriceList.retail ? 'Product retail price · per piece' : 'Product wholesale carton price')
                          : '${l.rates.length} own rates · others from ${l.base == PriceList.retail ? 'Retail' : 'Wholesale'} · ${l.perCarton ? 'per carton' : 'per piece'}',
                      style: const TextStyle(fontSize: 12, color: AppColors.muted),
                    ),
                    Text('${customers(l.id)} customers', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                  ]),
                ),
                PopupMenuButton<String>(
                  onSelected: (v) async {
                    if (v == 'default') {
                      await shops.setRule('defaultPriceList', l.id);
                      if (context.mounted) showSnack(context, 'New customers now get ${l.name}');
                    } else if (v == 'delete') {
                      final ok = await confirmDialog(context, 'Delete ${l.name}?',
                          'Its customers move to the default list (${shops.priceListName(def == l.id ? PriceList.retail : def)}).',
                          ok: 'Delete', color: AppColors.red);
                      if (!ok || !context.mounted) return;
                      final err = await shops.deletePriceList(l.id);
                      if (context.mounted) handleResult(context, err, success: 'List deleted');
                    }
                  },
                  itemBuilder: (_) => [
                    if (l.id != def) const PopupMenuItem(value: 'default', child: Text('Make default for new customers')),
                    if (!l.builtIn) const PopupMenuItem(value: 'delete', child: Text('Delete list')),
                  ],
                ),
              ]),
            ),
          ),
      ]),
    );
  }
}

/// Make / edit a custom list: name, base list, per carton or piece, and own rate per product.
class PriceListEditView extends StatefulWidget {
  final PriceList? list;
  const PriceListEditView({super.key, this.list});

  @override
  State<PriceListEditView> createState() => _PriceListEditViewState();
}

class _PriceListEditViewState extends State<PriceListEditView> {
  late final PriceList l;
  final _name = TextEditingController();
  String _q = '';
  ProductFilter _filter = ProductFilter();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final w = widget.list;
    l = w == null
        ? PriceList(id: newId(), name: '', base: PriceList.wholesale, perCarton: true)
        : PriceList(id: w.id, name: w.name, base: w.base, perCarton: w.perCarton, rates: Map.of(w.rates));
    _name.text = l.name;
  }

  double _f(Product p) => l.perCarton && p.ctnPriced ? p.piecesPerCarton.toDouble() : 1.0;

  Future<void> _edit(Product p, ShopController shops) async {
    final f = _f(p);
    final own = l.rates[p.id];
    final baseRate = shops.listRate(p, l.base);
    final v = await promptText(
      context,
      '${p.name} – rate ${f > 1 ? 'per carton' : 'per piece'}',
      hint: 'Empty = ${l.base == PriceList.retail ? 'Retail' : 'Wholesale'} ${num3(baseRate * f)}',
      initial: own == null ? '' : num3(own * f).replaceAll(',', ''),
      number: true,
    );
    if (v == null) return;
    final r = double.tryParse(v.trim());
    setState(() {
      if (r == null || r <= 0) {
        l.rates.remove(p.id);
      } else {
        l.rates[p.id] = r / f;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final inv = context.watch<InventoryController>();
    final shops = context.watch<ShopController>();
    final products = _filter.apply(context, inv.activeProducts, q: _q, stockOf: (p) => inv.warehouseQty(p.id));

    return Scaffold(
      appBar: AppBar(title: Text(widget.list == null ? 'New price list' : 'Edit ${widget.list!.name}')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Column(children: [
            TextField(controller: _name, decoration: const InputDecoration(labelText: 'List name (e.g. Special A, Super stores)')),
            const Gap(8),
            Row(children: [
              const Text('Other products:', style: TextStyle(fontSize: 12)),
              const SizedBox(width: 8),
              SegmentedButton<String>(
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: const [
                  ButtonSegment(value: PriceList.wholesale, label: Text('Wholesale')),
                  ButtonSegment(value: PriceList.retail, label: Text('Retail')),
                ],
                selected: {l.base},
                onSelectionChanged: (v) => setState(() => l.base = v.first),
              ),
            ]),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: l.perCarton,
              onChanged: (v) => setState(() => l.perCarton = v),
              title: const Text('Rates per carton (wholesale style)'),
              subtitle: const Text('Off = per piece', style: TextStyle(fontSize: 11)),
            ),
            Row(children: [
              Expanded(child: SearchField(hint: 'Search product', onChanged: (v) => setState(() => _q = v))),
              const SizedBox(width: 6),
              FilterButton(filter: _filter, onChanged: (f) => setState(() => _filter = f)),
            ]),
            FilterChipsRow(filter: _filter, onChanged: (f) => setState(() => _filter = f)),
          ]),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            itemCount: products.length,
            separatorBuilder: (_, __) => const SizedBox(height: 6),
            itemBuilder: (_, i) {
              final p = products[i];
              final f = _f(p);
              final own = l.rates[p.id];
              final baseRate = shops.listRate(p, l.base);
              return AppCard(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                onTap: () => _edit(p, shops),
                child: Row(children: [
                  ProductThumb(imageId: p.imageId, name: p.name, size: 38),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text('${l.base == PriceList.retail ? 'Retail' : 'WS'} ${num3(baseRate * f)}${f > 1 ? '/ctn' : ''}',
                          style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                    ]),
                  ),
                  Text(own == null ? 'same' : '${num3(own * f)}${f > 1 ? '/ctn' : ''}',
                      style: TextStyle(fontWeight: FontWeight.w700, color: own == null ? AppColors.muted : AppColors.blue)),
                  const Icon(Icons.edit_rounded, size: 16, color: AppColors.muted),
                ]),
              );
            },
          ),
        ),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton.icon(
            icon: const Icon(Icons.check_rounded),
            label: Text('Save list (${l.rates.length} own rates)'),
            onPressed: _busy
                ? null
                : () async {
                    l.name = _name.text.trim();
                    setState(() => _busy = true);
                    final err = await shops.savePriceList(l);
                    if (!context.mounted) return;
                    setState(() => _busy = false);
                    if (handleResult(context, err, success: 'Price list saved')) Navigator.pop(context);
                  },
          ),
        ),
      ),
    );
  }
}
