import 'base_model.dart';

enum UserRole { owner, manager, accountant, cashier, storekeeper, booker, salesman, vanSalesman }

extension UserRoleX on UserRole {
  String get label => const {
        UserRole.owner: 'Owner / Admin',
        UserRole.manager: 'Manager',
        UserRole.accountant: 'Accountant',
        UserRole.cashier: 'Cashier',
        UserRole.storekeeper: 'Store Keeper',
        UserRole.booker: 'Booker',
        UserRole.salesman: 'Salesman',
        UserRole.vanSalesman: 'Van Salesman',
      }[this]!;

  bool get isField => this == UserRole.booker || this == UserRole.salesman || this == UserRole.vanSalesman;
  bool get isAdminLevel => this == UserRole.owner || this == UserRole.manager;
}

UserRole roleFromString(String s) =>
    UserRole.values.firstWhere((r) => r.name == s, orElse: () => UserRole.salesman);

/// Permission actions per screen.
class PermAction {
  static const view = 'view';
  static const add = 'add';
  static const edit = 'edit';
  static const delete = 'delete';
  static const approve = 'approve';
  static const all = [view, add, edit, delete, approve];
}

class AppUser implements BaseModel {
  @override
  final String id;
  String name;
  String username;
  String passwordHash;
  UserRole role;
  String phone;
  String routeId;
  String vanName;
  bool active;

  /// Set of "screen:action" strings. Empty = use role defaults.
  Set<String> permissions;
  bool customPermissions;
  double commissionSalePct;
  double commissionRecoveryPct;
  double monthlyTarget;

  /// Max % a booker may reduce the rate below TP (set by owner). 0 = no reduction allowed.
  double maxRateDiscountPct;

  /// Max % a booker may raise the rate above TP (set by owner). 0 = no increase allowed.
  double maxRateIncreasePct;

  /// Routes this booker / salesman works on (their own portal shows only these shops).
  List<String> routeIds;

  /// Products this booker may sell. Empty = all products.
  List<String> productIds;

  /// Total udhaar (outstanding of all their shops) this booker may give. 0 = no limit.
  double creditLimit;
  DateTime createdAt;

  AppUser({
    required this.id,
    required this.name,
    required this.username,
    required this.passwordHash,
    required this.role,
    this.phone = '',
    this.routeId = '',
    this.vanName = '',
    this.active = true,
    Set<String>? permissions,
    this.customPermissions = false,
    this.commissionSalePct = 0,
    this.commissionRecoveryPct = 0,
    this.monthlyTarget = 0,
    this.maxRateDiscountPct = 0,
    this.maxRateIncreasePct = 0,
    List<String>? routeIds,
    List<String>? productIds,
    this.creditLimit = 0,
    DateTime? createdAt,
  })  : routeIds = routeIds ?? [],
        productIds = productIds ?? [],
        permissions = permissions ?? <String>{},
        createdAt = createdAt ?? DateTime.now();

  /// All routes of the user (keeps the old single routeId in step).
  Set<String> get allRouteIds => {...routeIds, if (routeId.isNotEmpty) routeId};

  String get initials {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return (parts[0][0] + parts[1][0]).toUpperCase();
  }

  @override
  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'username': username,
        'passwordHash': passwordHash,
        'role': role.name,
        'phone': phone,
        'routeId': routeId,
        'vanName': vanName,
        'active': active,
        'permissions': permissions.toList(),
        'customPermissions': customPermissions,
        'commissionSalePct': commissionSalePct,
        'commissionRecoveryPct': commissionRecoveryPct,
        'monthlyTarget': monthlyTarget,
        'maxRateDiscountPct': maxRateDiscountPct,
        'maxRateIncreasePct': maxRateIncreasePct,
        'routeIds': routeIds,
        'productIds': productIds,
        'creditLimit': creditLimit,
        'createdAt': createdAt.toIso8601String(),
      };

  factory AppUser.fromMap(Map<String, dynamic> m) => AppUser(
        id: toS(m['id']),
        name: toS(m['name']),
        username: toS(m['username']),
        passwordHash: toS(m['passwordHash']),
        role: roleFromString(toS(m['role'])),
        phone: toS(m['phone']),
        routeId: toS(m['routeId']),
        vanName: toS(m['vanName']),
        active: m['active'] != false,
        permissions: toSList(m['permissions']).toSet(),
        customPermissions: m['customPermissions'] == true,
        commissionSalePct: toD(m['commissionSalePct']),
        commissionRecoveryPct: toD(m['commissionRecoveryPct']),
        monthlyTarget: toD(m['monthlyTarget']),
        maxRateDiscountPct: toD(m['maxRateDiscountPct']),
        maxRateIncreasePct: toD(m['maxRateIncreasePct']),
        // older records had a single routeId
        routeIds: toSList(m['routeIds']).isNotEmpty
            ? toSList(m['routeIds'])
            : (toS(m['routeId']).isEmpty ? <String>[] : [toS(m['routeId'])]),
        productIds: toSList(m['productIds']),
        creditLimit: toD(m['creditLimit']),
        createdAt: toDt(m['createdAt']),
      );
}
