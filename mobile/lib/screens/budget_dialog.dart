import 'recurrence.dart';

import 'dart:typed_data';

import '../local_receipts/photo_input.dart';
import '../local_receipts/phone_receipts.dart';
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
    this.userId,
  });
  final ApiService api;
  final Profile profile;
  final bool bill, income;
  final Json? payment;
  final int? userId;

  @override
  State<BudgetDialog> createState() => _BudgetDialogState();
}

class _BudgetDialogState extends State<BudgetDialog> {
  final form = GlobalKey<FormState>();
  String name = '', amount = '', frequency = 'ONCE';
  DateTime day = todayMY();
  bool saving = false, exceptional = false;
  String? error;
  Uint8List? photo;
  bool picking = false;
  final requestId = newRequest();
  PhoneReceipts? storage;
  PhotoRecord? staged;
  Uint8List? stagedBytes;
  Json? submitted;
  int? committed;
  bool localFailure = false;

  Future<void> withoutPhoto() async {
    if (saving || picking) return;
    if (staged != null) {
      try {
        await storage!.remove(staged!);
      } catch (_) {
        if (mounted) {
          setState(() => error = tr('Could not remove the local copy.'));
        }
        return;
      }
    }
    if (!mounted) return;
    if (committed != null) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      photo = null;
      staged = null;
      localFailure = false;
      error = null;
    });
    await save();
  }

  String? billCategory;
  String merchant = '';
  final repeat = RepeatPlan();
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
    if (saving || picking || !form.currentState!.validate()) return;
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
      final fields =
          submitted ??
          <String, dynamic>{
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
                if (widget.userId != null) 'request_id': requestId,
                if (merchant.isNotEmpty) 'merchant': merchant.trim(),
                if (billCategoryName(name) && repeat.frequency != 'ONCE')
                  'recurring': repeat.fields(merchant),
                'category': name,
                if (exceptional && !billCategoryName(name))
                  'is_exceptional': true,
                if ((display.values['payment'] ?? '') != '')
                  'payment_method': display.values['payment'],
                'expense_date': iso(day),
              },
            },
          };
      if (photo == null && staged != null) {
        await storage!.remove(staged!);
        staged = null;
        stagedBytes = null;
      }
      if (photo != null && path == 'expenses') {
        storage ??= await PhoneReceipts.open(widget.api.base, widget.userId!);
        if (staged == null || stagedBytes != photo || submitted == null) {
          staged = await storage!.put(
            {
              'request_id': requestId,
              'expense_id': null,
              'date': fields['expense_date'],
              'category': fields['category'],
              'merchant': fields['merchant'],
              'amount': fields['amount'],
            },
            photo!,
            id: staged?.id,
          );
          stagedBytes = photo;
        }
      }
      if (!mounted) return;
      if (committed == null) {
        if (path == 'expenses') submitted = fields;
        final response = await widget.api.budget(path, fields);
        if (staged != null) {
          committed = response['expense_id'] as int?;
          if (committed == null) {
            throw const ReceiptError('Check expense history before retrying.');
          }
        }
      }
      if (staged != null && committed != null) {
        await storage!.put(
          {...staged!.fields, 'expense_id': committed},
          photo!,
          id: staged?.id,
        );
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiError catch (e) {
      if (e.status == 422) submitted = null;
      if (mounted) {
        setState(() {
          saving = false;
          error = e.message;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        saving = false;
        localFailure = photo != null;
        error = committed != null
            ? tr('Expense saved. Retry linking the local receipt.')
            : tr(
                e is ReceiptError
                    ? e.message
                    : 'Save failed. Check phone storage and retry.',
              );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final payment = widget.payment;
    final bill = widget.bill;
    return PopScope(
      canPop: !saving && !picking && committed == null,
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
                else if (submitted != null) ...[
                  Text(
                    tr('Retry the same expense without creating a duplicate.'),
                  ),
                  Text(
                    "${submitted!['category']} · RM ${submitted!['amount']}",
                  ),
                ] else ...[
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
                  if (!bill && !widget.income && billCategoryName(name))
                    RepeatFields(repeat, merchant, disabled: saving),
                  if (!bill &&
                      !widget.income &&
                      widget.profile.modern &&
                      !billCategoryName(name))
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
                  if (!bill &&
                      !widget.income &&
                      widget.userId != null &&
                      supportsPhotos)
                    PhotoInput(
                      value: photo,
                      disabled: saving,
                      onBusy: (v) => setState(() => picking = v),
                      onChanged: (v) => setState(() {
                        photo = v;
                        error = null;
                        localFailure = false;
                      }),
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
            onPressed: saving || picking
                ? null
                : () => Navigator.pop(context, committed != null),
            child: Text(tr(committed != null ? 'Finish later' : 'Cancel')),
          ),
          if (localFailure && photo != null)
            TextButton(
              onPressed: saving || picking ? null : withoutPhoto,
              child: Text(
                tr(
                  committed == null
                      ? 'Save without receipt'
                      : 'Remove local receipt',
                ),
              ),
            ),
          FilledButton(
            onPressed: saving || picking ? null : save,
            child: saving
                ? const Orbit(label: 'Saving')
                : Text(
                    payment != null
                        ? 'Mark paid'
                        : tr(
                            submitted != null || localFailure
                                ? 'Retry'
                                : 'Save',
                          ),
                  ),
          ),
        ],
      ),
    );
  }
}
