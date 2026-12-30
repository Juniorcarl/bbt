import 'package:flutter/material.dart';

import '../data/finance_assistant.dart';
import '../data/models.dart';
import '../data/spending_store.dart';
import '../theme/app_theme.dart';

/// Chat over the user's own saved figures. The reply is calculated before it
/// is shown — the screen never fills in a number the assistant didn't return.
class AssistantScreen extends StatefulWidget {
  const AssistantScreen({super.key});

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _messages = <_Msg>[];
  AssistantQuery? _last; // what the last answer was about, for follow-ups
  int _seenVersion = 0; // data version this screen has reacted to
  int _answeredVersion = 0; // data version of the newest answer

  @override
  void initState() {
    super.initState();
    _seenVersion = _answeredVersion = store.dataVersion;
    store.addListener(_onStore);
    _messages.add(_intro());
  }

  @override
  void dispose() {
    store.removeListener(_onStore);
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  _Msg _intro() {
    final text = store.hasData
        ? 'Ask in English or Setswana about the ${store.txns.length} transaction${store.txns.length == 1 ? '' : 's'} already saved. '
            "I use those figures only. If I don't have it, I'll say so."
        : 'Upload a statement first. After that I can answer from the saved transactions, not from a guess.';
    return _Msg(text, prompts: FinanceAssistant.suggestedQuestions(store));
  }

  bool get _stale => _messages.length > 1 && _answeredVersion != store.dataVersion;

  void _onStore() {
    if (!mounted || store.dataVersion == _seenVersion) return;
    setState(() {
      _seenVersion = store.dataVersion;
      if (!store.hasData) _last = null;
      if (_messages.length == 1) _messages[0] = _intro();
    });
  }

  void _ask(String text) {
    final q = text.trim();
    if (q.isEmpty) return;
    _input.clear();
    final reply = assistant.ask(q, previous: _last);
    setState(() {
      _last = reply.query;
      _answeredVersion = store.dataVersion;
      _messages.add(_Msg(q, fromUser: true));
      _messages.add(_Msg(reply.text, prompts: reply.prompts, proof: reply.proof, version: store.dataVersion));
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOut,
      );
    });
  }

  void _showProof(_Msg msg) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.bg,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _ProofSheet(proof: msg.proof, version: msg.version),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.bg,
        title: const Text('Ask bbt', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.ink)),
      ),
      body: Column(children: [
        if (_stale)
          const Material(
            color: Color(0xFFEAF4FC),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Row(children: [
                Icon(Icons.info_outline, size: 16, color: AppColors.primary),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Your transactions changed. Earlier answers were not updated. Ask again for the new figures.',
                    style: TextStyle(fontSize: 12, color: AppColors.ink),
                  ),
                ),
              ]),
            ),
          ),
        Expanded(
          child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            itemCount: _messages.length,
            itemBuilder: (context, i) => _Bubble(
              msg: _messages[i],
              onPrompt: _ask,
              onProof: () => _showProof(_messages[i]),
            ),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  textInputAction: TextInputAction.send,
                  onSubmitted: _ask,
                  decoration: InputDecoration(
                    hintText: 'Ask about your spending',
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Material(
                color: AppColors.ink,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => _ask(_input.text),
                  child: const Padding(
                    padding: EdgeInsets.all(12),
                    child: Icon(Icons.arrow_upward_rounded, color: Colors.white, size: 20),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _Msg {
  final String text;
  final bool fromUser;
  final List<String> prompts;
  final List<ProofSection> proof;
  final int version;
  const _Msg(this.text, {this.fromUser = false, this.prompts = const [], this.proof = const [], this.version = 0});

  /// Splits of one transaction count once.
  int get proofCount => (Set<Txn>.identity()
        ..addAll([for (final s in proof) for (final l in s.lines) l.txn]))
      .length;
}

class _Bubble extends StatelessWidget {
  final _Msg msg;
  final ValueChanged<String> onPrompt;
  final VoidCallback onProof;
  const _Bubble({required this.msg, required this.onPrompt, required this.onProof});

  @override
  Widget build(BuildContext context) {
    final user = msg.fromUser;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: user ? CrossAxisAlignment.end : CrossAxisAlignment.start, children: [
        Align(
          alignment: user ? Alignment.centerRight : Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: user ? AppColors.ink : Colors.white,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: SelectableText(
                  msg.text,
                  style: TextStyle(color: user ? Colors.white : AppColors.ink, height: 1.35, fontSize: 14.5),
                ),
              ),
            ),
          ),
        ),
        if (!user && msg.proof.isNotEmpty) ...[
          const SizedBox(height: 4),
          TextButton.icon(
            onPressed: onProof,
            icon: const Icon(Icons.receipt_long_outlined, size: 16, color: AppColors.primary),
            label: Text(
              'See ${msg.proofCount} transaction${msg.proofCount == 1 ? '' : 's'}',
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.primary),
            ),
          ),
        ],
        if (!user && msg.prompts.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final p in msg.prompts)
              ActionChip(
                label: Text(p, style: const TextStyle(fontSize: 12, color: AppColors.ink)),
                backgroundColor: Colors.white,
                side: const BorderSide(color: Color(0xFFE6ECF2)),
                onPressed: () => onPrompt(p),
              ),
          ]),
        ],
      ]),
    );
  }
}
/// The transactions behind one answer, as they were when it was given.
class _ProofSheet extends StatelessWidget {
  final List<ProofSection> proof;
  final int version;
  const _ProofSheet({required this.proof, required this.version});

  @override
  Widget build(BuildContext context) {
    // Headings are ProofSection items, rows are ProofLine items.
    final items = <Object>[
      for (final s in proof) ...[s, ...s.lines],
    ];
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.65,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (context, controller) => Column(children: [
        const SizedBox(height: 10),
        Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(color: const Color(0xFFD3DCE5), borderRadius: BorderRadius.circular(2)),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 14, 20, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Behind this answer',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.ink),
            ),
          ),
        ),
        ListenableBuilder(
          listenable: store,
          builder: (context, _) => store.dataVersion == version
              ? const SizedBox.shrink()
              : const Padding(
                  padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                    'Your data has changed since this answer. These are the transactions it used then.',
                    style: TextStyle(fontSize: 12, color: AppColors.primary),
                  ),
                ),
        ),
        Expanded(
          child: ListView.builder(
            controller: controller,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            itemCount: items.length,
            itemBuilder: (context, i) {
              final item = items[i];
              return item is ProofSection ? _heading(item) : _row(item as ProofLine);
            },
          ),
        ),
      ]),
    );
  }

  Widget _heading(ProofSection s) => Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 8),
        child: Row(children: [
          Expanded(
            child: Text(s.title, style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.ink)),
          ),
          const SizedBox(width: 8),
          Text(pula(s.total), style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.ink)),
        ]),
      );

  Widget _row(ProofLine l) {
    final t = l.part;
    final details = [
      '${shortDate(t.date)} ${t.date.year}',
      t.cat.label,
      if (t.sub.trim().isNotEmpty && t.sub.trim() != t.cat.label) t.sub.trim(),
      if (l.isSplit) 'part of ${pula(l.txn.amount.abs())}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DecoratedBox(
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(children: [
            Icon(t.cat.icon, size: 20, color: AppColors.ink),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                  t.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13.5, color: AppColors.ink),
                ),
                const SizedBox(height: 2),
                Text(details, style: const TextStyle(fontSize: 11.5, color: Color(0xFF6B7A8C))),
              ]),
            ),
            const SizedBox(width: 8),
            Text(
              pula(t.amount, sign: true),
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.ink),
            ),
          ]),
        ),
      ),
    );
  }
}