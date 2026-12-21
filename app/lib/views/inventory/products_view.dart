import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/inventory_controller.dart';
import '../../controllers/permissions.dart';
import '../../controllers/shop_controller.dart';
import '../../models/base_model.dart';
import '../../models/price_list.dart';
import '../../models/product.dart';
import '../../models/user.dart';
import '../shell/shell_page.dart';
import '../../services/image_service.dart';
import '../widgets/common.dart';
import '../widgets/product_filter.dart';
import '../widgets/product_image.dart';
import 'price_lists_view.dart';

class ProductsView extends StatefulWidget {
  const ProductsView({super.key});

  @override
  State<ProductsView> createState() => _ProductsViewState();
}

class _ProductsViewState extends State<ProductsView> {
  String _q = '';
  ProductFilter _filter = ProductFilter();
  String _pm = PriceList.wholesale; // list whose rates are shown

  @override
  Widget build(BuildContext context) {
    final inv = context.watch<InventoryController>();
    final auth = context.watch<AuthController>();
    final shopsC = context.watch<ShopController>();
    final plist = shopsC.priceList(_pm);
    double price(Product p) => shopsC.listRate(p, _pm);
    String shown(Product p) =>
        '${plist.builtIn ? (plist.id == PriceList.retail ? 'Retail' : 'WS') : plist.name} ${rateLabel(price(p), ws: plist.perCarton, piecesPerCarton: p.piecesPerCarton)}';
    final list = _filter.apply(context, inv.products, q: _q, stockOf: (p) => inv.warehouseQty(p.id), priceOf: price);
    // company-wise groups (when sorted by name)
    final grouped = _filter.sort == 'name';
    final rows = <Object>[]; // String = company header, Product = row
    if (grouped) {
      final byCo = <String, List<Product>>{};
      for (final p in list) {
        byCo.putIfAbsent(p.companyId, () => []).add(p);
      }
      final ids = byCo.keys.toList()..sort((a, b) => inv.companyName(a).toLowerCase().compareTo(inv.companyName(b).toLowerCase()));
      for (final id in ids) {
        rows.add(id);
        rows.addAll(byCo[id]!);
      }
    } else {
      rows.addAll(list);
    }
    final canEdit = auth.can(Scr.products, PermAction.edit);

    return ShellPage(
      title: 'Products',
      actions: [
        if (canEdit)
          IconButton(
            tooltip: 'Price lists',
            icon: const Icon(Icons.sell_rounded),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PriceListsView())),
          ),
        if (canEdit)
          IconButton(
            tooltip: 'Categories',
            icon: const Icon(Icons.category_rounded),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CategoriesView())),
          ),
      ],
      fab: auth.can(Scr.products, PermAction.add)
          ? FloatingActionButton.extended(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ProductForm())),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Product'),
            )
          : null,
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Row(children: [
            Expanded(child: SearchField(hint: 'Search product or company', onChanged: (v) => setState(() => _q = v.toLowerCase()))),
            const SizedBox(width: 6),
            FilterButton(filter: _filter, onChanged: (f) => setState(() => _filter = f)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Row(children: [
            PriceListPicker(value: _pm, onChanged: (v) => setState(() => _pm = v)),
            const SizedBox(width: 8),
            Expanded(child: FilterChipsRow(filter: _filter, onChanged: (f) => setState(() => _filter = f))),
            if (_filter.activeCount == 0)
              Text('${list.length} items', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
          ]),
        ),
        Expanded(
          child: list.isEmpty
              ? EmptyState(
                  icon: Icons.cookie_outlined,
                  text: inv.products.isEmpty ? 'No products yet' : 'No product found',
                  sub: inv.products.isEmpty ? 'Add candies, chocolates, biscuits and gums' : null)
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, i) {
                    final r = rows[i];
                    if (r is String) {
                      final n = list.where((p) => p.companyId == r).length;
                      return Padding(
                        padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
                        child: Row(children: [
                          const Icon(Icons.business_rounded, size: 16, color: AppColors.navy),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(inv.companyName(r),
                                style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy)),
                          ),
                          Text('$n', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                        ]),
                      );
                    }
                    final p = r as Product;
                    final stock = inv.warehouseQty(p.id);
                    final low = p.lowStockPieces > 0 && stock <= p.lowStockPieces;
                    return AppCard(
                      onTap: canEdit ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProductForm(product: p))) : null,
                      child: Row(children: [
                        ProductThumb(imageId: p.imageId, name: p.name, size: 46),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                            Text('${grouped ? '' : '${inv.companyName(p.companyId)} · '}${p.category} · ${p.piecesPerBox}×${p.boxesPerCarton}',
                                style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                            const SizedBox(height: 4),
                            Text.rich(TextSpan(children: [
                              TextSpan(
                                  text: shown(p),
                                  style: const TextStyle(fontWeight: FontWeight.w700)),
                              TextSpan(
                                  text: _pm == PriceList.wholesale
                                      ? (p.rp > 0 ? '  ·  Retail ${num2(p.rp)}' : '')
                                      : '  ·  WS ${rateLabel(p.tp, ws: true, piecesPerCarton: p.piecesPerCarton)}',
                                  style: const TextStyle(color: AppColors.muted)),
                            ]), style: const TextStyle(fontSize: 12)),
                          ]),
                        ),
                        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                          Text(p.packLabel(stock),
                              style: TextStyle(fontWeight: FontWeight.w700, color: low ? AppColors.red : null, fontSize: 12)),
                          const SizedBox(height: 4),
                          if (!p.active) const StatusChip('inactive', color: AppColors.muted),
                          if (low && p.active) const StatusChip('low stock', color: AppColors.red),
                        ]),
                      ]),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}

