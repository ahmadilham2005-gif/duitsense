import 'package:material_ui/material_ui.dart';

import '../profiling/api_service.dart';
import '../profiling/profile.dart';

class BudgetDialog extends StatefulWidget {
  const BudgetDialog({
    super.key,
    required this.api,
    required this.profile,
    required this.bill,
    this.payment,
  });
  final ApiService api;
  final Profile profile;
  final bool bill;
  final Json? payment;

  @override
  State<BudgetDialog> createState() => _BudgetDialogState();
}

class _BudgetDialogState extends State<BudgetDialog> {
  final form = GlobalKey<FormState>();
  String name = '', amount = '', frequency = 'ONCE';
  DateTime day = todayMY();
  bool saving = false;
  String? error;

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
        : 'expenses';
    try {
      await widget.api.budget(path, {
        'cycle_id': widget.profile.cycle['cycle_id'],
        if (payment != null)
          'due_date': payment['due_date']
        else ...{
          'amount': amount,
          if (widget.bill) ...{
            'name': name,
            'due_date': iso(day),
            'frequency': frequency,
          } else ...{
            'category': name,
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
              ? 'Record payment?'
              : bill
              ? 'Add bill'
              : 'Add expense',
        ),
        content: SingleChildScrollView(
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (payment != null)
                  Text(
                    "${payment['name']} · ${rm(payment['amount_cents'])}\nDue ${payment['due_date']}\nThis records a payment you already made.",
                  )
                else ...[
                  TextFormField(
                    enabled: !saving,
                    maxLength: bill ? 100 : 50,
                    decoration: InputDecoration(
                      labelText: bill ? 'Bill name' : 'Category',
                      hintText: bill ? 'Rent' : 'Food',
                    ),
                    onChanged: (v) => name = v.trim(),
                    validator: (_) => name.isEmpty ? 'Enter a name' : null,
                  ),
                  TextFormField(
                    enabled: !saving,
                    decoration: const InputDecoration(labelText: 'Amount (RM)'),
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
                      "${bill ? 'Due' : 'Spent'} · ${formatDate(day)}",
                    ),
                  ),
                  if (bill)
                    DropdownButton<String>(
                      value: frequency,
                      isExpanded: true,
                      items: [
                        for (final f in ['ONCE', 'WEEKLY', 'MONTHLY', 'YEARLY'])
                          DropdownMenuItem(value: f, child: Text(f)),
                      ],
                      onChanged: saving
                          ? null
                          : (v) => setState(() => frequency = v!),
                    ),
                ],
                if (error != null)
                  Text(
                    error!,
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
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: saving ? null : save,
            child: Text(
              saving
                  ? 'Saving…'
                  : payment != null
                  ? 'Mark paid'
                  : 'Save',
            ),
          ),
        ],
      ),
    );
  }
}
