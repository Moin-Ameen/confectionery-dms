import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app.dart';
import '../../config/app_config.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/cleanup_controller.dart';
import '../../controllers/order_controller.dart';
import '../../controllers/demo_seeder.dart';
import '../../controllers/inventory_controller.dart';
import '../../controllers/shop_controller.dart';
import '../../controllers/sync_controller.dart';
import '../../models/user.dart';
import '../../services/bt_printer_service.dart';
import '../../services/settings_service.dart';
import '../shell/shell_page.dart';
import '../../controllers/permissions.dart';
import '../../services/invoice_settings_store.dart';
import '../shell/home_shell.dart';
import '../widgets/common.dart';
import 'duty_schedule_view.dart';
import 'early_pay_view.dart';
import '../widgets/update_sheet.dart';
import '../../controllers/update_controller.dart';

class SettingsView extends StatefulWidget {
  const SettingsView({super.key});

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  final s = SettingsService.instance;
  late final _name = TextEditingController(text: s.businessName);
  late final _addr = TextEditingController(text: s.businessAddress);
  late final _phone = TextEditingController(text: s.businessPhone);
  late final _footer = TextEditingController(text: s.invoiceFooter);
  late final _url = TextEditingController(text: s.apiBaseUrl);
  late final _token = TextEditingController(text: s.apiToken);

