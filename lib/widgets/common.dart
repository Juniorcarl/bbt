import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../data/models.dart';
import '../data/spending_store.dart';
import '../theme/app_theme.dart';

/// Which bottom-navigation tab is showing (0 Home, 1 Dashboard, 2 Budget, 3 Profile).
final appTab = ValueNotifier<int>(0);

class BCard extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  final Color? color;
  const BCard({super.key, required this.child, this.padding = const EdgeInsets.all(18), this.color});

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: padding,
        decoration: BoxDecoration(
          color: color ?? Colors.white,
          borderRadius: BorderRadius.circular(22),
          boxShadow: [
            BoxShadow(color: AppColors.primary.withValues(alpha: 0.07), blurRadius: 18, offset: const Offset(0, 6)),
          ],
        ),
        child: child,
      );
}

class TxnTile extends StatelessWidget {
  final Txn t;
  final VoidCallback? onTap;
  const TxnTile(this.t, {super.key, this.onTap});

  @override
  Widget build(BuildContext context) {
    final unknown = t.source == CatSource.none && !t.isIncome;
    final hasSplits = t.splits != null && t.splits!.isNotEmpty;
    
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(color: t.cat.color.withValues(alpha: 0.22), borderRadius: BorderRadius.circular(13)),
            child: Icon(unknown ? Icons.help_outline : t.cat.icon, size: 20, color: AppColors.ink),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(
                children: [
                  Flexible(
                    child: Text(t.name, 
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.ink)),
                  ),
                  if (hasSplits) ...[
                    const SizedBox(width: 4),
                    const Icon(Icons.call_split, size: 14, color: AppColors.primary),
                  ]
                ],
              ),
              Row(children: [
                Flexible(
                  child: Text(
                    unknown ? 'Tap to choose a category' : t.sub,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: unknown ? AppColors.primary : AppColors.muted),
                  ),
                ),
                if (t.source == CatSource.model) ...[
                  const SizedBox(width: 4),
                  const Icon(Icons.auto_awesome, size: 12, color: AppColors.primary),
                ],
                if (t.source == CatSource.user) ...[
                  const SizedBox(width: 4),
                  const Icon(Icons.check_circle, size: 12, color: AppColors.income),
                ],
              ]),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(
              pula(t.amount, sign: true),
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: t.type == TxnType.transfer
                    ? AppColors.muted
                    : (t.isIncome ? AppColors.income : AppColors.expense),
              ),
            ),
            Text(shortDate(t.date), style: const TextStyle(fontSize: 12, color: AppColors.muted)),
          ]),
        ]),
      ),
    );
  }
}

Future<void> showCategorySheet(BuildContext context, Txn t) async {
  final isCash = t.raw.toLowerCase().contains('atm') || t.raw.toLowerCase().contains('cash') || t.cat == Cat.cash;
  
  // If it already has splits, open the split sheet directly to edit them
  if (t.splits != null && t.splits!.isNotEmpty) {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _SplitCashSheet(txn: t),
    );
    return;
  }

  final messenger = ScaffoldMessenger.of(context);
  
  final result = await showModalBottomSheet<({Cat cat, String sub, bool learn, bool split})>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => _CategoryCorrectionSheet(txn: t),
  );

  if (result == null) return;

  if (result.split) {
    // User chose to split the cash instead of categorizing it
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _SplitCashSheet(txn: t),
    );
    return;
  }
  
  final changed = await store.teach(t, result.cat, sub: result.sub, learn: result.learn);
  final others = result.learn ? changed - (t.cat == result.cat ? 0 : 1) : 0;
  
  messenger.showSnackBar(SnackBar(
    content: Text(!result.learn 
      ? 'Updated this transaction only.'
      : (others > 0
          ? 'Learned: ${t.name} → ${result.cat.label}. Updated $others similar transaction${others == 1 ? '' : 's'}.'
          : 'Learned: ${t.name} → ${result.cat.label}.')),
  ));
}

class _CategoryCorrectionSheet extends StatefulWidget {
  final Txn txn;
  const _CategoryCorrectionSheet({required this.txn});

  @override
  State<_CategoryCorrectionSheet> createState() => _CategoryCorrectionSheetState();
}

class _CategoryCorrectionSheetState extends State<_CategoryCorrectionSheet> {
  Cat? pickedCategory;
  late TextEditingController subController;
  bool shouldLearn = true;

  @override
  void initState() {
    super.initState();
    pickedCategory = widget.txn.cat == Cat.other ? null : widget.txn.cat;
    subController = TextEditingController(text: widget.txn.sub);
    final isCash = widget.txn.raw.toLowerCase().contains('atm') || widget.txn.raw.toLowerCase().contains('cash') || widget.txn.cat == Cat.cash;
    if (isCash) shouldLearn = false;
  }

