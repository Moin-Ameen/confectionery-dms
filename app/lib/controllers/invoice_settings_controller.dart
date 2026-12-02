import '../models/invoice_settings.dart';
import '../services/invoice_settings_store.dart';
import '../services/local_db.dart';
import '../services/settings_service.dart';
import 'base_controller.dart';

/// Reads / saves the synced invoice design (same on every phone).
class InvoiceSettingsController extends BaseController {
  static const docId = 'invoice';

  static InvoiceSettings current() => loadInvoiceSettings();

  InvoiceSettings get settings => current();

  Future<String?> save(InvoiceSettings s) async {
    if (s.businessName.trim().isEmpty) return 'Business name is required';
    await db.put(Col.appSettings, s.toMap());
    // keep old per-phone values in step (used as fallback)
    final p = SettingsService.instance;
    p.businessName = s.businessName;
    p.businessAddress = s.address;
    p.businessPhone = s.phone;
    p.invoiceFooter = s.footer;
    await log('edited', 'Invoice design', details: '${s.template} · ${s.paper}');
    changed();
    return null;
  }
}
