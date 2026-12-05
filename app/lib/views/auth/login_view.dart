import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/app_config.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/sync_controller.dart';
import '../widgets/common.dart';

class LoginView extends StatefulWidget {
  const LoginView({super.key});

  @override
  State<LoginView> createState() => _LoginViewState();
}

class _LoginViewState extends State<LoginView> {
  final _user = TextEditingController();
  final _pass = TextEditingController();
  bool _hide = true;
  bool _busy = false;
  bool? _field; // null = choose login type, true = Booker login, false = Admin login
  static const _modeKey = 'loginMode';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _boot());
    SharedPreferences.getInstance().then((p) {
      final m = p.getString(_modeKey);
      if (mounted && m != null) setState(() => _field = m == 'booker');
    });
  }

  void _choose(bool? field) {
    setState(() => _field = field);
    SharedPreferences.getInstance().then((p) {
      if (field == null) {
        p.remove(_modeKey);
      } else {
        p.setString(_modeKey, field ? 'booker' : 'admin');
      }
    });
  }

  void _boot() {
    if (!mounted) return;
    final sync = context.read<SyncController>();
    if (!sync.configured) return;
    context.read<AuthController>().bootstrap(sync.syncNow);
  }

  Future<void> _login() async {
    if (_user.text.trim().isEmpty || _pass.text.isEmpty) {
      showSnack(context, 'Enter username and password', error: true);
      return;
    }
    setState(() => _busy = true);
    final auth = context.read<AuthController>();
    final sync = context.read<SyncController>();
    var err = await auth.login(_user.text, _pass.text, field: _field);
    // New user or changed password on another phone → fetch latest users from server and try again.
    if ((err == 'User not found' || err == 'Wrong password') && sync.configured) {
      if (await sync.syncNow()) err = await auth.login(_user.text, _pass.text, field: _field);
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) showSnack(context, err, error: true);
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    final h = MediaQuery.of(context).size.height;
    return Scaffold(
      backgroundColor: AppColors.navy,
      body: Stack(children: [
        // decorative circles
        Positioned(
          top: -80,
          right: -60,
          child: _circle(220, AppColors.blue.withValues(alpha: 0.25)),
        ),
        Positioned(
          top: h * 0.18,
          left: -70,
          child: _circle(160, Colors.white.withValues(alpha: 0.06)),
        ),
        SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(height: h * 0.08),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(22)),
                child: const Icon(Icons.local_shipping_rounded, color: Colors.white, size: 40),
              ).animate().scale(duration: 500.ms, curve: Curves.easeOutBack),
              const SizedBox(height: 22),
              const Text('Welcome back',
                      style: TextStyle(color: Colors.white70, fontSize: 16))
                  .animate()
                  .fadeIn(delay: 100.ms),
              const Text(AppConfig.appName,
                      style: TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w700, height: 1.2))
                  .animate()
                  .fadeIn(delay: 180.ms)
                  .slideX(begin: -0.05),
              SizedBox(height: h * 0.05),
              Container(
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(
                  color: Theme.of(context).cardTheme.color,
                  borderRadius: BorderRadius.circular(26),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.2), blurRadius: 30, offset: const Offset(0, 14))],
                ),
                child: _field == null ? _chooser() : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    IconButton(
                      tooltip: 'Change login type',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.arrow_back_rounded),
                      onPressed: () => _choose(null),
                    ),
                    const SizedBox(width: 4),
                    Icon(_field! ? Icons.delivery_dining_rounded : Icons.admin_panel_settings_rounded,
                        color: _field! ? AppColors.teal : AppColors.navy),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(_field! ? 'Booker login' : 'Admin login',
                          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                    ),
                  ]),
                  const SizedBox(height: 4),
                  Text(_field! ? 'Booker / salesman – use the username given by your admin' : 'Owner, manager, accounts, cashier, store',
                      style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _user,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(labelText: 'Username', prefixIcon: Icon(Icons.person_outline_rounded)),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _pass,
                    obscureText: _hide,
                    onSubmitted: (_) => _login(),
                    decoration: InputDecoration(
                      labelText: 'Password',
                      prefixIcon: const Icon(Icons.lock_outline_rounded),
                      suffixIcon: IconButton(
                        icon: Icon(_hide ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                        onPressed: () => setState(() => _hide = !_hide),
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),
                  FilledButton(
                    onPressed: _busy ? null : _login,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 250),
                      child: _busy
                          ? const SizedBox(
                              width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                          : const Text('Login'),
                    ),
                  ),
                  if (auth.booting) ...[
                    const SizedBox(height: 14),
                    const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                      SizedBox(width: 10),
                      Text('Setting up this phone…', style: TextStyle(fontSize: 12)),
                    ]),
                  ] else if (!auth.hasUsers && auth.bootMessage.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.red.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(children: [
                        Expanded(child: Text(auth.bootMessage, style: const TextStyle(fontSize: 12))),
                        TextButton(onPressed: _boot, child: const Text('Retry')),
                      ]),
                    ),
                  ],
                  if (auth.isFreshInstall) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.amber.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text(
                        'First time? Login with  admin / 1234  and change the password from Settings.',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ]),
              ).animate().fadeIn(delay: 250.ms, duration: 400.ms).slideY(begin: 0.12, curve: Curves.easeOutCubic),
              const SizedBox(height: 26),
              const Center(child: Text(AppConfig.poweredBy, style: TextStyle(color: Colors.white54, fontSize: 12))),
              const SizedBox(height: 20),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _chooser() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Sign in as', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        const SizedBox(height: 16),
        _typeCard(
          icon: Icons.admin_panel_settings_rounded,
          title: 'Admin login',
          sub: 'Owner, manager, accounts, cashier, store',
          color: AppColors.navy,
          onTap: () => _choose(false),
        ),
        const SizedBox(height: 12),
        _typeCard(
          icon: Icons.delivery_dining_rounded,
          title: 'Booker login',
          sub: 'Order booker / salesman',
          color: AppColors.teal,
          onTap: () => _choose(true),
        ),
        if (context.watch<AuthController>().isFreshInstall) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: AppColors.amber.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
            child: const Text('First time? Choose Admin login and use  admin / 1234', style: TextStyle(fontSize: 12)),
          ),
        ],
      ]);

  Widget _typeCard({
    required IconData icon,
    required String title,
    required String sub,
    required Color color,
    required VoidCallback onTap,
  }) =>
      Material(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(14)),
                child: Icon(icon, color: Colors.white, size: 28),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: color)),
                  const SizedBox(height: 2),
                  Text(sub, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                ]),
              ),
              Icon(Icons.chevron_right_rounded, color: color),
            ]),
          ),
        ),
      );

  Widget _circle(double s, Color c) => Container(width: s, height: s, decoration: BoxDecoration(color: c, shape: BoxShape.circle));
}
