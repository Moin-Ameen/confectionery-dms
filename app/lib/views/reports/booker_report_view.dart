import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/report_controller.dart';
import '../../controllers/user_controller.dart';
import '../../models/user.dart';
import '../../services/pdf_service.dart';
import '../shell/shell_page.dart';
import '../widgets/common.dart';
import 'booker_credit_view.dart';

/// Daily booker report (like the salesman report): booking, productive shops, invoices, discount, recovery.
class BookerReportView extends StatefulWidget {
  const BookerReportView({super.key});

  @override
  State<BookerReportView> createState() => _BookerReportViewState();
}

class _BookerReportViewState extends State<BookerReportView> {
  DateTime _day = DateTime.now();

  @override
  Widget build(BuildContext context) {
    final rep = context.watch<ReportController>();
    final users = context.watch<UserController>();
    final me = context.watch<AuthController>().user!;
    final list = me.role.isField ? [me] : users.bookers.where((u) => u.active).toList();
    final rows = list.map((u) => rep.bookerDay(u, _day)).toList()..sort((a, b) => b.booked.compareTo(a.booked));
    double t(double Function(BookerDay) f) => rows.fold(0.0, (s, r) => s + f(r));
    int ti(int Function(BookerDay) f) => rows.fold(0, (s, r) => s + f(r));

    PrintDoc doc() => PrintDoc(
          title: 'DAILY BOOKER REPORT',
          number: dateFmt(_day),
          date: _day,
          headers: ['Booker', 'Orders', 'Booked', 'Shops', 'Invoiced', 'Rate disc.', 'Recovery', 'Returns', 'Market pending'],
          rows: [
            for (final r in rows)
              [
                r.user.name,
                '${r.orders}',
                num0(r.booked),
                '${r.productiveShops}/${r.routeShops}',
                num0(r.invoiced),
                num0(r.rateDiscount),
                num0(r.recovery),
                num0(r.returns),
                num0(r.marketPending),
              ]
          ],
          totals: [
            MapEntry('Total booked', money(t((r) => r.booked))),
            MapEntry('Total invoiced', money(t((r) => r.invoiced))),
            MapEntry('Total recovery', money(t((r) => r.recovery))),
            MapEntry('Market pending', money(t((r) => r.marketPending))),
          ],
        );

    return ShellPage(
      title: 'Booker Daily Report',
      actions: [
        PrintMenu(
          onShare: () => PdfService.instance.share(doc(), 'booker_report_${dateFmt(_day)}.pdf', landscape: true),
          onPrint: () => PdfService.instance.printDoc(doc(), landscape: true),
        ),
      ],
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        DayBar(day: _day, onChanged: (d) => setState(() => _day = d)),
        const Gap(),
        CardGrid(
          children: [
            StatCard(title: 'Booked (${ti((r) => r.orders)} orders)', value: money(t((r) => r.booked)), icon: Icons.add_shopping_cart_rounded, color: AppColors.navy),
            StatCard(title: 'Invoiced', value: money(t((r) => r.invoiced)), icon: Icons.receipt_long_rounded, color: AppColors.teal),
            StatCard(title: 'Recovery', value: money(t((r) => r.recovery)), icon: Icons.payments_rounded, color: AppColors.green),
            StatCard(title: 'Market pending', value: money(t((r) => r.marketPending)), icon: Icons.account_balance_wallet_rounded, color: AppColors.amber),
          ].asMap().entries.map((e) => e.value.entrance(e.key)).toList(),
        ),
        const SectionTitle('By booker'),
        if (rows.isEmpty) const EmptyState(text: 'No bookers'),
        for (var i = 0; i < rows.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: AppCard(
              onTap: me.role.isField
                  ? null
                  : () => Navigator.push(context, MaterialPageRoute(builder: (_) => BookerHistoryView(user: rows[i].user))),
              child: Column(children: [
                Row(children: [
                  Avatar(rows[i].user.initials, color: AppColors.navy, size: 38),
                  const SizedBox(width: 10),
                  Expanded(child: Text(rows[i].user.name, style: const TextStyle(fontWeight: FontWeight.w700))),
                  StatusChip(rows[i].orders == 0 ? 'no booking' : '${rows[i].orders} orders'),
                ]),
                const Gap(10),
                KV('Booked', money(rows[i].booked)),
                KV('Productive shops', '${rows[i].productiveShops} of ${rows[i].routeShops}'),
                KV('Invoices made', '${rows[i].invoices} · ${money(rows[i].invoiced)}'),
                KV('Rate discount given', money(rows[i].rateDiscount),
                    color: rows[i].rateDiscount > 0.5 ? AppColors.amber : null),
                KV('Recovery', money(rows[i].recovery)),
                KV('Returns', money(rows[i].returns)),
                KV('Market pending (all his bills)', money(rows[i].marketPending), bold: true),
              ]),
            ).entrance(i + 4),
          ),
        Center(child: Text('Amounts in ${AppConfig.currency}', style: const TextStyle(fontSize: 11, color: AppColors.muted))),
      ]),
    );
  }
}