  @override
  void dispose() {
    subController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.txn;
    final isCash = t.raw.toLowerCase().contains('atm') || t.raw.toLowerCase().contains('cash') || t.cat == Cat.cash;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
          const SizedBox(height: 2),
          Text('${pula(t.amount, sign: true)} · ${shortDate(t.date)} ${t.date.year}',
              style: const TextStyle(color: AppColors.muted)),
          if (t.raw.isNotEmpty && t.raw != t.name)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('On statement: ${t.raw}', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
            ),
          
          if (isCash)
            Container(
              margin: const EdgeInsets.only(top: 12, bottom: 4),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Colors.amber.shade50, borderRadius: BorderRadius.circular(12)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.info_outline, color: Colors.amber, size: 20),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          "This is a cash withdrawal. You can tag it with what you actually spent it on, or split it into multiple categories.",
                          style: TextStyle(fontSize: 12, color: AppColors.ink),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(40)),
                    onPressed: () => Navigator.pop(context, (cat: Cat.cash, sub: '', learn: false, split: true)),
                    icon: const Icon(Icons.call_split, size: 18),
                    label: const Text('Split into multiple categories'),
                  ),
                ],
              ),
            ),

          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(color: const Color(0xFFEAF4FC), borderRadius: BorderRadius.circular(10)),
            child: Row(children: [
              const Icon(Icons.auto_awesome, size: 16, color: AppColors.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(switch (t.source) {
                  CatSource.user => 'You taught bbt this one.',
                  CatSource.model => 'bbt guessed this from what you\'ve taught it (${(t.confidence * 100).round()}% sure).',
                  CatSource.rule => switch (t.cat) {
                      Cat.transfer => 'Money moved between your own accounts. Not counted as income or spending.',
                      Cat.charges => 'A bank fee or charge.',
                      Cat.income => 'Income: salary, allowance, interest or a refund.',
                      Cat.received => 'Money someone sent you. Counted as money in, not as income.',
                      _ => 'Matched a known merchant keyword.',
                    },
                  CatSource.none => "bbt doesn't recognise this yet.",
                }, style: const TextStyle(fontSize: 12, color: AppColors.ink)),
              ),
            ]),
          ),
          const SizedBox(height: 14),
          
          if (pickedCategory == null) ...[
            Text(isCash ? 'What did you spend this cash on?' : 'What is this?', 
              style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final c in Cat.values)
                ChoiceChip(
                  avatar: Icon(c.icon, size: 16),
                  label: Text(c.label),
                  selected: false,
                  onSelected: (_) {
                    setState(() {
                      pickedCategory = c;
                      if (subController.text.trim().isEmpty) {
                        subController.text = c.label; 
                      }
                    });
                  },
                ),
            ]),
          ] 
          
          else ...[
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: pickedCategory!.color.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(pickedCategory!.icon, size: 16),
                      const SizedBox(width: 6),
                      Text(pickedCategory!.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () => setState(() => pickedCategory = null),
                  child: const Text('Change'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: subController,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'What exactly? (e.g. Electricity, Groceries)',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                prefixIcon: const Icon(Icons.edit_outlined),
              ),
            ),
            const SizedBox(height: 12),
            SwitchListTile(
              title: const Text('Learn from this for future', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
              subtitle: isCash 
                ? const Text("bbt won't learn from cash to avoid messing up all your withdrawals.", style: TextStyle(fontSize: 12))
                : const Text("If off, it only changes this one transaction.", style: TextStyle(fontSize: 12)),
              value: shouldLearn,
              onChanged: isCash ? null : (v) => setState(() => shouldLearn = v),
              contentPadding: EdgeInsets.zero,
            ),
            const SizedBox(height: 16),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: () => Navigator.pop(context, (cat: pickedCategory!, sub: subController.text.trim(), learn: shouldLearn, split: false)),
              child: const Text('Save'),
            ),
          ],
        ]),
      ),
    );
  }
}

// ---- SPLIT CASH SHEET ----
class _SplitCashSheet extends StatefulWidget {
  final Txn txn;
  const _SplitCashSheet({required this.txn});

  @override
  State<_SplitCashSheet> createState() => _SplitCashSheetState();
}

class _SplitCashSheetState extends State<_SplitCashSheet> {
  late List<CashSplit> _splits;
  final _amtController = TextEditingController();
  final _subController = TextEditingController();
  Cat _selectedCat = Cat.food;