/// Category master: add / rename / delete (delete only when empty).
class CategoriesView extends StatelessWidget {
  const CategoriesView({super.key});

  Future<void> _edit(BuildContext context, {String? old}) async {
    final inv = context.read<InventoryController>();
    final v = await promptText(context, old == null ? 'New category' : 'Rename category', initial: old ?? '');
    if (v == null || !context.mounted) return;
    final err = old == null ? await inv.addCategory(v) : await inv.renameCategory(old, v);
    if (context.mounted) handleResult(context, err, success: old == null ? 'Category added' : 'Category renamed');
  }

  @override
  Widget build(BuildContext context) {
    final inv = context.watch<InventoryController>();
    final cats = inv.categories;
    return Scaffold(
      appBar: AppBar(title: const Text('Categories')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(context),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Category'),
      ),
      body: cats.isEmpty
          ? const EmptyState(icon: Icons.category_outlined, text: 'No categories yet')
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
              itemCount: cats.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, i) {
                final c = cats[i];
                final n = inv.productsInCategory(c);
                return AppCard(
                  padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
                  child: Row(children: [
                    const Icon(Icons.label_rounded, color: AppColors.blue),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(c, style: const TextStyle(fontWeight: FontWeight.w700)),
                        Text('$n product${n == 1 ? '' : 's'}', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                      ]),
                    ),
                    IconButton(tooltip: 'Rename', icon: const Icon(Icons.edit_rounded), onPressed: () => _edit(context, old: c)),
                    IconButton(
                      tooltip: 'Delete',
                      icon: const Icon(Icons.delete_outline_rounded, color: AppColors.red),
                      onPressed: () async {
                        final ok = await confirmDialog(context, 'Delete category', 'Delete "$c"?', color: AppColors.red);
                        if (!ok || !context.mounted) return;
                        final err = await inv.deleteCategory(c);
                        if (context.mounted) handleResult(context, err, success: 'Category deleted');
                      },
                    ),
                  ]),
                );
              },
            ),
    );
  }
}

class ProductForm extends StatefulWidget {
  final Product? product;
  const ProductForm({super.key, this.product});

  @override
  State<ProductForm> createState() => _ProductFormState();
}

class _ProductFormState extends State<ProductForm> {
  late final Product p;
  late final bool isNew;
  final _name = TextEditingController();
  final _ppb = TextEditingController();
  final _bpc = TextEditingController();
  final _cost = TextEditingController();
  final _tp = TextEditingController();
  final _rp = TextEditingController();
  final _low = TextEditingController();

  @override
  void initState() {
    super.initState();
    isNew = widget.product == null;
    p = widget.product ?? Product(id: newId(), name: '', companyId: '');
    _name.text = p.name;
    _ppb.text = '${p.piecesPerBox}';
    _bpc.text = '${p.boxesPerCarton}';
    _cost.text = p.costPrice == 0 ? '' : num2(p.costPrice).replaceAll(',', '');
    _tp.text = p.wsCtn == 0 ? '' : num3(p.wsCtn).replaceAll(',', '');
    _rp.text = p.rp == 0 ? '' : num2(p.rp).replaceAll(',', '');
    _low.text = p.lowStockPieces == 0 ? '' : '${p.lowStockPieces}';
  }

  Future<void> _pickPhoto({required bool camera}) async {
    try {
      final id = await ImageService.instance.pick(camera: camera);
      if (id != null && mounted) setState(() => p.imageId = id);
    } catch (e) {
      if (mounted) showSnack(context, 'Could not get photo', error: true);
    }
  }

