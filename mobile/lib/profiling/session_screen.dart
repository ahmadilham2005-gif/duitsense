import '../screens/account_tools.dart';
import '../language.dart';
import '../preferences.dart';
import '../glass.dart';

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
  const SessionScreen({super.key, this.service, this.startup});
  final ApiService? service;
  final Future<void>? startup;
  @override
  State<SessionScreen> createState() => _SessionScreenState();
}

class _SessionScreenState extends State<SessionScreen> {
  late final api = widget.service ?? ApiService();
  _Page page = _Page.loading;
  Profile? profile;
  Json account = {};
  String name = '';
  String? notice;
  bool demo = false;
  final push = PushService();
  int? userId;
  int alertOpens = 0;

  @override
  void initState() {
    super.initState();
    _start();
  }

  bool launching = true;
  bool signingOut = false;
  Future<void> _start() async {
    final startup = widget.startup;
    if (startup != null) {
      // Run session restoration during the first logo cycle.
      final intro =
          WidgetsBinding
              .instance
              .platformDispatcher
              .accessibilityFeatures
              .disableAnimations
          ? Future<void>.value()
          : Future<void>.delayed(const Duration(milliseconds: 1150));
      await startup;
      if (!mounted) return;
      unawaited(_load());
      await intro;
      if (mounted) setState(() => launching = false);
    } else {
      launching = false;
      await _load();
    }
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

  int refreshId = 0;
  Future<void> _refresh() async {
    final id = ++refreshId;
    final previous = profile;
    try {
      final next = Profile.fromJson(await api.insights());
      if (mounted &&
          id == refreshId &&
          profile == previous &&
          page == _Page.home) {
        setState(() => profile = next);
      }
    } catch (e) {
      if (!mounted ||
          id != refreshId ||
          profile != previous ||
          page != _Page.home) {
        return;
      }
      if (e is ApiError && e.status == 401) return _logout(e.message);
      if (e is ApiError && e.status == 409) return _load();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Refresh failed. Showing previous figures.')),
          action: SnackBarAction(label: tr('Retry'), onPressed: _refresh),
        ),
      );
    }
  }

  Future<void> _load() async {
    signingOut = false;
    show(_Page.loading);
    profile = null;
    alertOpens = 0;
    try {
      if (!await api.restore()) return show(_Page.login);
      final me = await api.me();
      if (!mounted) return;
      userId = me['user_id'] as int?;
      account = me;
      await display.load(userId);
      if (!mounted) return;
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
                  content: Text(tr('New DuitSense alert')),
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
    signingOut = true;
    show(_Page.loading);
    profile = null;
    name = '';
    try {
      userId = null;
      account = {};
      await display.load(null);
      alertOpens = 0;
      if (!demo) {
        try {
          await push.stop(api);
        } finally {
          if (message == null) {
            try {
              await api.settings('logout', body: {});
            } on ApiError {
              /* Always remove the local token, including offline. */
            }
          }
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
  Widget build(BuildContext context) => launching
      ? const LoadingScreen()
      : switch (page) {
          _Page.loading => LoadingScreen(
            label: signingOut ? 'Signing out' : 'Loading your account',
          ),
          _Page.login => LoginScreen(
            notice: notice,
            onLogin: (name, email, password) async {
              try {
                await api.authenticate(name, email, password);
              } on ApiError catch (e) {
                if (e.status != 428 || !context.mounted) rethrow;
                String value = '';
                final code = await showDialog<String>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: Text(tr('Two-factor sign-in')),
                    content: TextField(
                      autofocus: true,
                      maxLength: 6,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: tr('Authenticator code'),
                      ),
                      onChanged: (v) => value = v,
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: Text(tr('Cancel')),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, value),
                        child: Text(tr('Verify')),
                      ),
                    ],
                  ),
                );
                if (code == null || !mounted) return;
                await api.authenticate(name, email, password, code);
              }
              if (mounted) await _load();
            },
            onDemo: () {
              name = 'Alex';
              demo = true;
              profile = insightsDemo();
              show(_Page.home);
            },
          ),
          _Page.setup => ProfileSetupScreen(
            onData: () async {
              final result = await Navigator.push<String>(
                context,
                MaterialPageRoute(
                  builder: (_) => AccountTools(api, account, 'data'),
                ),
              );
              if (mounted && result == 'refresh') await _load();
            },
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
            account: account,
            userId: userId,
            alertOpens: alertOpens,
            name: name,
            onLogout: _logout,
            onRefresh: demo ? null : _refresh,
            pull: demo ? null : _refresh,
            onAccountRefresh: demo ? null : _load,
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
                      Text(tr(notice!), textAlign: TextAlign.center),
                      const SizedBox(height: 16),
                      FilledButton(onPressed: _load, child: Text(tr('Retry'))),
                      TextButton(
                        onPressed: _logout,
                        child: Text(tr('Sign out')),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        };
}
