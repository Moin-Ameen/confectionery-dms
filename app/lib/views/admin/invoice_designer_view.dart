import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/invoice_settings_controller.dart';
import '../../controllers/order_controller.dart';
import '../../models/invoice_settings.dart';
import '../../models/order.dart';
import '../../services/image_service.dart';
import '../../services/pdf_service.dart';
import '../dispatch/order_docs.dart';
import '../shell/shell_page.dart';
import '../widgets/common.dart';
import '../widgets/product_image.dart';

/// Client designs the invoice: template, colour, logo, paper size, columns, QR, terms … with live preview.
class InvoiceDesignerView extends StatefulWidget {
  const InvoiceDesignerView({super.key});

  @override
  State<InvoiceDesignerView> createState() => _InvoiceDesignerViewState();
}

class _InvoiceDesignerViewState extends State<InvoiceDesignerView> {
  late InvoiceSettings _s;
  late final Map<String, TextEditingController> _t;
  bool _dirty = false;

  static const _colors = [
    0xFF0F3460, 0xFF1E66F5, 0xFF0EA5C9, 0xFF10B981, 0xFF15803D, 0xFFE02027,
    0xFFB91C1C, 0xFFF59E0B, 0xFF8B5CF6, 0xFF7B4A2E, 0xFF334155, 0xFF000000,
  ];

  static const _templates = [
    ('classic', 'Classic', 'Logo left, coloured table', Icons.article_rounded),
    ('modern', 'Modern', 'Coloured header band', Icons.dashboard_customize_rounded),
    ('minimal', 'Minimal', 'Black & white, light lines', Icons.notes_rounded),
  ];

  @override
  void initState() {
    super.initState();
    _s = InvoiceSettingsController.current().copy();
    _t = {
      'businessName': TextEditingController(text: _s.businessName),
      'tagline': TextEditingController(text: _s.tagline),
      'address': TextEditingController(text: _s.address),
      'phone': TextEditingController(text: _s.phone),
      'email': TextEditingController(text: _s.email),
      'ntn': TextEditingController(text: _s.ntn),
      'title': TextEditingController(text: _s.title),
      'terms': TextEditingController(text: _s.terms),
      'footer': TextEditingController(text: _s.footer),
      'qrLink': TextEditingController(text: _s.qrLink),
      'qrCaption': TextEditingController(text: _s.qrCaption),
      'contacts': TextEditingController(text: _s.contacts),
    };
  }

  void _readText() {
    _s.businessName = _t['businessName']!.text.trim();
    _s.tagline = _t['tagline']!.text.trim();
    _s.address = _t['address']!.text.trim();
    _s.phone = _t['phone']!.text.trim();
    _s.email = _t['email']!.text.trim();
    _s.ntn = _t['ntn']!.text.trim();
    _s.title = _t['title']!.text.trim().isEmpty ? 'INVOICE' : _t['title']!.text.trim();
    _s.terms = _t['terms']!.text.trim();
    _s.footer = _t['footer']!.text.trim();
    _s.qrLink = _t['qrLink']!.text.trim();
    _s.qrCaption = _t['qrCaption']!.text.trim();
    _s.contacts = _t['contacts']!.text.trim();
  }

  void _set(VoidCallback f) => setState(() {
        f();
        _dirty = true;
      });

  Future<void> _save() async {
    _readText();
    final err = await context.read<InvoiceSettingsController>().save(_s);
    if (!mounted) return;
    if (handleResult(context, err, success: 'Invoice design saved – all phones will use it')) {
      setState(() => _dirty = false);
    }
  }

  Future<void> _pickLogo(bool camera) async {
    try {
      final id = await ImageService.instance.pick(camera: camera);
      if (id != null) _set(() => _s.logoId = id);
    } catch (_) {
      if (mounted) showSnack(context, 'Could not get the picture', error: true);
    }
  }

  Future<void> _pickQr() async {
    try {
      final id = await ImageService.instance.pick(camera: false);
      if (id != null) _set(() => _s.qrImageId = id);
    } catch (_) {
      if (mounted) showSnack(context, 'Could not get the picture', error: true);
    }
  }

