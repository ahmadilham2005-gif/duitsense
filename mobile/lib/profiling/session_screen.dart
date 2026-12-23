import '../brand.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../screens/dashboard_screen.dart';
import '../screens/login_screen.dart';
import '../push_service.dart';
import '../screens/profile_setup_screen.dart';
import 'api_service.dart';
import 'profile.dart';

enum _Page { loading, login, setup, home, error }

class SessionScreen extends StatefulWidget {
  const SessionScreen({super.key, this.service});
  final ApiService? service;
  @override
  State<SessionScreen> createState() => _SessionScreenState();
}

class _SessionScreenState extends State<SessionScreen> {
  late final api = widget.service ?? ApiService();
  _Page page = _Page.loading;
  Profile? profile;
  String name = '';
  String? notice;
  bool demo = false;
  final push = PushService();
  int? userId;
  int alertOpens = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    push.dispose();
    if (widget.service == null) api.close();
    super.dispose();
  }

  void show(_Page value, [String? message]) {
    if (!mounted) return;
    setState(() {
      page = value;
      notice = message;
    });
  }

  Future<void> _load() async {
    show(_Page.loading);
    profile = null;
    alertOpens = 0;
    try {
      if (!await api.restore()) return show(_Page.login);
      final me = await api.me();
      if (!mounted) return;
      userId = me['user_id'] as int?;
      name = me['display_name'] as String? ?? 'there';
      try {
        profile = Profile.fromJson(await api.insights());
        show(_Page.home);
        final uid = userId;
        if (mounted && uid != null) {
          void openAlerts() {
            if (mounted && userId == uid) setState(() => alertOpens++);
          }

          unawaited(
            push.registerForUser(api, uid, openAlerts, () {
              if (!mounted || userId != uid || page != _Page.home) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: const Text('New DuitSense alert'),
                  action: SnackBarAction(label: 'View', onPressed: openAlerts),
                ),
              );
            }),
          );
        }
      } on ApiError catch (e) {
        if (e.status != 404 && e.status != 409) rethrow;
        // Distinguish a missing endpoint from a missing cycle.
        final cycle = await api.activeCycle();
        if (cycle != null &&
            DateTime.parse(cycle['next_payday']).isAfter(todayMY())) {
          rethrow;
        }
        show(_Page.setup);
      }
    } on ApiError catch (e) {
      if (e.status == 401) return _logout(e.message);
      show(_Page.error, e.message);
    } catch (_) {
      show(
        _Page.error,
        'Could not open your profile. Check your app and server versions.',
      );
    }
  }

  Future<void> _logout([String? message]) async {
    if (mounted) ScaffoldMessenger.of(context).clearSnackBars();
    show(_Page.loading);
    profile = null;
    name = '';
    try {
      userId = null;
      alertOpens = 0;
      if (!demo) {
        try {
          await push.stop(api);
        } finally {
          await api.logout();
        }
      }
      demo = false;
      show(_Page.login, message);
    } catch (_) {
      show(
        _Page.error,
        'Could not clear the saved session. Try signing out again.',
      );
    }
  }

  Future<void> _edit({required bool create}) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ProfileSetupScreen(
          cycle: create ? null : profile!.cycle,
          onSave: (data) async {
            await api.saveCycle(
              data,
              id: create ? null : profile!.cycle['cycle_id'],
            );
          },
          onExpired: () => Navigator.of(context).pop(false),
        ),
      ),
    );
    if (!mounted) return;
    if (saved == true) await _load();
    if (saved == false) await _logout('Please sign in again.');
  }

  @override
  Widget build(BuildContext context) => switch (page) {
    _Page.loading => const Scaffold(
      body: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Brand(size: 88),
              SizedBox(height: 24),
              CircularProgressIndicator(),
            ],
          ),
        ),
      ),
    ),
    _Page.login => LoginScreen(
      notice: notice,
      onLogin: (name, email, password) async {
        await api.authenticate(name, email, password);
        if (mounted) await _load();
      },
      onDemo: () {
        name = 'Alex';
        demo = true;
        profile = sampleProfile();
        show(_Page.home);
      },
    ),
    _Page.setup => ProfileSetupScreen(
      onSave: (data) async {
        await api.saveCycle(data);
        if (mounted) await _load();
      },
      onExpired: () => _logout('Please sign in again.'),
      onLogout: _logout,
    ),
    _Page.home => DashboardScreen(
      api: demo ? null : api,
      data: profile!,
      userId: userId,
      alertOpens: alertOpens,
      name: name,
      onLogout: _logout,
      onRefresh: demo ? null : _load,
      onEdit: demo ? null : () => _edit(create: false),
      onNew: demo ? null : () => _edit(create: true),
    ),
    _Page.error => Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(notice!, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton(onPressed: _load, child: const Text('Retry')),
                TextButton(onPressed: _logout, child: const Text('Sign out')),
              ],
            ),
          ),
        ),
      ),
    ),
  };
}