  @override
  void initState() {
    super.initState();
    _splits = List.from(widget.txn.splits ?? []);
    if (_splits.isEmpty) {
      // Pre-fill with the full amount
      _amtController.text = widget.txn.amount.abs().toStringAsFixed(2);
      _subController.text = 'Cash';
    }
  }

  @override
  void dispose() {
    _amtController.dispose();
    _subController.dispose();
    super.dispose();
  }

  void _add() {
    final amt = double.tryParse(_amtController.text) ?? 0;
    if (amt <= 0) return;
    setState(() {
      _splits.add(CashSplit(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        cat: _selectedCat,
        sub: _subController.text.trim().isEmpty ? _selectedCat.label : _subController.text.trim(),
        amount: amt,
      ));
      _amtController.clear();
      _subController.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final totalAmount = widget.txn.amount.abs();
    final allocated = _splits.fold(0.0, (a, s) => a + s.amount);
    final remaining = totalAmount - allocated;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Split ${widget.txn.name}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
              const SizedBox(height: 2),
              Text('Total: ${pula(totalAmount)} · Remaining: ${pula(remaining)}', 
                style: TextStyle(color: remaining == 0 ? AppColors.income : AppColors.expense, fontWeight: FontWeight.w600)),
              const SizedBox(height: 16),
              
              // List of existing splits
              if (_splits.isNotEmpty) ...[
                ..._splits.map((s) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: s.cat.color.withValues(alpha: 0.2), shape: BoxShape.circle),
                    child: Icon(s.cat.icon, size: 20),
                  ),
                  title: Text(s.sub, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(s.cat.label),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(pula(s.amount), style: const TextStyle(fontWeight: FontWeight.bold)),
                      IconButton(
                        icon: const Icon(Icons.close, color: AppColors.muted),
                        onPressed: () => setState(() => _splits.remove(s)),
                      ),
                    ],
                  ),
                )),
                const Divider(),
                const SizedBox(height: 8),
              ],

              // Add new split UI (only show if remaining > 0)
              if (remaining > 0) ...[
                const Text('Add a category', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _amtController,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Amount',
                          border: OutlineInputBorder(),
                          prefixText: 'P ',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 3,
                      child: DropdownButtonFormField<Cat>(
                        value: _selectedCat,
                        decoration: const InputDecoration(labelText: 'Category', border: OutlineInputBorder()),
                        items: [
                          for (final c in Cat.values.where((c) => c != Cat.cash && c != Cat.transfer && c != Cat.income))
                            DropdownMenuItem(value: c, child: Text(c.label)),
                        ],
                        onChanged: (c) => setState(() => _selectedCat = c!),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _subController,
                  decoration: const InputDecoration(
                    labelText: 'Description (e.g. Fuel, Lunch)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _add,
                  icon: const Icon(Icons.add),
                  label: const Text('Add split'),
                ),
              ],

              const SizedBox(height: 24),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: remaining == 0 ? () async {
                  await store.splitTransaction(widget.txn, _splits);
                  if (context.mounted) Navigator.pop(context);
                } : null,
                child: Text(remaining == 0 ? 'Save Splits' : 'Remaining: ${pula(remaining)}'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class DonutChart extends StatelessWidget {
  final Map<Cat, double> data;
  final double size;
  final Widget? center;
  const DonutChart({super.key, required this.data, this.size = 190, this.center});

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(painter: _DonutPainter(data), child: Center(child: center)),
      );
}

class _DonutPainter extends CustomPainter {
  final Map<Cat, double> data;
  _DonutPainter(this.data);

  @override
  void paint(Canvas canvas, Size s) {
    final total = data.values.fold(0.0, (a, b) => a + b);
    if (total <= 0) return;
    final rect = Rect.fromLTWH(14, 14, s.width - 28, s.height - 28);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 26;
    var start = -math.pi / 2;
    data.forEach((cat, v) {
      final sweep = v / total * 2 * math.pi;
      p.color = cat.color;
      canvas.drawArc(rect, start, sweep - 0.05, false, p);
      start += sweep;
    });
  }

  @override
  bool shouldRepaint(covariant _DonutPainter old) => old.data != data;
}

class SectionTitle extends StatelessWidget {
  final String title;
  final String? subtitle;
  const SectionTitle(this.title, {super.key, this.subtitle});

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: AppColors.ink)),
        if (subtitle != null) Text(subtitle!, style: const TextStyle(color: AppColors.muted)),
      ]);
}

class EmptyState extends StatelessWidget {
  final VoidCallback onUpload;
  const EmptyState({super.key, required this.onUpload});

