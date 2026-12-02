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
  bool showPhotos;
  bool showFreeCol;
  bool showDiscCol;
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
    this.showPhotos = false,
    this.showFreeCol = true,
    this.showDiscCol = true,
    this.showRateCol = true,
    this.showPrevBalance = true,
    this.showBooker = true,
    this.showSalesman = true,
    this.showSignatures = false,
    this.terms = '',
    this.footer = 'Thank you for your business!',
  });

  bool get isRoll => paper == '80mm' || paper == '58mm';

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
        'showPhotos': showPhotos,
        'showFreeCol': showFreeCol,
        'showDiscCol': showDiscCol,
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
      showPhotos: b('showPhotos', false),
      showFreeCol: b('showFreeCol', true),
      showDiscCol: b('showDiscCol', true),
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
