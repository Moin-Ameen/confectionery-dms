import '../models/user.dart';

/// Screen keys (used for role permissions and navigation).
class Scr {
  static const dashboard = 'dashboard';
  // Stock & inventory
  static const products = 'products';
  static const companies = 'companies';
  static const purchases = 'purchases';
  static const stock = 'stock';
  static const vanStock = 'vanStock';
  static const adjust = 'adjust';
  static const alerts = 'alerts';
  // Booker, shops
  static const routes = 'routes';
  static const shops = 'shops';
  /// view = see all shops on the map; add = save a shop's GPS location standing at the shop
  static const shopMap = 'shopMap';
  static const booking = 'booking';
  static const schemes = 'schemes';
  static const creditLimits = 'creditLimits';
  static const previousBills = 'previousBills';
  // Dispatch
  static const counterSale = 'counterSale';
  static const vanSale = 'vanSale';
  static const announcements = 'announcements';
  static const noOrders = 'noOrders';
  static const orders = 'orders';
  static const invoices = 'invoices';
  static const loadSheets = 'loadSheets';
  static const delivery = 'delivery';
  // Returns
  static const returns = 'returns';
  // Recovery
  static const recovery = 'recovery';
  static const slips = 'slips';
  static const outstanding = 'outstanding';
  // Accounts
  static const chartAccounts = 'chartAccounts';
  static const vouchers = 'vouchers';
  static const ledgers = 'ledgers';
  static const cashbook = 'cashbook';
  static const expenses = 'expenses';
  static const finReports = 'finReports';
  // Reports
  static const salesmanReport = 'salesmanReport';
  static const performance = 'performance';
  static const commission = 'commission';
  // GPS
  static const liveMap = 'liveMap';
  static const routeHistory = 'routeHistory';
  static const gpsAlerts = 'gpsAlerts';
  // Admin
  static const users = 'users';
  static const activityLog = 'activityLog';
  static const invoiceDesign = 'invoiceDesign';
  static const settings = 'settings';
  static const backup = 'backup';
  static const bookerCredit = 'bookerCredit';
  static const bookerReport = 'bookerReport';
  static const supplierPayable = 'supplierPayable';
  static const intelligence = 'intelligence';
  static const dataCleanup = 'dataCleanup';

  static const all = [
    dashboard, products, companies, purchases, stock, vanStock, adjust, alerts,
    routes, shops, shopMap, creditLimits, previousBills, booking, schemes, counterSale, vanSale, announcements, orders, invoices, loadSheets, delivery, returns,
    recovery, slips, outstanding, chartAccounts, vouchers, ledgers, cashbook, expenses, finReports,
    salesmanReport, performance, commission, noOrders, liveMap, routeHistory, gpsAlerts, users, activityLog, invoiceDesign, backup, dataCleanup, settings, bookerCredit, bookerReport, supplierPayable, intelligence,
  ];

  static const titles = {
    dashboard: 'Dashboard',
    products: 'Products',
    companies: 'Companies',
    purchases: 'Purchases',
    stock: 'Warehouse Stock',
    vanStock: 'Van Stock',
    adjust: 'Stock Count / Adjust',
    alerts: 'Stock Alerts',
    routes: 'Routes',
    shops: 'Shops & Credit',
    shopMap: 'Shops Map',
    booking: 'Book Order',
    schemes: 'Schemes',
    creditLimits: 'Credit Limits',
    previousBills: 'Previous Bills',
    counterSale: 'Counter Sale / POS',
    vanSale: 'Van Sale',
    announcements: 'Announcements',
    noOrders: 'No-order visits',
    orders: 'Orders & Approval',
    invoices: 'Invoices',
    loadSheets: 'Load Sheets',
    delivery: 'Delivery',
    returns: 'Returns',
    recovery: 'Recovery Entry',
    slips: 'Recovery Slips',
    outstanding: 'Outstanding',
    chartAccounts: 'Chart of Accounts',
    vouchers: 'Vouchers',
    ledgers: 'Ledgers',
    cashbook: 'Cash Book',
    expenses: 'Expenses',
    finReports: 'Financial Reports',
    salesmanReport: 'Salesman Daily Report',
    performance: 'Performance',
    commission: 'Commission',
    liveMap: 'Live Location',
    routeHistory: 'Booker Activity',
    gpsAlerts: 'GPS Alerts',
    users: 'Users & Roles',
    activityLog: 'Activity Log',
    invoiceDesign: 'Invoice Designer',
    backup: 'Data Backup',
    bookerCredit: 'Booker Credit',
    bookerReport: 'Booker Daily Report',
    supplierPayable: 'Supplier Payable',
    intelligence: 'Sales Intelligence',
    dataCleanup: 'Data Cleanup',
    settings: 'Settings & Sync',
  };
}

Set<String> _grant(Map<String, List<String>> m) {
  final s = <String>{};
  m.forEach((screen, actions) {
    for (final a in actions) {
      s.add('$screen:$a');
    }
  });
  return s;
}

const _v = [PermAction.view];
const _va = [PermAction.view, PermAction.add];
const _vae = [PermAction.view, PermAction.add, PermAction.edit];
const _vap = [PermAction.view, PermAction.approve];
const _full = PermAction.all;

