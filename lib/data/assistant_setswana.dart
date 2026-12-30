part of 'finance_assistant.dart';

// Setswana and mixed questions, and the question types that came with them.
//
// The on-phone model names the kind of question. Dates, categories and shops
// are turned into the English words the rest of the assistant already reads,
// so both languages end in the same AssistantQuery and the same sums.

/// Below this the assistant asks what was meant instead of answering.
const _sureEnough = 0.5;

/// English has its own rules, so the model needs to be surer to step in.
const _sureEnoughEnglish = 0.7;

/// Words that mark a question as Setswana (or mixed). None is an English word.
final _setswanaWord = RegExp(
  r'\b(ke|bokae|madi|nka|eng|kae|goreng|kgwedi|kgweding|beke|bekeng|ngwaga|gompieno|maabane|ya|tsa|wa|mo|kwa|ko|'
  r'dumela|tsogile|nthus[ae]|bapisa|mogolo|dituelo|banka|mang|batho|jang|dife|efe|bajete|akhaonteng|dirisa|'
  r'dirisitse|dirisitseng|spendile|motlae|nyana)\b',
);

/// Present when a Setswana message asks something new, rather than changing
/// one part of the last question ("le kgwedi e e fetileng?").
final _setswanaAsks = RegExp(
  r'\b(bokae|eng|kae|goreng|mang|jang|dife|efe|nka|nthus[ae]|bapisa|makgetlo|gantsi|dumela|tsogile|setse|'
  r'dirisa|dirisitse|dirisitseng|amogetse|reka|rekile|boloka|fokotsa|spend\w*|balance|budget|bajete|salary|mogolo)\b',
);

final _setswanaToEnglish = <(RegExp, String)>[
  for (final (pattern, english) in const [
    // Periods, longest first
    (r'kgwed(?:i|ing) (?:e )?e (?:e )?fetileng|kgwedi ya go feta', 'last month'),
    (r'kgwed(?:i|ing) (?:e )?e (?:e )?tlang', 'so'),
    (r'kgwed(?:i|ing) (?:e )?eno|kgwed(?:i|ing) e$', 'this month'),
    (r'beke(?:ng)? (?:e )?e (?:e )?fetileng|beke ya go feta', 'last week'),
    (r'beke(?:ng)? (?:e )?eno|beke(?:ng)? e$', 'this week'),
    (r'ngwaga (?:o )?o (?:o )?fetileng', 'last year'),
    (r'ngwaga (?:o )?(?:ono|eno)|ngwaga o$', 'this year'),
    ('gompieno', 'today'),
    ('maabane', 'yesterday'),
    ('ferikgong', 'january'),
    ('tlhakole', 'february'),
    ('mopitlwe', 'march'),
    ('moranang', 'april'),
    ('motsheganong', 'in may'),
    ('seetebosigo', 'june'),
    ('phukwi', 'july'),
    ('phatwe', 'august'),
    ('lwetse', 'september'),
    ('phalane', 'october'),
    ('ngwanatsele|ngwanaitseele', 'november'),
    ('sedimonthole', 'december'),
    // Categories
    ('dijo', 'food'),
    ('sepalangwa|dipalangwa', 'transport'),
    ('diaparo', 'clothing'),
    ('motlakase', 'electricity'),
    ('metsi', 'water'),
    ('boitapoloso', 'entertainment'),
    ('boitekanelo', 'health'),
    ('rente', 'rent'),
    // Joining words
    ('go feta', 'than'),
    ('(?:kwa|ko) (?:godimo|tlase|go)', 'so'),
    ('kwa|ko', 'at'),
    ('mo go', 'on'),
    ('le', 'and'),
    // Everything else that could be mistaken for part of a shop's name.
    // "so" ends a shop name in the English rules.
    (
      r'ke|bokae|madi|me|nka|eng|kae|goreng|kgwedi|kgweding|beke|bekeng|ngwaga|ya|tsa|wa|mo|a|e|o|ga|go|sa|se|ka|na|fa|'
          r'nthus[ae]|bapisa|mogolo|dituelo|banka|mang|batho|jang|dife|efe|dirisa|dirisitse|dirisitseng|spendile|'
          r'spendileng|thata|gantsi|makgetlo|makgolo|tse|jele|sentse|senya|reka|rekile|rekileng|ile|setse|mme|jaanong|'
          r'average|usually|times|many|how|tlwaelo|palogare|most|yone|gape|fela|nyana|tota|bogolo|feta|fetile',
      'so'
    ),
  ])
    (RegExp('\\b(?:$pattern)\\b'), english),
];