  Future<void> _save() async {
    p.name = _name.text.trim();
    p.piecesPerBox = int.tryParse(_ppb.text) ?? 1;
    p.boxesPerCarton = int.tryParse(_bpc.text) ?? 1;
    if (p.piecesPerBox <= 0) p.piecesPerBox = 1;
    if (p.boxesPerCarton <= 0) p.boxesPerCarton = 1;
    p.costPrice = double.tryParse(_cost.text) ?? 0;
    p.setWsCtn(double.tryParse(_tp.text) ?? 0); // per piece TP = carton price / pieces in carton
    p.rp = double.tryParse(_rp.text) ?? 0;
    p.lowStockPieces = int.tryParse(_low.text) ?? 0;
    final err = await context.read<InventoryController>().saveProduct(p, isNew: isNew);
    if (!mounted) return;
    if (handleResult(context, err, success: 'Product saved')) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final inv = context.watch<InventoryController>();
    final companies = inv.companies.where((c) => c.active || c.id == p.companyId).toList();
    return Scaffold(
      appBar: AppBar(title: Text(isNew ? 'New Product' : 'Edit Product')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Center(
          child: Column(children: [
            ProductThumb(key: ValueKey(p.imageId), imageId: p.imageId, name: p.name.isEmpty ? '?' : p.name, size: 110),
            const Gap(8),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              TextButton.icon(
                icon: const Icon(Icons.photo_camera_rounded),
                label: const Text('Camera'),
                onPressed: () => _pickPhoto(camera: true),
              ),
              TextButton.icon(
                icon: const Icon(Icons.photo_library_rounded),
                label: const Text('Gallery'),
                onPressed: () => _pickPhoto(camera: false),
              ),
              if (p.imageId.isNotEmpty)
                IconButton(
                  tooltip: 'Remove photo',
                  icon: const Icon(Icons.delete_outline_rounded, color: AppColors.red),
                  onPressed: () => setState(() => p.imageId = ''),
                ),
            ]),
          ]),
        ),
        const Gap(),
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'Product name')),
        const Gap(),
        DropdownButtonFormField<String>(
          value: companies.any((c) => c.id == p.companyId) ? p.companyId : null,
          decoration: const InputDecoration(labelText: 'Company'),
          items: [for (final c in companies) DropdownMenuItem(value: c.id, child: Text(c.name))],
          onChanged: (v) => setState(() => p.companyId = v ?? ''),
        ),
        if (companies.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('Add a company first from Companies screen', style: TextStyle(color: AppColors.red, fontSize: 12)),
          ),
        const Gap(),
        DropdownButtonFormField<String>(
          value: p.category.trim().isEmpty ? null : p.category.trim(),
          decoration: const InputDecoration(labelText: 'Category'),
          items: [
            for (final c in {...inv.categories, if (p.category.trim().isNotEmpty) p.category.trim()})
              DropdownMenuItem(value: c, child: Text(c)),
          ],
          onChanged: (v) => setState(() => p.category = v ?? p.category),
        ),
        const SectionTitle('Packing (carton → box → piece)'),
        Row(children: [
          Expanded(child: NumField(_ppb, 'Pieces in 1 box', decimal: false, onChanged: (_) => setState(() {}))),
          const Gap(),
          Expanded(child: NumField(_bpc, 'Boxes in 1 carton', decimal: false, onChanged: (_) => setState(() {}))),
        ]),
        const SectionTitle('Prices'),
        NumField(_tp, 'Wholesale price – 1 CARTON (e.g. 155.697)', onChanged: (_) => setState(() {})),
        Builder(builder: (_) {
          final ctn = double.tryParse(_tp.text) ?? 0;
          final ppb = (int.tryParse(_ppb.text) ?? 1).clamp(1, 1 << 30);
          final ppc = ppb * (int.tryParse(_bpc.text) ?? 1).clamp(1, 1 << 30);
          if (ctn <= 0) return const SizedBox(height: 10);
          return Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 10),
            child: Text('= per box ${num3(ctn / ppc * ppb)}  ·  per piece ${num3(ctn / ppc)}  ($ppc pcs in carton)',
                style: const TextStyle(fontSize: 12, color: AppColors.muted)),
          );
        }),
        Row(children: [
          Expanded(child: NumField(_cost, 'Cost price (per piece)')),
          const Gap(),
          Expanded(child: NumField(_rp, 'Retail price (per piece)')),
        ]),
        const Gap(),
        NumField(_low, 'Low stock alert at (pieces)', decimal: false),
        const Gap(),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Active'),
          value: p.active,
          onChanged: (v) => setState(() => p.active = v),
        ),
        const Gap(20),
        FilledButton.icon(onPressed: _save, icon: const Icon(Icons.check_rounded), label: const Text('Save product')),
        if (!isNew) ...[
          const Gap(),
          Text('Warehouse stock: ${p.packLabel(inv.warehouseQty(p.id))}  ·  Value ${AppConfig.currency} ${num0(inv.warehouseQty(p.id) * p.costPrice)}',
              textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted, fontSize: 12)),
        ],
      ]),
    );
  }
}
