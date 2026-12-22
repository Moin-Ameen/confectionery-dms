import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../controllers/inventory_controller.dart';
import '../../controllers/order_controller.dart';
import '../../controllers/shop_controller.dart';
import '../../controllers/user_controller.dart';
import '../../models/invoice_settings.dart';
import '../../models/order.dart';
import '../../services/bt_printer_service.dart';
import '../../services/invoice_settings_store.dart';
import '../../services/pdf_service.dart';
import '../widgets/common.dart';
import 'invoices_view.dart';

/// Builds the invoice / order document (PDF, WhatsApp, Bluetooth) using the client's Invoice Designer settings.
PrintDoc orderDoc(BuildContext context, SaleOrder o, {InvoiceSettings? settings}) {
  final inv = context.read<InventoryController>();
  final shops = context.read<ShopController>();
  final users = context.read<UserController>();
  final s = settings ?? loadInvoiceSettings();
  final shop = shops.shop(o.shopId);
  final isInvoice = o.isInvoiced || o.invoiceNo > 0;
  final shopName = shop?.name ?? '-';

  // Discount details: shown when any rate differs from TP or a scheme % applies.
  double finalRate(OrderItem i) => i.rate * (1 - i.discountPct / 100);
  // a rate RAISED above the list price is printed as the plain new rate (no "+20"); only cuts show as discount
  double lp(OrderItem i) => i.rate > i.listRate ? i.rate : i.listRate;
  final rateChanged = o.items.any((i) => i.listRate - i.rate > 0.0001);
  final hasScheme = o.items.any((i) => i.discountPct > 0);
  final detail = s.showDiscountDetails && (rateChanged || hasScheme);
  // wholesale rates are shown per carton ("155.697/ctn"), retail per piece
  // wholesale shop → per carton, retail shop / walk-in → per piece
  final ctnShop = shops.ctnRates(o.shopId);
  String rt(OrderItem i, double perPiece) {
    final p = inv.product(i.productId);
    if (p == null) return num2(perPiece);
    return rateLabel(perPiece, ws: ctnShop, piecesPerCarton: p.piecesPerCarton);
  }

  String discCell(OrderItem i) {
    final parts = <String>[];
    final d = lp(i) - i.rate;
    if (d > 0.0001) parts.add('-${rt(i, d)}');
    if (i.discountPct > 0) parts.add('${num2(i.discountPct)}%');
    return parts.isEmpty ? '-' : parts.join(' / ');
  }

  final headers = <String>[
    'Description',
    'Qty',
    if (s.showFreeCol) 'Free',
    if (detail) ...['Price', 'Discount', 'Final rate'] else ...[
      if (s.showRateCol) 'Rate',
      if (s.showDiscCol) 'Disc%',
    ],
    'Amount',
  ];
  final rows = <List<String>>[
    for (final i in o.items)
      [
        inv.productName(i.productId),
        inv.product(i.productId)?.packLabel(i.qty) ?? '${i.qty}',
        if (s.showFreeCol) '${i.freeQty}',
        if (detail) ...[rt(i, lp(i)), discCell(i), rt(i, finalRate(i))] else ...[
          if (s.showRateCol) rt(i, i.rate),
          if (s.showDiscCol) num2(i.discountPct),
        ],
        num0(i.amount),
      ]
  ];
  final rowNotes = [
    for (final i in o.items)
      detail && (i.rateChanged || i.discountPct > 0)
          ? '${inv.product(i.productId)?.packLabel(i.qty) ?? i.qty} x ${rt(i, finalRate(i))} (price ${rt(i, lp(i))} ${discCell(i)})'
          : ''
  ];
  // totals row: qty in ctn / box / pcs summed product by product, free pieces, amount
  var tCtn = 0, tBox = 0, tPcs = 0, tFree = 0;
  for (final i in o.items) {
    final p = inv.product(i.productId);
    var q = i.qty;
    if (p != null && p.piecesPerCarton > 0) {
      tCtn += q ~/ p.piecesPerCarton;
      q %= p.piecesPerCarton;
    }
    if (p != null && p.piecesPerBox > 0) {
      tBox += q ~/ p.piecesPerBox;
      q %= p.piecesPerBox;
    }
    tPcs += q;
    tFree += i.freeQty;
  }
  final qtyTotal = [if (tCtn > 0) '$tCtn ctn', if (tBox > 0) '$tBox box', if (tPcs > 0 || (tCtn == 0 && tBox == 0)) '$tPcs pcs'].join(' ');
  final itemsCount = o.items.length;
  // column totals: each rate column is summed in the same unit it is shown in
  // (per carton for wholesale shops, per piece otherwise), so
  // Price total - Discount total = Final rate total
  double unit(OrderItem i, double perPiece) {
    final p = inv.product(i.productId);
    return ctnShop && p != null && p.piecesPerCarton > 1 ? perPiece * p.piecesPerCarton : perPiece;
  }

  String colSum(double v) => ctnShop ? num3(v) : num2(v);
  final tPrice = o.items.fold(0.0, (t, i) => t + unit(i, lp(i)));
  final tFinal = o.items.fold(0.0, (t, i) => t + unit(i, finalRate(i)));
  final tRate = o.items.fold(0.0, (t, i) => t + unit(i, i.rate));
  final tDisc = tPrice - tFinal;
  final schemeDiscAmt = o.items.fold(0.0, (t, i) => t + i.qty * i.rate * i.discountPct / 100);
  final footerRow = <String>[
    'Total ($itemsCount items)',
    qtyTotal,
    if (s.showFreeCol) '$tFree',
    if (detail) ...[
      colSum(tPrice),
      tDisc > 0.0001 ? '-${colSum(tDisc)}' : '0',
      colSum(tFinal),
    ] else ...[
      if (s.showRateCol) colSum(tRate),
      if (s.showDiscCol) schemeDiscAmt > 0.5 ? '-${num0(schemeDiscAmt)}' : '0',
    ],
    num0(o.items.fold(0.0, (t, i) => t + i.amount)),
  ];

  final atTp = o.items.fold(0.0, (t, i) => t + i.qty * lp(i));
  final rateDisc = o.items.fold(0.0, (t, i) => t + (lp(i) > i.rate ? i.qty * (lp(i) - i.rate) : 0));

  final balance = isInvoice ? shops.outstanding(o.shopId) : 0.0;
  return PrintDoc(
    title: isInvoice ? 'INVOICE' : 'ORDER',
    number: isInvoice ? '${o.invoiceLabel}${o.printCount > 0 ? '  ·  DUPLICATE COPY' : ''}' : 'Order #${o.no}',
    date: o.invoicedAt ?? o.date,
    isInvoice: isInvoice,
    qrData: isInvoice ? invoiceQrData(o, shopName) : '',
    rowImageIds: [for (final i in o.items) inv.product(i.productId)?.imageId ?? ''],
    rowNotes: rowNotes,
    serial: true,
    footerRow: footerRow,
    summaryLine: '$itemsCount items · Qty $qtyTotal${tFree > 0 ? ' · Free $tFree pcs' : ''}',
    partyLines: [
      if (o.customerName.isNotEmpty) o.customerName,
      if (o.customerPhone.isNotEmpty) 'Phone: ${o.customerPhone}',
      if (o.customerAddress.isNotEmpty) o.customerAddress,
      if (o.customerName.isEmpty || o.shopId != 'walk-in') shopName,
      if ((shop?.khataNo ?? '').isNotEmpty) 'Khata: ${shop!.khataNo}',
      if ((shop?.owner ?? '').isNotEmpty) 'Owner: ${shop!.owner}',
      if ((shop?.phone ?? '').isNotEmpty) 'Phone: ${shop!.phone}',
      if ((shop?.area ?? '').isNotEmpty) 'Area: ${shop!.area}',
      if (isInvoice) 'Order #${o.no}',
      if (isInvoice && o.shopId != 'walk-in' && o.net - o.paidNow > 0.5) 'Due date: ${dateFmt(shops.dueDate(o))}',
      if (s.showBooker && o.bookerId.isNotEmpty) 'Booker: ${users.nameOf(o.bookerId)}',
      if (s.showSalesman && o.salesmanId.isNotEmpty) 'Delivery: ${users.nameOf(o.salesmanId)}',
    ],
    headers: headers,
    rows: rows,
    totals: [
      if (detail) ...[
        MapEntry('Total at list price', money(atTp)),
        if (rateDisc > 0.5) MapEntry('Rate discount', '- ${money(rateDisc)}'),
      ] else
        MapEntry('Gross', money(o.gross)),
      if (o.itemDiscount > 0) MapEntry('Scheme discount', detail ? '- ${money(o.itemDiscount)}' : money(o.itemDiscount)),
      if (o.extraDiscount > 0) MapEntry('Extra discount', detail ? '- ${money(o.extraDiscount)}' : money(o.extraDiscount)),
      MapEntry('Net amount', money(o.net)),
      if (o.counter && o.paidNow > 0) MapEntry('Paid', money(o.paidNow)),
      if (o.counter && o.net - o.paidNow > 0.5) MapEntry('Udhaar (credit)', money(o.net - o.paidNow)),
      if (isInvoice && s.showPrevBalance && o.shopId != 'walk-in') MapEntry('Previous balance', money(balance - (o.net - o.paidNow))),
      if (isInvoice && s.showPrevBalance && o.shopId != 'walk-in') MapEntry('Total khata balance', money(balance)),
    ],
    note: o.notes,
  );
}

String _file(SaleOrder o) => '${o.invoiceNo > 0 ? o.invoiceLabel : 'order_${o.no}'}.pdf';

/// Build the doc (original or DUPLICATE COPY) and count this print.
PrintDoc _countedDoc(BuildContext context, SaleOrder o) {
  final doc = orderDoc(context, o);
  context.read<OrderController>().markPrinted(o);
  return doc;
}

Future<void> shareOrder(BuildContext context, SaleOrder o) => PdfService.instance.share(_countedDoc(context, o), _file(o));

Future<void> printOrder(BuildContext context, SaleOrder o) => PdfService.instance.printDoc(_countedDoc(context, o));

Future<void> btPrintOrder(BuildContext context, SaleOrder o) async {
  final err = await BtPrinterService.instance.printDoc(_countedDoc(context, o));
  if (context.mounted) handleResult(context, err, success: 'Sent to printer');
}