String _toEnglishWords(String q) {
  var s = q;
  for (final (pattern, english) in _setswanaToEnglish) {
    s = s.replaceAll(pattern, english);
  }
  return s;
}

extension _Setswana on FinanceAssistant {
  /// Answers a Setswana or mixed question, or returns null when [q] is English
  /// or the model isn't available.
  AssistantReply? _askSetswana(String raw, String q, AssistantQuery? previous, SpendingStore s, DateTime today) {
    final model = IntentModel.instance;
    final continues = previous != null && RegExp(r'^(le|mme|jaanong)\b').hasMatch(q);
    if (model == null || !(continues || _setswanaWord.hasMatch(q))) return null;

    final t = _toEnglishWords(q);
    final found = _findPeriods(t, s, today);
    final topic = _topic(found.rest, s);
    final shop = _shop(topic == null ? found.rest : found.rest.replaceAll(topic.label.toLowerCase(), 'so'), s);

    if (previous != null && !_setswanaAsks.hasMatch(q) && (found.mentions.isNotEmpty || topic != null || shop != null)) {
      return _followUp(previous, t, found, topic, shop, s, today);
    }

    final guess = model.predict(raw);
    if (guess.confidence < _sureEnough) return _clarify(guess, s);
    return _answerGuess(guess.intent, q, t, found, topic, shop, s, today);
  }

  AssistantReply _answerGuess(String intent, String q, String t, _Found found, AskTopic? topic, _Shop? shop,
      SpendingStore s, DateTime today) {
    if (intent == 'help') return _help(s);
    if (intent == 'off_topic') {
      final greeting = RegExp(r'\b(dumela|tsogile|heita|hello|hi)\b').hasMatch(q);
      return AssistantReply(
        greeting
            ? 'Dumela! Ask me about your money, in English or Setswana.'
            : 'I can only answer questions about your own money.',
        FinanceAssistant.suggestedQuestions(s),
      );
    }

    final period = found.mentions.isEmpty ? null : _combine(t, found, today);
    // Two periods that don't join into one are there to be compared.
    if (intent == 'compare' || (found.mentions.length > 1 && period == null)) {
      return _run(_compareQuery(t, found, topic, shop?.needle, null, s, today), s, today);
    }

    AssistantQuery make(AskIntent i, {bool filter = false, int limit = 1, bool down = false}) => AssistantQuery(i,
        period: period,
        topic: filter ? topic : null,
        shop: filter ? shop?.needle : null,
        amount: FinanceAssistant._amount(t),
        limit: limit,
        down: down);

    final query = switch (intent) {
      'spend_total' => make(AskIntent.spent, filter: true),
      'spend_biggest' => RegExp(r'\b(kae|category|where)\b|\bmo go eng\b').hasMatch(q)
          ? make(AskIntent.topCategory)
          : make(AskIntent.biggest, filter: true, limit: FinanceAssistant._biggestLimit(t) ?? 5),
      'spend_average' => make(AskIntent.average, filter: true),
      'spend_count' => make(AskIntent.count, filter: true),
      'income_total' => make(RegExp(r'\b(salary|mogolo)\b').hasMatch(q) ? AskIntent.earned : AskIntent.moneyIn),
      'income_people' => make(AskIntent.fromPeople),
      'what_rose' => make(AskIntent.trend, down: q.contains('fokotseg')),
      'why_change' => make(AskIntent.why),
      'budget_status' => make(AskIntent.budget),
      'can_afford' => make(AskIntent.afford, filter: true),
      'savings_advice' => make(AskIntent.savings),
      'upcoming_bills' => make(AskIntent.bills),
      'cut_advice' => make(AskIntent.cut),
      'balance' => make(AskIntent.balance),
      'bank_charges' => make(AskIntent.charges),
      'transfers' => make(AskIntent.transfers),
      _ => null,
    };
    return query == null ? _unknown(s) : _run(query, s, today);
  }

