import 'language.dart';

import 'package:local_auth/local_auth.dart';
import 'package:material_ui/material_ui.dart';

import 'preferences.dart';
import 'glass.dart';

Future<bool> verifyDevice() async {
  try {
    return await LocalAuthentication().authenticate(
      localizedReason: tr('Unlock DuitSense'),
      persistAcrossBackgrounding: true,
    );
  } catch (_) {
    return false;
  }
}

class DeviceLock extends StatefulWidget {
  const DeviceLock({required this.child, super.key});
  final Widget child;
  @override
  State<DeviceLock> createState() => _DeviceLockState();
}

class _DeviceLockState extends State<DeviceLock> with WidgetsBindingObserver {
  bool locked = false, busy = false;
  DateTime? away;
  String? account;
  int get minutes => display.values['lock'] ?? -1;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    display.addListener(sync);
    account = display.key;
    locked = minutes >= 0;
  }

  void sync() {
    if (account != display.key || minutes < 0) {
      account = display.key;
      away = null;
      setState(() => locked = minutes >= 0);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    display.removeListener(sync);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (minutes < 0 || busy) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      setState(() => away ??= DateTime.now());
    } else if (state == AppLifecycleState.resumed && away != null) {
      setState(() {
        locked =
            locked || DateTime.now().difference(away!).inMinutes >= minutes;
        away = null;
      });
    }
  }

  Future<void> unlock() async {
    if (busy) return;
    setState(() => busy = true);
    final ok = await verifyDevice();
    if (mounted) {
      setState(() {
        busy = false;
        locked = !ok;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final hide = locked || away != null;
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: hide,
          child: ExcludeFocus(excluding: hide, child: widget.child),
        ),
        if (hide)
          Material(
            child: Aurora(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.lock_outline, size: 44),
                      const SizedBox(height: 20),
                      FilledButton(
                        onPressed: busy ? null : unlock,
                        child: Text(tr('Unlock DuitSense')),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        tr('Use biometrics or your device passcode.'),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
