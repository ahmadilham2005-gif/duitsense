import '../category_model.dart';
import 'account_tools.dart' show categoryIcons, categoryColours;
import '../language.dart';
import '../preferences.dart';

import 'package:material_ui/material_ui.dart';

import '../glass.dart';

import '../profiling/api_service.dart';
import '../profiling/profile.dart';

class BudgetDialog extends StatefulWidget {
  const BudgetDialog({
    super.key,
    required this.api,
    required this.profile,
    required this.bill,
    this.income = false,
    this.payment,
  });
  final ApiService api;
  final Profile profile;
  final bool bill, income;
  final Json? payment;

  @override
  State<BudgetDialog> createState() => _BudgetDialogState();
}

class _BudgetDialogState extends State<BudgetDialog> {
  final form = GlobalKey<FormState>();
  String name = '', amount = '', frequency = 'ONCE';
  DateTime day = todayMY();
  bool saving = false, exceptional = false;
  String? error;

  String? billCategory;
  String merchant = '';
  final categoryInput = TextEditingController();
  @override
  void dispose() {
    categoryInput.dispose();
    super.dispose();
  }

  Future<void> chooseCategory() async {
    try {
      final result = await widget.api.settings('categories');
      if (!mounted) return;
      final items = (result['items'] as List).cast<Json>().where(
        (item) => item['archived'] == false,
      );
      final selection = await showModalBottomSheet<String>(
        context: context,
        builder: (ctx) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              if (items.isEmpty)
                ListTile(title: Text(tr('Type a category to create it.'))),
              for (final item in items)
                ListTile(
                  leading: Icon(
                    categoryIcons[item['icon']],
                    color: categoryColours[item['colour']],
                  ),
                  title: Text(item['name']),
                  onTap: () => Navigator.pop(ctx, item['name']),
                ),
            ],
          ),
        ),
      );
      if (mounted && selection != null) {
        setState(() => categoryInput.text = name = selection);
      }
    } on ApiError catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  Future<void> save() async {
    if (saving || !form.currentState!.validate()) return;
    setState(() {
      saving = true;
      error = null;
    });
    final payment = widget.payment;
    final path = payment != null
        ? "bills/${payment['bill_id']}/pay"
        : widget.bill
        ? 'bills'
        : widget.income
        ? 'income'
        : 'expenses';
    try {
      await widget.api.budget(path, {
        'cycle_id': widget.profile.cycle['cycle_id'],
        if (payment != null)
          'due_date': payment['due_date']
        else ...{
          'amount': amount,
          if (widget.income) ...{
            'payer': name,
            'received_on': iso(day),
          } else if (widget.bill) ...{
            'category': billCategory ?? suggestCategory(name) ?? 'Bills',
            'name': name,
            'due_date': iso(day),
            'frequency': frequency,
          } else ...{
            'category': name,
            if (exceptional) 'is_exceptional': true,
            if ((display.values['payment'] ?? '') != '')
              'payment_method': display.values['payment'],
            'expense_date': iso(day),
          },
        },
      });
      if (mounted) Navigator.pop(context, true);
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          saving = false;
          error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final payment = widget.payment;
    final bill = widget.bill;
    return PopScope(
      canPop: !saving,
      child: AlertDialog(
        icon: Icon(
          bill ? Icons.calendar_month_outlined : Icons.receipt_long_outlined,
        ),
        title: Text(
          payment != null
              ? tr('Record payment?')
              : bill
              ? tr('Add bill')
              : widget.income
              ? tr('Add income')
              : tr('Add expense'),
        ),
        content: SingleChildScrollView(
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (payment != null)
                  Text(
                    tr(
                      "${payment['name']} · ${rm(payment['amount_cents'])}\nDue ${payment['due_date']}\nThis records a payment you already made.",
                    ),
                  )
                else ...[
                  if (widget.income)
                    Text(
                      tr('Only add money received after your opening balance.'),
                    ),
                  if (!widget.income && !bill) ...[
                    TextFormField(
                      enabled: !saving,
                      decoration: InputDecoration(
                        labelText: tr('Merchant (optional)'),
                      ),
                      onChanged: (value) => setState(() => merchant = value),
                    ),
                    if (suggestCategory(merchant) case final String label)
                      ActionChip(
                        label: Text('Use $label'),
                        onPressed: saving
                            ? null
                            : () => setState(
                                () => categoryInput.text = name = label,
                              ),
                      ),
                  ],
                  TextFormField(
                    enabled: !saving,
                    controller: categoryInput,
                    maxLength: bill ? 100 : 50,
                    decoration: InputDecoration(
                      suffixIcon: bill || widget.income
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.expand_more),
                              tooltip: tr('Category'),
                              onPressed: saving ? null : chooseCategory,
                            ),
                      labelText: widget.income
                          ? tr('Income source')
                          : bill
                          ? tr('Bill name')
                          : tr('Category'),
                      hintText: widget.income
                          ? 'Salary'
                          : bill
                          ? 'Rent'
                          : 'Food',
                    ),
                    onChanged: (v) => setState(() => name = v.trim()),
                    validator: (_) => name.isEmpty ? tr('Enter a name') : null,
                  ),
                  TextFormField(
                    enabled: !saving,
                    decoration: InputDecoration(labelText: tr('Amount (RM)')),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (v) => amount = v.trim(),
                    validator: (_) =>
                        RegExp(r'^\d{1,8}(\.\d{1,2})?$').hasMatch(amount) &&
                            double.parse(amount) > 0
                        ? null
                        : 'Enter a positive RM amount',
                  ),
                  if (!bill && !widget.income && widget.profile.modern)
                    CheckboxListTile(
                      value: exceptional,
                      title: Text(tr('One-off expense')),
                      subtitle: Text(
                        tr('Count in totals, exclude from routine'),
                      ),
                      onChanged: saving
                          ? null
                          : (v) => setState(() => exceptional = v ?? false),
                    ),
                  if (bill)
                    DropdownButton<String>(
                      isExpanded: true,
                      value: billCategory ?? suggestCategory(name) ?? 'Bills',
                      items: [
                        for (final label in {'Bills', ...learnedCategories})
                          DropdownMenuItem(value: label, child: Text(label)),
                      ],
                      onChanged: saving
                          ? null
                          : (v) => setState(() => billCategory = v),
                    ),
                  TextButton(
                    onPressed: saving
                        ? null
                        : () async {
                            final selected = await showDatePicker(
                              context: context,
                              initialDate: day,
                              firstDate: bill
                                  ? todayMY()
                                  : DateTime.parse(
                                      widget.profile.cycle['start_date'],
                                    ),
                              lastDate: bill
                                  ? widget.profile.payday.subtract(
                                      const Duration(days: 1),
                                    )
                                  : todayMY(),
                            );
                            if (mounted && selected != null) {
                              setState(() => day = selected);
                            }
                          },
                    child: Text(
                      tr(
                        "${bill
                            ? 'Due'
                            : widget.income
                            ? 'Received'
                            : 'Spent'} · ${formatDate(day)}",
                      ),
                    ),
                  ),
                  if (bill)
                    DropdownButton<String>(
                      value: frequency,
                      isExpanded: true,
                      items: [
                        for (final f in ['ONCE', 'WEEKLY', 'MONTHLY', 'YEARLY'])
                          DropdownMenuItem(value: f, child: Text(tr(f))),
                      ],
                      onChanged: saving
                          ? null
                          : (v) => setState(() => frequency = v!),
                    ),
                ],
                if (error != null)
                  Text(
                    tr(error!),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(context),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: saving ? null : save,
            child: saving
                ? const Orbit(label: 'Saving')
                : Text(payment != null ? 'Mark paid' : tr('Save')),
          ),
        ],
      ),
    );
  }
}