  AssistantReply _clarify(IntentGuess guess, SpendingStore s) {
    final month = monthLong(s.month);
    final samples = {
      'spend_total': 'How much did I spend in $month?',
      'spend_biggest': 'What were my biggest purchases in $month?',
      'spend_average': 'What do I usually spend per month?',
      'spend_count': 'How many purchases did I make in $month?',
      'income_total': 'How much did I receive in $month?',
      'income_people': 'How much did I get from people in $month?',
      'compare': 'Compare $month with the month before',
      'what_rose': 'Which category has increased the most?',
      'why_change': 'Why did I spend so much in $month?',
      'budget_status': 'How much money do I have left in my budget?',
      'can_afford': 'Can I afford to spend P500?',
      'savings_advice': 'How much could I save?',
      'upcoming_bills': 'Which payments repeat every month?',
      'cut_advice': 'Where can I cut back?',
      'balance': 'How much money do I have?',
      'bank_charges': 'How much were bank charges in $month?',
      'transfers': 'Transfers between my accounts in $month',
      'help': 'What can you do?',
    };
    final options = [for (final (intent, _) in guess.ranked) ?samples[intent]].take(3).toList();
    return AssistantReply("I'm not sure what you mean, and I won't guess. Is it one of these?", options);
  }

  /// English wording for the newer question types.
  AskIntent? _newerIntent(String q) {
    bool has(String pattern) => RegExp(pattern).hasMatch(q);
    if (has(r'\b(average|usually|typically|typical|normally)\b')) return AskIntent.average;
    if (has(r'\bhow (many (times|purchases|transactions|payments)|often)\b|\bnumber of\b')) return AskIntent.count;
    if (has(r'^why\b|\bwhy (did|do|does|are|is|am|was|has|have)\b|\bwhat made me\b')) return AskIntent.why;
    if (has(r'\b(cut (back|down)|can i cut|spend less|stop spending|reduce my|wasting)\b')) return AskIntent.cut;
    if (has(r'\b(can|could|should|to) (i )?(save|put aside)\b|\bhelp me save\b')) return AskIntent.savings;
    if (has(r'\bpayments? (that )?repeat\b|\bupcoming\b|\bbefore payday\b|\bbills are coming\b|\b(which|what) subscriptions\b')) {
      return AskIntent.bills;
    }
    return null;
  }

  // ---- Answers ------------------------------------------------------------

  /// Months the statements cover from start to end, or every month if none is
  /// complete. Averages over half a month would mislead.
  (List<DateTime>, String) _fullMonths(SpendingStore s, [AskPeriod? within]) {
    bool inside(DateTime m) =>
        within == null || (!m.isBefore(DateTime(within.start!.year, within.start!.month)) && !m.isAfter(within.end!));
    final all = s.months.where(inside).toList();
    final full = all.where(s.coversMonth).toList();
    if (full.isNotEmpty) return (full, '');
    return (all, ' None of those months is complete in your statements, so this is only what was saved.');
  }

  static String _overMonths(List<DateTime> m) => m.length == 1
      ? 'In ${monthYear(m.first)}, the only month I can use'
      : 'Over ${m.length} months (${monthYear(m.last)} to ${monthYear(m.first)})';

  bool Function(Txn) _filter(AssistantQuery q) =>
      (t) => (q.topic?.matches(t) ?? true) && (q.shop == null || _textHas(t, q.shop!));

  static String _about(AssistantQuery q) => [
        if (q.topic != null) ' on ${q.topic!.label}',
        if (q.shop != null) ' where the description mentions "${q.shop}"',
      ].join();

  AssistantReply _average(AssistantQuery query, SpendingStore s) {
    final (months, caveat) = _fullMonths(s, query.period);
    if (months.isEmpty) return AssistantReply('No transactions are saved for that period.', FinanceAssistant.suggestedQuestions(s));
    final hit = _out(FinanceAssistant._lines(months.expand(s.txnsIn)), _filter(query));
    final days = months.fold(0, (a, m) => a + DateTime(m.year, m.month + 1, 0).day);
    return AssistantReply(
      '${_overMonths(months)}, you spent ${pula(hit.sum / months.length)} a month${_about(query)} on average, '
      'or about ${pula(hit.sum / days * 7)} a week. The total was ${pula(hit.sum)}.$caveat',
      const ['What about transport?', 'Where can I cut back?'],
      query: query,
      proof: FinanceAssistant._proof([ProofSection('Counted in the average', hit.lines)]),
    );
  }

