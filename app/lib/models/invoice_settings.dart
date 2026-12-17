import 'base_model.dart';

/// Invoice / document design chosen by the client in the Invoice Designer.
/// Stored in the synced `app_settings` collection (doc id "invoice") so every phone prints the same.
class InvoiceSettings implements BaseModel {
  @override
  String get id => 'invoice';

  String template; // classic / modern / minimal
  int color; // ARGB
  String logoId;
  String businessName;
  String tagline;
  String address;
  String phone;
  String email;
  String ntn;
  String headerAlign; // left / center
  String title; // e.g. INVOICE / SALES INVOICE / BILL
  String paper; // a4 / a5 / 80mm / 58mm
  double fontScale;
  bool showLogo;
  bool showQr;
  String qrMode; // invoice (bill details) / link (client's own link e.g. WhatsApp group) / image (uploaded QR picture)
  String qrLink;
  String qrImageId;
  String qrCaption; // small text under the QR
  String qrSize; // s / m / l / xl
  /// Owners / contact numbers shown in the header, one per line: "0333 3850625, Madhur Kumar"
  String contacts;
  bool showPhotos;
  bool showFreeCol;
  bool showDiscCol;
  bool showDiscountDetails; // TP, discount per unit, final rate + discount totals
  bool showRateCol;
  bool showPrevBalance;
  bool showBooker;
  bool showSalesman;
  bool showSignatures;
  String terms;
  String footer;

  InvoiceSettings({
    this.template = 'classic',
    this.color = 0xFF0F3460,
    this.logoId = '',
    this.businessName = 'My Distribution',
    this.tagline = '',
    this.address = '',
    this.phone = '',
    this.email = '',
    this.ntn = '',
    this.headerAlign = 'left',
    this.title = 'INVOICE',
    this.paper = 'a4',
    this.fontScale = 1.0,
    this.showLogo = true,
    this.showQr = true,
    this.qrMode = 'invoice',
    this.qrLink = '',
    this.qrImageId = '',
    this.qrCaption = '',
    this.qrSize = 'l',
    this.contacts = '',
    this.showPhotos = false,
    this.showFreeCol = true,
    this.showDiscCol = true,
    this.showDiscountDetails = true,
    this.showRateCol = true,
    this.showPrevBalance = true,
    this.showBooker = true,
    this.showSalesman = true,
    this.showSignatures = false,
    this.terms = '',
    this.footer = 'Thank you for your business!',
  });

  bool get isRoll => paper == '80mm' || paper == '58mm';

  /// (number, name) pairs from [contacts].
  List<(String, String)> get contactList => [
        for (final l in contacts.split('\n'))
          if (l.trim().isNotEmpty)
            (() {
              final i = l.indexOf(',');
              return i < 0 ? (l.trim(), '') : (l.substring(0, i).trim(), l.substring(i + 1).trim());
            })(),
      ];

  /// QR side in PDF points for the A4/A5 header, or for roll paper.
  double qrPoints({required bool roll, required bool narrow}) {
    const a4 = {'s': 70.0, 'm': 95.0, 'l': 125.0, 'xl': 155.0};
    const r80 = {'s': 90.0, 'm': 115.0, 'l': 140.0, 'xl': 170.0};
    const r58 = {'s': 75.0, 'm': 95.0, 'l': 115.0, 'xl': 130.0};
    final m = roll ? (narrow ? r58 : r80) : a4;
    final v = m[qrSize] ?? m['l']!;
    return (!roll && narrow) ? v * 0.85 : v; // A5 a little smaller
  }

  /// ESC/POS QR module size for Bluetooth printers.
  int qrModule(bool wide) => switch (qrSize) {
        's' => wide ? 5 : 4,
        'm' => wide ? 6 : 5,
        'xl' => wide ? 9 : 7,
        _ => wide ? 8 : 6,
      };

  /// Text to encode in the QR for a document (empty = no text QR).
  String qrText(String invoiceData) => switch (qrMode) {
        'link' => qrLink.trim(),
        'image' => '',
        _ => invoiceData,
      };

  InvoiceSettings copy() => InvoiceSettings.fromMap(toMap());

  @override
  Map<String, dynamic> toMap() => {
        'id': id,
        'template': template,
        'color': color,
        'logoId': logoId,
        'businessName': businessName,
        'tagline': tagline,
        'address': address,
        'phone': phone,
        'email': email,
        'ntn': ntn,
        'headerAlign': headerAlign,
        'title': title,
        'paper': paper,
        'fontScale': fontScale,
        'showLogo': showLogo,
        'showQr': showQr,
        'qrMode': qrMode,
        'qrLink': qrLink,
        'qrImageId': qrImageId,
        'qrCaption': qrCaption,
        'qrSize': qrSize,
        'contacts': contacts,
        'showPhotos': showPhotos,
        'showFreeCol': showFreeCol,
        'showDiscCol': showDiscCol,
        'showDiscountDetails': showDiscountDetails,
        'showRateCol': showRateCol,
        'showPrevBalance': showPrevBalance,
        'showBooker': showBooker,
        'showSalesman': showSalesman,
        'showSignatures': showSignatures,
        'terms': terms,
        'footer': footer,
      };

  factory InvoiceSettings.fromMap(Map<String, dynamic> m) {
    bool b(String k, bool d) => m[k] is bool ? m[k] as bool : d;
    String s(String k, String d) => m[k] == null ? d : toS(m[k]);
    return InvoiceSettings(
      template: s('template', 'classic'),
      color: m['color'] is num ? (m['color'] as num).toInt() : 0xFF0F3460,
      logoId: s('logoId', ''),
      businessName: s('businessName', 'My Distribution'),
      tagline: s('tagline', ''),
      address: s('address', ''),
      phone: s('phone', ''),
      email: s('email', ''),
      ntn: s('ntn', ''),
      headerAlign: s('headerAlign', 'left'),
      title: s('title', 'INVOICE'),
      paper: s('paper', 'a4'),
      fontScale: m['fontScale'] is num ? (m['fontScale'] as num).toDouble() : 1.0,
      showLogo: b('showLogo', true),
      showQr: b('showQr', true),
      qrMode: s('qrMode', 'invoice'),
      qrLink: s('qrLink', ''),
      qrImageId: s('qrImageId', ''),
      qrSize: const ['s', 'm', 'l', 'xl'].contains(s('qrSize', 'l')) ? s('qrSize', 'l') : 'l',
      contacts: s('contacts', ''),
      qrCaption: s('qrCaption', ''),
      showPhotos: b('showPhotos', false),
      showFreeCol: b('showFreeCol', true),
      showDiscCol: b('showDiscCol', true),
      showDiscountDetails: b('showDiscountDetails', true),
      showRateCol: b('showRateCol', true),
      showPrevBalance: b('showPrevBalance', true),
      showBooker: b('showBooker', true),
      showSalesman: b('showSalesman', true),
      showSignatures: b('showSignatures', false),
      terms: s('terms', ''),
      footer: s('footer', 'Thank you for your business!'),
    );
  }
}