  Future<void> _renumber(BuildContext context) async {
    final ok = await confirmDialog(
      context,
      'Renumber all invoices?',
      'Every current invoice gets a new number INV-0001, INV-0002 … in date order. '
          'Old printed bills will show old numbers. A server backup is taken first. Internet is needed.',
      ok: 'Continue',
      color: AppColors.red,
    );
    if (!ok || !context.mounted) return;
    final ctrl = TextEditingController();
    final pass = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Owner password'),
        content: TextField(
          controller: ctrl,
          obscureText: true,
          autofocus: true,
          decoration: const InputDecoration(prefixIcon: Icon(Icons.lock_rounded)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('OK')),
        ],
      ),
    );
    if (pass == null || pass.isEmpty || !context.mounted) return;
    final word = await promptText(context, 'Type RENUMBER to confirm', required: true);
    if (word?.trim() != 'RENUMBER' || !context.mounted) {
      if (context.mounted) showSnack(context, 'Cancelled – RENUMBER was not typed', error: true);
      return;
    }
    showSnack(context, 'Renumbering… please wait');
    final err = await context.read<CleanupController>().renumberInvoices(password: pass);
    if (context.mounted) handleResult(context, err, success: 'Invoices renumbered – now INV-0001 onwards');
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    final sync = context.watch<SyncController>();
    final me = auth.user!;
    final isOwner = me.role == UserRole.owner;
    final canEdit = isOwner || me.role == UserRole.manager;

    return ShellPage(
      title: 'Settings & Sync',
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 30), children: [
        // ---- Profile ----
        AppCard(
          gradient: AppColors.primaryGradient,
          child: Row(children: [
            Avatar(me.initials, color: AppColors.blue, size: 48),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(me.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16)),
                Text('@${me.username} · ${me.role.label}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
              ]),
            ),
            TextButton(
              onPressed: () => _changePassword(context, auth),
              child: const Text('Password', style: TextStyle(color: Colors.white)),
            ),
          ]),
        ).entrance(0),

        // ---- Sync ----
        const SectionTitle('Online sync'),
        AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(
                !sync.configured ? Icons.phone_android_rounded : (sync.online ? Icons.cloud_done_rounded : Icons.cloud_off_rounded),
                color: sync.online && sync.configured ? AppColors.green : AppColors.muted,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(!sync.configured ? 'Offline mode (data on this phone)' : (sync.online ? 'Online' : 'No internet'),
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(
                    '${sync.pendingChanges} changes waiting · last sync ${sync.lastSyncAt == null ? 'never' : dateTimeFmt(sync.lastSyncAt!)}',
                    style: const TextStyle(fontSize: 12, color: AppColors.muted),
                  ),
                  if (sync.lastMessage.isNotEmpty) Text(sync.lastMessage, style: const TextStyle(fontSize: 12)),
                ]),
              ),
            ]),
            const Gap(),
            FilledButton.icon(
              icon: sync.syncing
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.sync_rounded),
              label: const Text('Sync now'),
              onPressed: sync.syncing ? null : () => sync.syncNow(),
            ),
            const Gap(8),
            const Text(
              'Data saves on the phone and syncs automatically whenever internet is available.',
              style: TextStyle(fontSize: 11, color: AppColors.muted),
            ),
            // Server details are built into the app; only the owner can see / change them.
            if (isOwner)
              Theme(
                data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('Advanced (server)', style: TextStyle(fontSize: 13, color: AppColors.muted)),
                  children: [
                    TextField(controller: _url, decoration: const InputDecoration(labelText: 'Server URL')),
                    const Gap(),
                    TextField(controller: _token, obscureText: true, decoration: const InputDecoration(labelText: 'API token')),
                    const Gap(),
                    OutlinedButton(
                      onPressed: () {
                        sync.saveServer(_url.text, _token.text);
                        showSnack(context, 'Server saved');
                      },
                      child: const Text('Save server'),
                    ),
                  ],
                ),
              ),
          ]),
        ),

        // ---- Business ----
        if (canEdit) ...[
          const SectionTitle('Business & invoice design'),
          AppCard(
            onTap: () => openScreen(Scr.invoiceDesign),
            child: Row(children: [
              const Icon(Icons.design_services_rounded, color: AppColors.blue),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(loadInvoiceSettings().businessName, style: const TextStyle(fontWeight: FontWeight.w600)),
                  const Text('Logo, business details, invoice layout, paper size, QR …',
                      style: TextStyle(fontSize: 12, color: AppColors.muted)),
                ]),
              ),
              const Icon(Icons.chevron_right_rounded),
            ]),
          ),
        ],

        // ---- Business rules ----
        if (canEdit) ...[
          const SectionTitle('Business rules'),
          Builder(builder: (context) {
            final shops = context.watch<ShopController>();
            return AppCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(children: [
                SwitchListTile(
                  value: shops.ruleBookStock,
                  onChanged: (v) => shops.setRule('ruleBookStock', v),
                  title: const Text('Book only available stock'),
                  subtitle: const Text('Stock = warehouse − pending, approved & invoiced orders. Checked again at approve & invoice.',
                      style: TextStyle(fontSize: 12)),
                ),
                if (shops.ruleBookStock)
                  SwitchListTile(
                    value: shops.ruleAdminNoStock,
                    onChanged: (v) => shops.setRule('ruleAdminNoStock', v),
                    title: const Text('Owner / manager may book without stock'),
                    subtitle: const Text('e.g. goods arriving – invoice still needs stock', style: TextStyle(fontSize: 12)),
                  ),
                const Divider(height: 1),
                SwitchListTile(
                  value: shops.ruleReturnLimit,
                  onChanged: (v) => shops.setRule('ruleReturnLimit', v),
                  title: const Text('Return limit'),
                  subtitle: Text('A shop cannot return more than it bought in the last ${shops.ruleReturnDays} days',
                      style: const TextStyle(fontSize: 12)),
                ),
                if (shops.ruleReturnLimit)
                  ListTile(
                    leading: const Icon(Icons.date_range_rounded),
                    title: const Text('Return window'),
                    trailing: Text('${shops.ruleReturnDays} days', style: const TextStyle(fontWeight: FontWeight.w700)),
                    onTap: () async {
                      final v = await promptText(context, 'Return window (days)', initial: '${shops.ruleReturnDays}', number: true);
                      final d = int.tryParse(v?.trim() ?? '');
                      if (d != null && d > 0) await shops.setRule('ruleReturnDays', d);
                    },
                  ),
                const Divider(height: 1),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 12, 16, 2),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Which price is used', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
                for (final ch in const [('booking', 'Order booking', Icons.edit_note_rounded), ('counter', 'Counter sale', Icons.point_of_sale_rounded), ('van', 'Van sale', Icons.local_shipping_rounded)])
                  ListTile(
                    dense: true,
                    leading: Icon(ch.$3),
                    title: Text(ch.$2),
                    trailing: DropdownButton<String>(
                      value: context.read<OrderController>().priceRule(ch.$1),
                      underline: const SizedBox(),
                      items: const [
                        DropdownMenuItem(value: 'shop', child: Text("Shop's type")),
                        DropdownMenuItem(value: 'ws', child: Text('Wholesale')),
                        DropdownMenuItem(value: 'rt', child: Text('Retail')),
                      ],
                      onChanged: (v) => shops.setRule('price_${ch.$1}', v ?? 'shop'),
                    ),
                  ),
                SwitchListTile(
                  value: (shops.generalRule('priceSwitch') != false),
                  onChanged: (v) => shops.setRule('priceSwitch', v),
                  title: const Text('Staff can switch WS / Retail'),
                  subtitle: const Text("\"Shop's type\" = retail shops & walk-in get retail, others wholesale. Owner / manager can always switch.",
                      style: TextStyle(fontSize: 12)),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.event_available_rounded),
                  title: const Text('Payment terms'),
                  subtitle: Text('Every bill must be cleared within ${shops.paymentDays} days (due date printed on the bill)',
                      style: const TextStyle(fontSize: 12)),
                  trailing: const Icon(Icons.edit_rounded, size: 18),
                  onTap: () async {
                    final v = await promptText(context, 'Clear bill within how many days?', initial: '${shops.paymentDays}', number: true);
                    final n = int.tryParse(v?.trim() ?? '');
                    if (n != null && n > 0) await shops.setRule('paymentDays', n);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.notification_important_rounded),
                  title: const Text('Old bill alert'),
                  subtitle: Text('Alert when a bill is not cleared after ${shops.alertDays} days', style: const TextStyle(fontSize: 12)),
                  trailing: const Icon(Icons.edit_rounded, size: 18),
                  onTap: () async {
                    final v = await promptText(context, 'Alert after how many days?', initial: '${shops.alertDays}', number: true);
                    final n = int.tryParse(v?.trim() ?? '');
                    if (n != null && n > 0) await shops.setRule('alertDays', n);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.local_offer_rounded),
                  title: const Text('Payment scheme (company-wise)'),
                  subtitle: Text(
                      shops.companySchemes.isEmpty
                          ? 'Off – e.g. Deer: within 20 days 120/ctn, later 90/ctn'
                          : '${shops.companySchemes.length} companies have a scheme',
                      style: const TextStyle(fontSize: 12)),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const EarlyPayView())),
                ),
                ListTile(
                  leading: const Icon(Icons.schedule_rounded),
                  title: const Text('Duty timings'),
                  subtitle: const Text('Auto duty on / off for bookers & van salesmen', style: TextStyle(fontSize: 12)),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DutyScheduleView())),
                ),
                if (isOwner)
                  ListTile(
                    leading: const Icon(Icons.format_list_numbered_rounded, color: AppColors.red),
                    title: const Text('Renumber invoices (INV-0001…)'),
                    subtitle: const Text('Owner only · all current invoices get new numbers from 0001 in date order',
                        style: TextStyle(fontSize: 12)),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _renumber(context),
                  ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.price_change_rounded),
                  title: const Text('Rate limits & credit limits'),
                  subtitle: const Text('Per booker in Users (rate % below / above TP) and in Credit Limits', style: TextStyle(fontSize: 12)),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => openScreen(Scr.users),
                ),
              ]),
            );
          }),
        ],

        // ---- Printer ----
        const SectionTitle('Bluetooth printer'),
        AppCard(
          onTap: () => _pickPrinter(context),
          child: Row(children: [
            const Icon(Icons.print_rounded, color: AppColors.blue),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.printerName.isEmpty ? 'No printer selected' : s.printerName, style: const TextStyle(fontWeight: FontWeight.w600)),
                const Text('Pair the printer in phone Bluetooth settings first', style: TextStyle(fontSize: 12, color: AppColors.muted)),
              ]),
            ),
            const Icon(Icons.chevron_right_rounded),
          ]),
        ),

        // ---- Appearance ----
        const SectionTitle('Appearance'),
        AppCard(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: SwitchListTile(
            title: const Text('Dark mode'),
            secondary: const Icon(Icons.dark_mode_rounded),
            value: s.darkMode,
            onChanged: (v) {
              s.darkMode = v;
              themeMode.value = v ? ThemeMode.dark : ThemeMode.light;
              setState(() {});
            },
          ),
        ),

        // ---- Demo ----
        if (isOwner) ...[
          const SectionTitle('Demo data'),
          AppCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text(
                'Loads sample routes, shops, products, stock and one user for every role (password 1234: manager, accountant, cashier, store, booker, salesman).',
                style: TextStyle(fontSize: 12),
              ),
              const Gap(),
              OutlinedButton.icon(
                icon: const Icon(Icons.auto_awesome_rounded),
                label: const Text('Load demo data'),
                onPressed: () async {
                  final ok = await confirmDialog(context, 'Load demo data', 'Only use this on a fresh install. Continue?');
                  if (!ok || !context.mounted) return;
                  final err = await DemoSeeder(context.read<InventoryController>(), context.read<ShopController>()).run();
                  if (context.mounted) handleResult(context, err, success: 'Demo data loaded');
                },
              ),
            ]),
          ),
        ],
        // ---- App update ----
        const SectionTitle('App version'),
        Builder(builder: (context) {
          final uc = context.watch<UpdateController>();
          return AppCard(
            child: Row(children: [
              const Icon(Icons.system_update_rounded, color: AppColors.blue),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(uc.currentLabel.isEmpty ? '-' : uc.currentLabel, style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(uc.available != null ? 'New build ${uc.available!.build} available' : 'Updates install automatically from the server',
                      style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                ]),
              ),
              uc.checking
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : TextButton(onPressed: () => checkForUpdate(context, manual: true), child: const Text('Check')),
            ]),
          );
        }),
        const Gap(24),
        const Center(child: Text(AppConfig.appName, style: TextStyle(color: AppColors.muted, fontSize: 12))),
        const Center(child: Text(AppConfig.poweredBy, style: TextStyle(color: AppColors.muted, fontSize: 11))),
      ]),
    );
  }

  Future<void> _pickPrinter(BuildContext context) async {
    final list = await BtPrinterService.instance.pairedDevices();
    if (!context.mounted) return;
    if (list.isEmpty) {
      showSnack(context, 'No paired Bluetooth printers. Turn on Bluetooth and pair the printer.', error: true);
      return;
    }
    final d = await pickFromList<BtDevice>(context, title: 'Select printer', items: list, label: (d) => d.name, subtitle: (d) => d.mac);
    if (d == null) return;
    s.printerMac = d.mac;
    s.printerName = d.name;
    setState(() {});
  }

  Future<void> _changePassword(BuildContext context, AuthController auth) async {
    final oldP = TextEditingController();
    final newP = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Change password'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: oldP, obscureText: true, decoration: const InputDecoration(labelText: 'Current password')),
          const Gap(),
          TextField(controller: newP, obscureText: true, decoration: const InputDecoration(labelText: 'New password')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Change')),
        ],
      ),
    );
    if (ok != true) return;
    final err = await auth.changePassword(oldP.text, newP.text);
    if (context.mounted) handleResult(context, err, success: 'Password changed');
  }
}