  AssistantReply _count(AssistantQuery query, SpendingStore s, DateTime today) {
    final p = _resolve(query.period, s, today);
    if (p.isEmpty) return _empty(p, query, s);
    final hit = _out(p.lines, _filter(query));
    return _ok(
      '${p.opening} there ${hit.count == 1 ? 'was 1 payment' : 'were ${hit.count} payments'}${_about(query)}, '
      'adding up to ${pula(hit.sum)}.',
      const ['And the month before?'],
      p,
      query,
      [ProofSection('Payments ${p.within}', hit.lines)],
    );
  }

  AssistantReply _why(AssistantQuery query, SpendingStore s) {
    final month = query.period == null ? s.month : DateTime(query.period!.end!.year, query.period!.end!.month);
    final prev = DateTime(month.year, month.month - 1);
    for (final m in [month, prev]) {
      if (!s.months.contains(m)) {
        return AssistantReply(
          "To explain a month I compare it with the one before, and ${monthYear(m)} isn't in your statements.",
          FinanceAssistant.suggestedQuestions(s),
        );
      }
    }
    final now = _out(FinanceAssistant._lines(s.txnsIn(month))), then = _out(FinanceAssistant._lines(s.txnsIn(prev)));
    final change = <Cat, double>{};
    for (final (lines, sign) in [(now.lines, 1), (then.lines, -1)]) {
      for (final l in lines) {
        change[l.part.cat] = (change[l.part.cat] ?? 0) - l.part.amount * sign;
      }
    }
    final rose = change.entries.where((e) => e.value > 0.009).toList()..sort((a, b) => b.value.compareTo(a.value));
    final diff = now.sum - then.sum;
    final biggest = now.lines.isEmpty ? null : now.lines.reduce((a, b) => a.part.amount <= b.part.amount ? a : b);
    final partly = s.coversMonth(month) && s.coversMonth(prev)
        ? ''
        : ' One of those months is only partly in your statements, so the comparison is not exact.';
    return AssistantReply(
      [
        'You spent ${pula(now.sum)} in ${monthYear(month)}, '
            '${diff.abs() < 0.01 ? 'the same as' : '${pula(diff.abs())} ${diff > 0 ? 'more' : 'less'} than'} in ${monthYear(prev)}.',
        if (rose.isNotEmpty)
          'What went up most: ${rose.take(3).map((e) => '${e.key.label} (+${pula(e.value)})').join(', ')}.',
        if (biggest != null) 'The largest single payment was ${biggest.txn.name}, ${pula(biggest.part.amount.abs())}.',
      ].join(' ') + partly,
      ['Compare ${monthYear(month)} and ${monthYear(prev)}', 'Where can I cut back?'],
      query: query,
      proof: FinanceAssistant._proof([
        for (final e in rose.take(3))
          ProofSection('${e.key.label}, ${monthYear(month)}', now.lines.where((l) => l.part.cat == e.key).toList()),
      ]),
    );
  }

  AssistantReply _savings(AssistantQuery query, SpendingStore s) {
    final (months, caveat) = _fullMonths(s);
    final lines = FinanceAssistant._lines(months.expand(s.txnsIn));
    final came = _in(lines, (_) => true), went = _out(lines);
    final left = (came.sum - went.sum) / months.length;
    final goal = query.amount;
    final plan = s.plannedSavings ?? 0;
    return AssistantReply(
      [
        '${_overMonths(months)}, ${pula(came.sum / months.length)} a month came in and '
            '${pula(went.sum / months.length)} went out.',
        left > 0.009
            ? 'That left ${pula(left)} a month, which is what you could have put aside without changing anything.'
            : 'Nothing was left over, so saving would mean spending less or earning more.',
        if (goal != null && goal > 0 && left > 0.009)
          'At that rate, ${pula(goal)} would take about ${(goal / left).ceil()} month${FinanceAssistant._s((goal / left).ceil())}.',
        if (plan > 0) 'Your budget plan aims to save ${pula(plan)} a month.',
      ].join(' ') + caveat,
      const ['Where can I cut back?', 'Which payments repeat every month?'],
      query: query,
      proof: FinanceAssistant._proof([ProofSection('Money in', came.lines), ProofSection('Money out', went.lines)]),
    );
  }

