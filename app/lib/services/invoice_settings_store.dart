import '../models/invoice_settings.dart';
import 'local_db.dart';
import 'settings_service.dart';

/// Current invoice design (synced doc "invoice" in app_settings).
/// Before the first save, business details come from the old per-phone settings.
InvoiceSettings loadInvoiceSettings() {
  final m = LocalDb.instance.get(Col.appSettings, 'invoice');
  if (m != null) return InvoiceSettings.fromMap(m);
  final s = SettingsService.instance;
  return InvoiceSettings(
    businessName: s.businessName,
    address: s.businessAddress,
    phone: s.businessPhone,
    footer: s.invoiceFooter,
  );
}
