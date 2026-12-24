import '../preferences.dart';
import '../language.dart';
import '../brand.dart';

import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../glass.dart';

import '../profiling/api_service.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.onLogin,
    required this.onDemo,
    this.notice,
  });
  final Future<void> Function(String?, String, String) onLogin;
  final VoidCallback onDemo;
  final String? notice;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();

  bool _isRegister = false;
  bool _hidePassword = true;
  bool _loading = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  String? _validateEmail(String? v) {
    final value = v?.trim() ?? '';
    if (value.isEmpty) return tr('Enter your email');
    final ok = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(value);
    return ok ? null : 'Enter a valid email address';
  }

  String? _validatePassword(String? v) {
    if (v == null || v.isEmpty) return tr('Enter your password');
    if (utf8.encode(v).length > 72) return tr('Use at most 72 UTF-8 bytes');
    if (_isRegister && v.runes.length < 8) {
      return tr('Use at least 8 characters');
    }
    return null;
  }

  Future<void> _submit() async {
    if (_loading || !_formKey.currentState!.validate()) return;
    setState(() => _loading = true);

    try {
      await widget.onLogin(
        _isRegister ? _nameCtrl.text.trim() : null,
        _emailCtrl.text.trim(),
        _passwordCtrl.text,
      );
    } on ApiError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tr(e.message))));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;

    return Scaffold(
      body: Aurora(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(14),
              child: GlassPanel(
                padding: const EdgeInsets.all(16),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: 420),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(
                            color: const Color(0xff101936),
                            borderRadius: BorderRadius.circular(26),
                          ),
                          child: CustomPaint(
                            painter: const BrandWaves(),
                            child: Padding(
                              padding: EdgeInsets.all(20),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    alignment: WrapAlignment.spaceBetween,
                                    children: [
                                      const Brand(size: 54),
                                      TextButton(
                                        style: TextButton.styleFrom(
                                          foregroundColor: const Color(
                                            0xff42f0c1,
                                          ),
                                        ),
                                        onPressed: _loading
                                            ? null
                                            : () {
                                                display.change(
                                                  context,
                                                  'language',
                                                  display.values['language'] ==
                                                          'ms'
                                                      ? 'en'
                                                      : 'ms',
                                                );
                                                setState(() {});
                                              },
                                        child: Text(
                                          display.values['language'] == 'ms'
                                              ? 'English'
                                              : 'Bahasa Melayu',
                                        ),
                                      ),
                                    ],
                                  ),
                                  SizedBox(height: 12),
                                  Text(
                                    'DuitSense',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 32,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -1.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        Text(
                          _isRegister
                              ? tr(
                                  'Create an account to plan your money until payday.',
                                )
                              : tr(
                                  'Welcome back. Log in to see today\'s safe limit.',
                                ),
                          style: text.bodyMedium,
                        ),
                        if (widget.notice != null)
                          Text(
                            tr(widget.notice!),
                            style: TextStyle(color: colors.error),
                          ),
                        const SizedBox(height: 28),
                        if (_isRegister) ...[
                          TextFormField(
                            controller: _nameCtrl,
                            maxLength: 100,
                            textInputAction: TextInputAction.next,
                            decoration: InputDecoration(labelText: tr('Name')),
                            validator: (v) => (v == null || v.trim().isEmpty)
                                ? tr('Enter your name')
                                : null,
                          ),
                          const SizedBox(height: 16),
                        ],
                        TextFormField(
                          controller: _emailCtrl,
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: TextInputAction.next,
                          decoration: InputDecoration(labelText: tr('Email')),
                          validator: _validateEmail,
                        ),
                        const SizedBox(height: 16),
                        TextFormField(
                          controller: _passwordCtrl,
                          obscureText: _hidePassword,
                          textInputAction: TextInputAction.done,
                          onFieldSubmitted: (_) => _submit(),
                          decoration: InputDecoration(
                            labelText: tr('Password'),
                            suffixIcon: IconButton(
                              tooltip: _hidePassword
                                  ? tr('Show password')
                                  : tr('Hide password'),
                              icon: Icon(
                                _hidePassword
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                              onPressed: () => setState(
                                () => _hidePassword = !_hidePassword,
                              ),
                            ),
                          ),
                          validator: _validatePassword,
                        ),
                        const SizedBox(height: 24),
                        FilledButton(
                          onPressed: _loading ? null : _submit,
                          child: _loading
                              ? const Orbit(label: 'Authenticating')
                              : Text(
                                  tr(_isRegister ? 'Create account' : 'Log in'),
                                ),
                        ),
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: _loading
                              ? null
                              : () =>
                                    setState(() => _isRegister = !_isRegister),
                          child: Text(
                            _isRegister
                                ? tr('Already have an account? Log in')
                                : tr('No account? Register'),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: _loading ? null : widget.onDemo,
                          icon: const Icon(Icons.visibility_outlined),
                          label: Text(tr('Explore a read-only demo')),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