  PrintDoc _sampleDoc() {
    final oc = context.read<OrderController>();
    final real = oc.orders.where((o) => o.invoiceNo > 0).toList()..sort((a, b) => b.invoiceNo.compareTo(a.invoiceNo));
    if (real.isNotEmpty) return orderDoc(context, real.first, settings: _s);
    return PrintDoc(
      title: 'INVOICE',
      number: invoiceLabelOf(1001),
      isInvoice: true,
      qrData: 'CDMS|sample|INV-1001|Sample Store|${AppConfig.currency} 2,450',
      partyLines: const ['Sample General Store', 'Khata: K-101', 'Phone: 0300-0000000', 'Booker: Ahmad'],
      headers: [
        'Item', 'Qty',
        if (_s.showFreeCol) 'Free',
        if (_s.showRateCol) 'Rate',
        if (_s.showDiscCol) 'Disc%',
        'Amount',
      ],
      rows: [
        ['Cup Cake', '2 box', if (_s.showFreeCol) '0', if (_s.showRateCol) '220', if (_s.showDiscCol) '0', '440'],
        ['Pan Bahar', '3 box', if (_s.showFreeCol) '1', if (_s.showRateCol) '470', if (_s.showDiscCol) '2', '1,382'],
        ['Almond', '1 box', if (_s.showFreeCol) '0', if (_s.showRateCol) '230', if (_s.showDiscCol) '0', '230'],
      ],
      totals: [
        MapEntry('Gross', money(2460)),
        MapEntry('Scheme discount', money(28)),
        MapEntry('Net amount', money(2432)),
        if (_s.showPrevBalance) MapEntry('Previous balance', money(5080)),
        if (_s.showPrevBalance) MapEntry('Total khata balance', money(7512)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: ShellPage(
        title: 'Invoice Designer',
        actions: [
          TextButton.icon(
            onPressed: _save,
            icon: Icon(Icons.save_rounded, color: _dirty ? AppColors.green : null),
            label: Text('Save', style: TextStyle(color: _dirty ? AppColors.green : null, fontWeight: FontWeight.w700)),
          ),
        ],
        bottom: TabBar(
          onTap: (_) => setState(_readText),
          tabs: const [Tab(text: 'Design'), Tab(text: 'Preview')],
        ),
        body: TabBarView(physics: const NeverScrollableScrollPhysics(), children: [
          _design(),
          _preview(),
        ]),
      ),
    );
  }

  Widget _preview() {
    final doc = _sampleDoc();
    return PdfPreview(
      key: ValueKey(_s.toMap().toString()),
      build: (_) => PdfService.instance.build(doc, settings: _s),
      allowPrinting: true,
      allowSharing: true,
      canChangePageFormat: false,
      canChangeOrientation: false,
      canDebug: false,
      pdfFileName: 'invoice_preview.pdf',
    );
  }

  Widget _field(String key, String label, {int lines = 1, TextInputType? type}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: _t[key],
          maxLines: lines,
          keyboardType: type,
          onChanged: (_) => _dirty = true,
          decoration: InputDecoration(labelText: label),
        ),
      );

  Widget _switch(String title, bool v, ValueChanged<bool> f, {String? sub}) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: Text(title),
        subtitle: sub == null ? null : Text(sub, style: const TextStyle(fontSize: 11)),
        value: v,
        onChanged: (x) => _set(() => f(x)),
      );