  @override
  Widget build(BuildContext context) => BCard(
        padding: const EdgeInsets.fromLTRB(22, 28, 22, 18),
        child: Column(children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(color: const Color(0xFFEAF4FC), borderRadius: BorderRadius.circular(20)),
            child: const Icon(Icons.description_outlined, size: 30, color: AppColors.primary),
          ),
          const SizedBox(height: 14),
          const Text('Upload a bank statement',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
          const SizedBox(height: 6),
          const Text(
            "PDF or CSV from your bank. We'll sort every transaction into categories and show where your money went.",
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.muted),
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: onUpload,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            icon: const Icon(Icons.upload_outlined, size: 18),
            label: const Text('Upload statement'),
          ),
          const SizedBox(height: 10),
          const Text(
            'The file is read on your phone and never uploaded. Only the transactions are saved, '
            'to your private account.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: AppColors.muted),
          ),
        ]),
      );
}

class MonthChips extends StatelessWidget {
  const MonthChips({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final ms = store.months.reversed.toList();
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              ChoiceChip(
                label: Text('All ${ms.length} months'),
                selected: store.allMonths,
                onSelected: (_) => store.selectAllMonths(),
              ),
              for (final m in ms)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: ChoiceChip(
                    label: Text(ms.first.year == ms.last.year ? monthLong(m) : '${monthShort(m)} ${m.year}'),
                    selected: !store.allMonths && store.month == m,
                    onSelected: (_) => store.month = m,
                  ),
                ),
            ]),
          );
        },
      );
}

class MonthBreakdown extends StatelessWidget {
  const MonthBreakdown({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: store, builder: (context, _) => _build());

  Widget _build() {
    final sums = store.monthSummaries;
    return BCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Month by month',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
        const SizedBox(height: 4),
        Text('Average ${pula(store.avgMonthlySpent, decimals: false)} out a month · tap a month to open it',
            style: const TextStyle(color: AppColors.muted, fontSize: 12)),
        const SizedBox(height: 10),
        const Row(children: [
          Expanded(flex: 4, child: Text('Month', style: _head)),
          Expanded(flex: 3, child: Text('In', textAlign: TextAlign.right, style: _head)),
          Expanded(flex: 3, child: Text('Out', textAlign: TextAlign.right, style: _head)),
          Expanded(flex: 3, child: Text('Left', textAlign: TextAlign.right, style: _head)),
        ]),
        const Divider(height: 14),
        for (final m in sums)
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => store.month = m.month,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                    flex: 4,
                    child: Text(
                      store.coversMonth(m.month) ? monthLong(m.month) : '${monthLong(m.month)} (part)',
                      style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.ink),
                    ),
                  ),
                  Expanded(
                    flex: 3,
                    child: Text(pula(m.income, decimals: false),
                        textAlign: TextAlign.right, style: const TextStyle(color: AppColors.income)),
                  ),
                  Expanded(
                    flex: 3,
                    child: Text(pula(m.spent, decimals: false), textAlign: TextAlign.right),
                  ),
                  Expanded(
                    flex: 3,
                    child: Text(
                      pula(m.net, decimals: false),
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: m.net >= 0 ? const Color(0xFF5BB0E8) : const Color(0xFFD0573F),
                      ),
                    ),
                  ),
                ]),
                if (m.charges > 0 || m.movedToOwn.abs() >= 0.01)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      [
                        if (m.charges > 0) 'incl. ${pula(m.charges)} bank charges',
                        if (m.movedToOwn >= 0.01) '${pula(m.movedToOwn, decimals: false)} moved to your accounts',
                        if (m.movedToOwn <= -0.01) '${pula(-m.movedToOwn, decimals: false)} brought back from your accounts',
                      ].join(' · '),
                      style: const TextStyle(fontSize: 11, color: AppColors.muted),
                    ),
                  ),
              ]),
            ),
          ),
      ]),
    );
  }
}

const _head = TextStyle(fontSize: 11, color: AppColors.muted, fontWeight: FontWeight.w600);

class UserAvatar extends StatelessWidget {
  final String name;
  final String email;
  final double radius;
  const UserAvatar({super.key, required this.name, required this.email, this.radius = 16});

  @override
  Widget build(BuildContext context) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    final initials = parts.isEmpty
        ? (email.isEmpty ? '?' : email[0].toUpperCase())
        : parts.take(2).map((p) => p[0].toUpperCase()).join();
    return CircleAvatar(
      radius: radius,
      backgroundColor: const Color(0xFFDCEBF8),
      child: Text(initials, style: TextStyle(fontSize: radius * 0.75, color: AppColors.ink)),
    );
  }
}