Set<String> defaultPermissions(UserRole role) {
  switch (role) {
    case UserRole.owner:
      return _grant({for (final s in Scr.all) s: _full});
    case UserRole.manager:
      final m = {for (final s in Scr.all) s: _full};
      m[Scr.users] = _v;
      m[Scr.settings] = _v;
      m[Scr.backup] = _v;
      m.remove(Scr.dataCleanup); // owner only
      m.remove(Scr.intelligence); // super admin (owner) only
      return _grant(m);
    case UserRole.accountant:
      return _grant({
        Scr.dashboard: _v,
        Scr.announcements: _v,
        Scr.chartAccounts: _full,
        Scr.vouchers: _full,
        Scr.ledgers: _v,
        Scr.cashbook: _va,
        Scr.expenses: _full,
        Scr.finReports: _v,
        Scr.outstanding: _v,
        Scr.slips: _vap,
        Scr.invoices: _v,
        Scr.purchases: _v,
        Scr.supplierPayable: _va,
        Scr.bookerCredit: _v,
        Scr.bookerReport: _v,
        Scr.returns: _v,
        Scr.salesmanReport: _v,
        Scr.performance: _v,
        Scr.commission: _v,
        Scr.settings: _v,
      });
    case UserRole.cashier:
      return _grant({
        Scr.dashboard: _v,
        Scr.announcements: _v,
        Scr.counterSale: _va,
        Scr.vanSale: _vap, // approve van closing (cash count)
        Scr.slips: _vap,
        Scr.invoices: _v,
        Scr.cashbook: _va,
        Scr.expenses: _va,
        Scr.outstanding: _v,
        Scr.ledgers: _v,
        Scr.salesmanReport: _v,
        Scr.bookerReport: _v,
        Scr.settings: _v,
      });
    case UserRole.storekeeper:
      return _grant({
        Scr.dashboard: _v,
        Scr.announcements: _v,
        Scr.products: _vae,
        Scr.companies: _vae,
        Scr.purchases: _full,
        Scr.stock: _v,
        Scr.vanStock: _va,
        Scr.adjust: _va,
        Scr.alerts: _v,
        Scr.orders: _v,
        Scr.invoices: _v,
        Scr.loadSheets: _vae,
        Scr.vanSale: _vae, // load / unload vans
        Scr.returns: _vap,
        Scr.settings: _v,
      });
    case UserRole.booker:
      return _grant({
        Scr.dashboard: _v,
        Scr.announcements: _v,
        Scr.routes: _v,
        Scr.shops: _v, // adding / editing shops only when the owner allows it (Users → permissions)
        Scr.shopMap: [PermAction.add], // can save shop location at the shop; map only if owner allows
        Scr.booking: _va,
        Scr.orders: [PermAction.view, PermAction.edit],
        Scr.invoices: _v,
        Scr.delivery: _vae,
        Scr.vanStock: _v,
        Scr.schemes: _v,
        Scr.outstanding: _v,
        Scr.recovery: _va, // own bills only
        Scr.settings: _v,
      });
    case UserRole.vanSalesman:
      return _grant({
        Scr.dashboard: _v,
        Scr.announcements: _v,
        Scr.vanSale: _vae, // own van only
        Scr.shops: _v,
        Scr.shopMap: [PermAction.add],
        Scr.invoices: _v,
        Scr.recovery: _va,
        Scr.outstanding: _v,
        Scr.returns: _va,
        Scr.schemes: _v,
        Scr.products: _v,
        Scr.settings: _v,
      });
    case UserRole.salesman:
      return _grant({
        Scr.dashboard: _v,
        Scr.announcements: _v,
        Scr.shops: _v,
        Scr.shopMap: [PermAction.add],
        Scr.delivery: _vae,
        Scr.invoices: _v,
        Scr.vanStock: _v,
        Scr.recovery: _vae,
        Scr.returns: _va,
        Scr.outstanding: _v,
        Scr.salesmanReport: _v,
        Scr.settings: _v,
      });
  }
}

/// Company-wide screens a booker / salesman must never open, even if ticked in custom permissions
/// (they show every shop's / booker's money or company settings).
const fieldBlockedScreens = {
  Scr.companies, Scr.purchases, Scr.stock, Scr.adjust, Scr.alerts,
  Scr.creditLimits, Scr.previousBills, Scr.counterSale, Scr.loadSheets, Scr.slips,
  Scr.chartAccounts, Scr.vouchers, Scr.ledgers, Scr.cashbook, Scr.expenses, Scr.finReports,
  Scr.performance, Scr.commission, Scr.liveMap, Scr.routeHistory, Scr.gpsAlerts,
  Scr.users, Scr.activityLog, Scr.invoiceDesign, Scr.backup, Scr.dataCleanup, Scr.bookerCredit, Scr.supplierPayable, Scr.intelligence,
};

/// Field users: drop blocked screens and every approve right; products / settings stay view-only.
Set<String> limitFieldPermissions(Set<String> perms) => {
      for (final p in perms)
        if (!fieldBlockedScreens.contains(p.split(':').first) &&
            !p.endsWith(':${PermAction.approve}') &&
            !((p.startsWith('${Scr.products}:') || p.startsWith('${Scr.settings}:')) && !p.endsWith(':${PermAction.view}')))
          p
    };