  Widget _design() {
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 40), children: [
      const Text('Design your own invoice. Check it in the Preview tab, then Save – every phone will print this design.',
          style: TextStyle(fontSize: 12, color: AppColors.muted)),
      const SectionTitle('Template'),
      Row(children: [
        for (final t in _templates)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: AppCard(
                onTap: () => _set(() => _s.template = t.$1),
                color: _s.template == t.$1 ? Color(_s.color).withValues(alpha: 0.12) : null,
                padding: const EdgeInsets.all(10),
                child: Column(children: [
                  Icon(t.$4, color: _s.template == t.$1 ? Color(_s.color) : AppColors.muted, size: 28),
                  const Gap(4),
                  Text(t.$2, style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(t.$3, textAlign: TextAlign.center, style: const TextStyle(fontSize: 10, color: AppColors.muted)),
                ]),
              ),
            ),
          ),
      ]),
      const SectionTitle('Colour'),
      Wrap(spacing: 10, runSpacing: 10, children: [
        for (final c in _colors)
          GestureDetector(
            onTap: () => _set(() => _s.color = c),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: Color(c),
                shape: BoxShape.circle,
                border: Border.all(color: _s.color == c ? AppColors.blue : Colors.transparent, width: 3),
              ),
              child: _s.color == c ? const Icon(Icons.check_rounded, color: Colors.white, size: 18) : null,
            ),
          ),
      ]),
      const SectionTitle('Logo'),
      Row(children: [
        ProductThumb(key: ValueKey(_s.logoId), imageId: _s.logoId, name: _t['businessName']!.text, size: 64),
        const SizedBox(width: 12),
        Expanded(
          child: Wrap(spacing: 4, children: [
            TextButton.icon(onPressed: () => _pickLogo(false), icon: const Icon(Icons.photo_library_rounded), label: const Text('Gallery')),
            TextButton.icon(onPressed: () => _pickLogo(true), icon: const Icon(Icons.photo_camera_rounded), label: const Text('Camera')),
            if (_s.logoId.isNotEmpty)
              TextButton.icon(
                onPressed: () => _set(() => _s.logoId = ''),
                icon: const Icon(Icons.delete_outline_rounded, color: AppColors.red),
                label: const Text('Remove', style: TextStyle(color: AppColors.red)),
              ),
          ]),
        ),
      ]),
      _switch('Show logo on invoice', _s.showLogo, (v) => _s.showLogo = v),
      const SectionTitle('Business details'),
      _field('businessName', 'Business name'),
      _field('tagline', 'Tagline (e.g. Distribution & Wholesale)'),
      _field('address', 'Address', lines: 2),
      Row(children: [
        Expanded(child: _field('phone', 'Phone', type: TextInputType.phone)),
        const Gap(),
        Expanded(child: _field('ntn', 'NTN / STRN')),
      ]),
      _field('email', 'Email', type: TextInputType.emailAddress),
      const SectionTitle('Owner / contact numbers'),
      _field('contacts', 'One per line: number, name', lines: 4),
      const Text('e.g.  0333 3850625, Madhur Kumar  – shown side by side in the invoice header with the name under each number.',
          style: TextStyle(fontSize: 11, color: AppColors.muted)),
      const SectionTitle('Header'),
      _field('title', 'Invoice title (e.g. INVOICE, SALES INVOICE, BILL)'),
      SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'left', label: Text('Left'), icon: Icon(Icons.format_align_left_rounded)),
          ButtonSegment(value: 'center', label: Text('Center'), icon: Icon(Icons.format_align_center_rounded)),
        ],
        selected: {_s.headerAlign},
        onSelectionChanged: (v) => _set(() => _s.headerAlign = v.first),
      ),
      const SectionTitle('Paper size'),
      SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'a4', label: Text('A4')),
          ButtonSegment(value: 'a5', label: Text('A5')),
          ButtonSegment(value: '80mm', label: Text('80mm')),
          ButtonSegment(value: '58mm', label: Text('58mm')),
        ],
        selected: {_s.paper},
        onSelectionChanged: (v) => _set(() => _s.paper = v.first),
      ),
      const Gap(6),
      const Text('80mm / 58mm = thermal roll layout (for PDF print / share). Bluetooth printer always prints the roll layout.',
          style: TextStyle(fontSize: 11, color: AppColors.muted)),
      const SectionTitle('Text size'),
      Row(children: [
        const Text('A', style: TextStyle(fontSize: 12)),
        Expanded(
          child: Slider(
            value: _s.fontScale,
            min: 0.8,
            max: 1.3,
            divisions: 10,
            label: '${(_s.fontScale * 100).round()}%',
            onChanged: (v) => _set(() => _s.fontScale = v),
          ),
        ),
        const Text('A', style: TextStyle(fontSize: 20)),
      ]),
      const SectionTitle('What to show'),
      _switch('QR code', _s.showQr, (v) => _s.showQr = v, sub: 'Top right of the invoice'),
      if (_s.showQr)
        AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('What should the QR open?', style: TextStyle(fontWeight: FontWeight.w600)),
            const Gap(8),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'link', icon: Icon(Icons.link_rounded), label: Text('My link')),
                ButtonSegment(value: 'image', icon: Icon(Icons.qr_code_2_rounded), label: Text('My QR')),
                ButtonSegment(value: 'invoice', icon: Icon(Icons.receipt_rounded), label: Text('Bill info')),
              ],
              selected: {_s.qrMode},
              onSelectionChanged: (v) => _set(() => _s.qrMode = v.first),
            ),
            const Gap(10),
            if (_s.qrMode == 'link')
              TextField(
                controller: _t['qrLink'],
                keyboardType: TextInputType.url,
                onChanged: (_) => _dirty = true,
                decoration: const InputDecoration(
                  labelText: 'Link (e.g. WhatsApp group link)',
                  hintText: 'https://chat.whatsapp.com/…',
                ),
              ),
            if (_s.qrMode == 'image')
              Row(children: [
                ProductThumb(key: ValueKey(_s.qrImageId), imageId: _s.qrImageId, name: 'QR', size: 64),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    TextButton.icon(
                        onPressed: _pickQr, icon: const Icon(Icons.photo_library_rounded), label: const Text('Upload QR picture')),
                    const Text('Thermal printer prints the link QR (fill "My link" too).',
                        style: TextStyle(fontSize: 11, color: AppColors.muted)),
                  ]),
                ),
              ]),
            if (_s.qrMode == 'invoice')
              const Text('QR holds invoice no., shop and amount – scan in the app to open the invoice.',
                  style: TextStyle(fontSize: 12, color: AppColors.muted)),
            const Gap(10),
            const Text('QR size', style: TextStyle(fontWeight: FontWeight.w600)),
            const Gap(6),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 's', label: Text('Small')),
                ButtonSegment(value: 'm', label: Text('Medium')),
                ButtonSegment(value: 'l', label: Text('Large')),
                ButtonSegment(value: 'xl', label: Text('X-Large')),
              ],
              selected: {_s.qrSize},
              onSelectionChanged: (v) => _set(() => _s.qrSize = v.first),
            ),
            const Gap(10),
            TextField(
              controller: _t['qrCaption'],
              onChanged: (_) => _dirty = true,
              decoration: const InputDecoration(labelText: 'Text under QR (optional)', hintText: 'Scan to join our WhatsApp group'),
            ),
          ]),
        ),
      _switch('Product photos', _s.showPhotos, (v) => _s.showPhotos = v, sub: 'A4 / A5 only'),
      _switch('Free pieces column', _s.showFreeCol, (v) => _s.showFreeCol = v),
      _switch('Rate column', _s.showRateCol, (v) => _s.showRateCol = v),
      _switch('Discount % column', _s.showDiscCol, (v) => _s.showDiscCol = v),
      _switch('Discount details', _s.showDiscountDetails, (v) => _s.showDiscountDetails = v,
          sub: 'When a rate is reduced: price, discount and final rate'),
      _switch('Previous & total khata balance', _s.showPrevBalance, (v) => _s.showPrevBalance = v),
      _switch('Booker name', _s.showBooker, (v) => _s.showBooker = v),
      _switch('Delivery person name', _s.showSalesman, (v) => _s.showSalesman = v),
      _switch('Signature lines', _s.showSignatures, (v) => _s.showSignatures = v),
      const SectionTitle('Terms & footer'),
      _field('terms', 'Terms & conditions (optional)', lines: 3),
      _field('footer', 'Footer line'),
      const Gap(10),
      FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save_rounded), label: const Text('Save invoice design')),
    ]);
  }
}
