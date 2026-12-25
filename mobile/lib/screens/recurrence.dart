import 'package:material_ui/material_ui.dart';

import '../language.dart';
import '../profiling/api_service.dart';
import '../profiling/profile.dart';

bool billCategoryName(String category) =>
    const {
      'bills and utilities',
      'bills',
      'utilities',
      'subscription',
      'subscriptions',
    }.contains(
      category
          .toLowerCase()
          .replaceAll('&', ' and ')
          .trim()
          .replaceAll(RegExp(r'\s+'), ' '),
    );

class RepeatPlan {
  String frequency = 'MONTHLY';
  String name = '';
  Json? fields(String fallback) => frequency == 'ONCE'
      ? null
      : {
          'name': name.trim().isEmpty ? fallback.trim() : name.trim(),
          'frequency': frequency,
        };
}

class RepeatFields extends StatefulWidget {
  final RepeatPlan plan;
  final String merchant;
  final bool disabled, linking;
  const RepeatFields(
    this.plan,
    this.merchant, {
    super.key,
    this.disabled = false,
    this.linking = false,
  });
  @override
  State<RepeatFields> createState() => _RepeatFieldsState();
}

class _RepeatFieldsState extends State<RepeatFields> {
  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr('Recurring bill'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        DropdownButton<String>(
          isExpanded: true,
          value: plan.frequency,
          items: [
            for (final f in [
              'MONTHLY',
              'WEEKLY',
              'YEARLY',
              if (!widget.linking) 'ONCE',
            ])
              DropdownMenuItem(
                value: f,
                child: Text(tr(f == 'ONCE' ? 'One-off only' : f)),
              ),
          ],
          onChanged: widget.disabled
              ? null
              : (v) => setState(() => plan.frequency = v!),
        ),
        if (plan.frequency != 'ONCE') ...[
          TextFormField(
            initialValue: plan.name,
            enabled: !widget.disabled,
            maxLength: 100,
            decoration: InputDecoration(
              labelText: widget.merchant.trim().isEmpty
                  ? tr('Bill name')
                  : "${tr('Bill name')} (${widget.merchant})",
              hintText: widget.merchant.trim().isEmpty
                  ? 'TNB / Spotify'
                  : widget.merchant,
            ),
            onChanged: (v) => plan.name = v,
            validator: (_) => plan.fields(widget.merchant)?['name'] == ''
                ? tr('Enter a bill name')
                : null,
          ),
          Text(
            tr(
              'This payment counts once. The next bill uses this amount. Match the existing bill name to update it.',
            ),
          ),
        ],
      ],
    );
  }
}

Future<void> linkBill(
  BuildContext context,
  ApiService api,
  Profile profile,
  Json expense,
  VoidCallback? refresh,
) async {
  final plan = RepeatPlan();
  final form = GlobalKey<FormState>();
  bool saving = false;
  String? error;
  final merchant = expense['merchant'] as String? ?? '';
  final saved = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, change) => PopScope(
        canPop: !saving,
        child: AlertDialog(
          title: Text(tr('Track as recurring')),
          content: SingleChildScrollView(
            child: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    "${expense['date']}  ${rm(expense['amount_cents'])}  $merchant",
                  ),
                  RepeatFields(plan, merchant, disabled: saving, linking: true),
                  if (error != null) Text(tr(error!)),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: Text(tr('Cancel')),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      if (!form.currentState!.validate()) return;
                      change(() => saving = true);
                      try {
                        await api.budget(
                          "expenses/${expense['expense_id']}/track",
                          {
                            'cycle_id': profile.cycle['cycle_id'],
                            'recurring': plan.fields(merchant),
                          },
                        );
                        if (ctx.mounted) Navigator.pop(ctx, true);
                      } on ApiError catch (e) {
                        if (ctx.mounted) {
                          change(() {
                            saving = false;
                            error = e.message;
                          });
                        }
                      }
                    },
              child: Text(tr('Track bill')),
            ),
          ],
        ),
      ),
    ),
  );
  if (saved == true && context.mounted) refresh?.call();
}
