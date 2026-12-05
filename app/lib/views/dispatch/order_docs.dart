import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../controllers/inventory_controller.dart';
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

  final headers = <String>[
    'Item',
    'Qty',
    if (s.showFreeCol) 'Free',
    if (s.showRateCol) 'Rate',
    if (s.showDiscCol) 'Disc%',
    'Amount',
  ];
  final rows = <List<String>>[
    for (final i in o.items)
      [
        inv.productName(i.productId),
        inv.product(i.productId)?.packLabel(i.qty) ?? '${i.qty}',
        if (s.showFreeCol) '${i.freeQty}',
        if (s.showRateCol) num2(i.rate),
        if (s.showDiscCol) num2(i.discountPct),
        num0(i.amount),
      ]
  ];

  final balance = isInvoice ? shops.outstanding(o.shopId) : 0.0;
  return PrintDoc(
    title: isInvoice ? 'INVOICE' : 'ORDER',
    number: isInvoice ? o.invoiceLabel : 'Order #${o.no}',
    date: o.invoicedAt ?? o.date,
    isInvoice: isInvoice,
    qrData: isInvoice ? invoiceQrData(o, shopName) : '',
    rowImageIds: [for (final i in o.items) inv.product(i.productId)?.imageId ?? ''],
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
      if (s.showBooker && o.bookerId.isNotEmpty) 'Booker: ${users.nameOf(o.bookerId)}',
      if (s.showSalesman && o.salesmanId.isNotEmpty) 'Delivery: ${users.nameOf(o.salesmanId)}',
    ],
    headers: headers,
    rows: rows,
    totals: [
      MapEntry('Gross', money(o.gross)),
      if (o.itemDiscount > 0) MapEntry('Scheme discount', money(o.itemDiscount)),
      if (o.extraDiscount > 0) MapEntry('Extra discount', money(o.extraDiscount)),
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

Future<void> shareOrder(BuildContext context, SaleOrder o) => PdfService.instance.share(orderDoc(context, o), _file(o));

Future<void> printOrder(BuildContext context, SaleOrder o) => PdfService.instance.printDoc(orderDoc(context, o));

Future<void> btPrintOrder(BuildContext context, SaleOrder o) async {
  final err = await BtPrinterService.instance.printDoc(orderDoc(context, o));
  if (context.mounted) handleResult(context, err, success: 'Sent to printer');
}
