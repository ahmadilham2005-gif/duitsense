import '../language.dart';

import 'package:material_ui/material_ui.dart';

import '../glass.dart';

import '../profiling/api_service.dart';
import '../profiling/profile.dart';

/// Edits keep the same cycle ID and start date.
class ProfileSetupScreen extends StatefulWidget {
  const ProfileSetupScreen({
    super.key,
    required this.onSave,
    required this.onExpired,
    this.onLogout,
    this.onData,
    this.onReceipts,
    this.cycle,
  });
  final Json? cycle;
  final Future<void> Function(Json) onSave;
  final VoidCallback onExpired;
  final VoidCallback? onLogout, onData, onReceipts;

  @override
  State<ProfileSetupScreen> createState() => _ProfileSetupScreenState();
}

class _ProfileSetupScreenState extends State<ProfileSetupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _incomeCtrl = TextEditingController();
  final _openingCtrl = TextEditingController();
  final _savingsCtrl = TextEditingController(text: '0');
  final _bufferCtrl = TextEditingController(text: '5');
  final _startCtrl = TextEditingController();
  final _paydayCtrl = TextEditingController();

  late DateTime _start;
  DateTime? _nextPayday;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _start = todayMY();
    final cycle = widget.cycle;
    if (cycle != null) {
      _start = DateTime.parse(cycle['start_date']);
      _nextPayday = DateTime.parse(cycle['next_payday']);
      _paydayCtrl.text = formatDate(_nextPayday!);
      _incomeCtrl.text = cycle['income_amount'].toString();
      _openingCtrl.text = cycle['opening_balance'].toString();
      _savingsCtrl.text = cycle['protected_savings'].toString();
      _bufferCtrl.text = cycle['buffer_pct'].toString();
    }
    _startCtrl.text = formatDate(_start);
  }

  @override
  void dispose() {
    _incomeCtrl.dispose();
    _openingCtrl.dispose();
    _savingsCtrl.dispose();
    _bufferCtrl.dispose();
    _startCtrl.dispose();
    _paydayCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate({required bool isStart}) async {
    final today = todayMY();
    final initial = isStart
        ? _start
        : (_nextPayday ?? today.add(const Duration(days: 30)));
    final picked = await showDatePicker(
      context: context,
      initialDate: !isStart && !initial.isAfter(today)
          ? today.add(const Duration(days: 1))
          : initial,
      firstDate: isStart
          ? DateTime(today.year - 10)
          : today.add(const Duration(days: 1)),
      lastDate: isStart ? today : DateTime(initial.year + 10, 12, 31),
    );
    if (!mounted || picked == null) return;
    setState(() {
      if (isStart) {
        _start = picked;
        _startCtrl.text = formatDate(picked);
      } else {
        _nextPayday = picked;
        _paydayCtrl.text = formatDate(picked);
      }
    });
  }

  String? _money(String? v) {
    if (!RegExp(r'^[0-9]{1,8}(?:[.][0-9]{1,2})?$').hasMatch((v ?? '').trim())) {
      return tr('Enter a non-negative RM amount with up to 2 decimals');
    }
    return null;
  }

  String? _savings(String? v) {
    final base = _money(v);
    if (base != null) return base;
    final opening = double.tryParse(_openingCtrl.text.trim());
    if (opening != null && double.parse(v!.trim()) > opening) {
      return tr('Savings cannot be more than your opening balance');
    }
    return null;
  }

  String? _buffer(String? v) {
    if (!RegExp(r'^[0-9]{1,2}$').hasMatch((v ?? '').trim())) {
      return tr('Use a whole number from 0 to 50');
    }
    final value = int.parse(v!.trim());

    if (value < 0 || value > 50) return tr('Use a value from 0 to 50');
    return null;
  }

  String? _payday(String? v) {
    if (_nextPayday == null) return tr('Pick your next payday');
    if (!_nextPayday!.isAfter(todayMY())) {
      return tr('Payday must be after today');
    }
    return null;
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await widget.onSave({
        'income_amount': _incomeCtrl.text.trim(),
        'opening_balance': _openingCtrl.text.trim(),
        'protected_savings': _savingsCtrl.text.trim(),
        'buffer_pct': int.parse(_bufferCtrl.text.trim()),
        'start_date': iso(_start),
        'next_payday': iso(_nextPayday!),
      });
      if (mounted && widget.onLogout == null) Navigator.pop(context, true);
    } on ApiError catch (e) {
      if (!mounted) return;
      if (e.status == 401) return widget.onExpired();
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr(e.message))));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;

    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.cycle == null
                ? tr('Set up your allowance')
                : tr('Edit pay cycle'),
          ),
          actions: [
            if (widget.onReceipts != null)
              IconButton(
                tooltip: tr('Expense history & receipts'),
                onPressed: widget.onReceipts,
                icon: const Icon(Icons.receipt_long_outlined),
              ),
            if (widget.onData != null)
              IconButton(
                tooltip: tr('Data management'),
                onPressed: _saving ? null : widget.onData,
                icon: const Icon(Icons.restore),
              ),
            if (widget.onLogout != null)
              IconButton(
                tooltip: tr('Sign out'),
                onPressed: _saving ? null : widget.onLogout,
                icon: const Icon(Icons.logout),
              ),
          ],
        ),
        body: Aurora(
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(14),
                child: GlassPanel(
                  padding: const EdgeInsets.all(16),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: AbsorbPointer(
                      absorbing: _saving,
                      child: Form(
                        key: _formKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Align(
                              alignment: Alignment.centerLeft,
                              child: CircleAvatar(
                                radius: 24,
                                child: Icon(
                                  Icons.account_balance_wallet_outlined,
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            Text(
                              tr(
                                'Tell us about this pay cycle so we can work out how much you can spend each day.',
                              ),
                              style: text.bodyMedium,
                            ),
                            const SizedBox(height: 24),
                            TextFormField(
                              controller: _incomeCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              textInputAction: TextInputAction.next,
                              decoration: InputDecoration(
                                labelText: tr('Income this cycle'),
                                prefixText: 'RM ',
                              ),
                              validator: _money,
                            ),
                            const SizedBox(height: 16),
                            TextFormField(
                              controller: _openingCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              textInputAction: TextInputAction.next,
                              decoration: InputDecoration(
                                labelText: tr('Opening balance'),
                                helperText: tr(
                                  'Balance at cycle start, including income',
                                ),
                                prefixText: 'RM ',
                              ),
                              validator: _money,
                            ),
                            const SizedBox(height: 16),
                            TextFormField(
                              controller: _startCtrl,
                              readOnly: true,
                              onTap: widget.cycle == null
                                  ? () => _pickDate(isStart: true)
                                  : null,
                              decoration: InputDecoration(
                                labelText: tr('Start date'),
                                suffixIcon: Icon(Icons.calendar_today_outlined),
                              ),
                            ),
                            const SizedBox(height: 16),
                            TextFormField(
                              controller: _paydayCtrl,
                              readOnly: true,
                              onTap: () => _pickDate(isStart: false),
                              decoration: InputDecoration(
                                labelText: tr('Next payday'),
                                suffixIcon: Icon(Icons.calendar_today_outlined),
                              ),
                              validator: _payday,
                            ),
                            const SizedBox(height: 16),
                            TextFormField(
                              controller: _savingsCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              textInputAction: TextInputAction.next,
                              decoration: InputDecoration(
                                labelText: tr('Protected savings'),
                                helperText: tr(
                                  'Set aside and never counted as spendable',
                                ),
                                prefixText: 'RM ',
                              ),
                              validator: _savings,
                            ),
                            const SizedBox(height: 16),
                            TextFormField(
                              controller: _bufferCtrl,
                              keyboardType: TextInputType.number,
                              textInputAction: TextInputAction.done,
                              decoration: InputDecoration(
                                labelText: tr('Safety buffer'),
                                helperText: tr(
                                  'Extra cushion for surprises (0 to 50)',
                                ),
                                suffixText: '%',
                              ),
                              validator: _buffer,
                            ),
                            const SizedBox(height: 28),
                            FilledButton(
                              onPressed: _saving ? null : _save,
                              child: _saving
                                  ? const Orbit(label: 'Saving pay cycle')
                                  : Text(
                                      widget.cycle == null
                                          ? tr('Save and continue')
                                          : tr('Save changes'),
                                    ),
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
        ),
      ),
    );
  }
}