  AssistantReply _bills(AssistantQuery query, SpendingStore s) {
    // Paid to the same name, about the same amount, once or twice a month, in
    // at least two months.
    const skip = {Cat.cash, Cat.people, Cat.charges, Cat.transfer};
    final groups = <String, List<ProofLine>>{};
    for (final l in _out(FinanceAssistant._lines(s.txns), (t) => !skip.contains(t.cat) && !isUnreadLine(t.text)).lines) {
      groups.putIfAbsent(SmartCategorizer.merchantKey(l.txn.name), () => []).add(l);
    }
    final bills = <List<ProofLine>>[];
    for (final g in groups.values) {
      final months = {for (final l in g) DateTime(l.txn.date.year, l.txn.date.month)};
      final amounts = [for (final l in g) l.part.amount.abs()]..sort();
      final recent = !months.every((m) => m.isBefore(DateTime(s.months.first.year, s.months.first.month - 1)));
      if (months.length >= 2 && recent && g.length <= months.length * 2 && amounts.last <= amounts.first * 1.25) bills.add(g);
    }
    if (bills.isEmpty) {
      return AssistantReply(
        s.isMultiMonth
            ? "No payment repeats at about the same amount from month to month, so I can't list regular bills."
            : 'I find regular bills by comparing months, and only one month is saved.',
        FinanceAssistant.suggestedQuestions(s),
        query: query,
      );
    }
    double typical(List<ProofLine> g) => _Tally(g).sum / g.length;
    bills.sort((a, b) => typical(b).compareTo(typical(a)));
    String row(List<ProofLine> g) {
      final last = g.map((l) => l.txn.date).reduce((a, b) => a.isAfter(b) ? a : b);
      return '${g.first.txn.name} about ${pula(typical(g))} (last paid ${shortDate(last)})';
    }

    return AssistantReply(
      'These payments repeat most months: ${bills.take(6).map(row).join(', ')}'
      '${bills.length > 6 ? ', and ${bills.length - 6} more' : ''}. '
      'This comes from past statements. I can\'t see bills that have not been paid yet.',
      const ['How much could I save?'],
      query: query,
      proof: FinanceAssistant._proof([for (final g in bills.take(6)) ProofSection(g.first.txn.name, g)]),
    );
  }

  AssistantReply _cut(AssistantQuery query, SpendingStore s) {
    final (months, caveat) = _fullMonths(s);
    final out = _out(FinanceAssistant._lines(months.expand(s.txnsIn)));
    const flexible = {Cat.entertainment, Cat.shopping, Cat.personal, Cat.charges};
    final groups = <String, List<ProofLine>>{};
    for (final l in out.lines) {
      final eating = l.part.cat == Cat.food && l.part.sub == 'Eating out';
      if (eating || flexible.contains(l.part.cat)) {
        groups.putIfAbsent(eating ? 'Eating out' : l.part.cat.label, () => []).add(l);
      }
    }
    final ranked = groups.entries.toList()..sort((a, b) => _Tally(b.value).sum.compareTo(_Tally(a.value).sum));
    if (ranked.isEmpty) {
      return AssistantReply(
        'Nothing is saved under eating out, shopping, entertainment, personal or bank charges, '
        "so I can't point to an easy place to cut.$caveat",
        const ['Which category did I spend the most on?'],
        query: query,
      );
    }
    final total = ranked.fold(0.0, (a, e) => a + _Tally(e.value).sum) / months.length;
    return AssistantReply(
      '${_overMonths(months)}, the spending that is usually easiest to change came to ${pula(total)} a month: '
      '${ranked.take(4).map((e) => '${e.key} ${pula(_Tally(e.value).sum / months.length)}').join(', ')}. '
      'Which of it matters to you is your call.$caveat',
      const ['How much could I save?', 'Which category has increased the most?'],
      query: query,
      proof: FinanceAssistant._proof([for (final e in ranked.take(4)) ProofSection(e.key, e.value)]),
    );
  }
}
