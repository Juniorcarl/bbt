import 'categorizer.dart' show isUnreadLine;
import 'intent_model.dart';
import 'models.dart';
import 'smart_categorizer.dart';
import 'spending_store.dart';

part 'assistant_setswana.dart';

/// Answers questions about the signed-in user's money.
///
/// Every figure comes from [SpendingStore] (saved transactions, budgets, and
/// the latest statement). Nothing is estimated. If a question isn't covered,
/// the reply says so instead of guessing a total.
///
/// A question is first turned into an [AssistantQuery], then answered. The
/// query is returned with the reply so a follow-up such as "and last month?"
/// can change one part of it.
///
/// Each transaction counts once: under its saved category, or under its splits
/// when it has them. Transfers between the user's own accounts are not spending.
class FinanceAssistant {
  const FinanceAssistant();

  static List<String> suggestedQuestions(SpendingStore s) {
    final month = s.hasData ? monthLong(s.month) : 'October';
    return [
      'How much did I spend in $month?',
      'How much did I receive in $month?',
      'How much did I spend on groceries in $month?',
      'What were my biggest purchases in $month?',
      'Which category has increased the most?',
      'How much money do I have left in my budget?',
      'Can I afford to spend P500 on shoes?',
      'Ke dirisitse bokae kgwedi e e fetileng?',
    ];
  }

  /// [previous] is the query behind the last answer, used for follow-ups.
  /// [now] is only passed by tests.
  AssistantReply ask(String raw, {SpendingStore? data, AssistantQuery? previous, DateTime? now}) {
    final s = data ?? store;
    var q = _norm(raw);
    if (q.isEmpty || _isHelp(q)) return _help(s);
    if (!s.hasData) {
      return AssistantReply(
        "There's nothing saved yet. Upload a statement and I can answer from those transactions. I won't estimate.",
        suggestedQuestions(s),
      );
    }
    final today = _day(now ?? DateTime.now());

    // "What were those?" repeats the last answer so its transactions can be opened.
    if (previous != null && _showAgain.hasMatch(q)) return _run(previous, s, today);

    final setswana = _askSetswana(raw, q, previous, s, today);
    if (setswana != null) return setswana;

    final lead = _followUpLead.firstMatch(q);
    if (lead != null) q = q.substring(lead.end).trim();

    // "The month before" is relative to the last answer.
    if (previous != null && _beforeThat.hasMatch(q) && !_has(q, ['compare'])) {
      final base = previous.period ?? _monthPeriod(s.month);
      final period = _before(base);
      return _run(previous.copyWith(period: period, against: _before(period), allTime: false), s, today);
    }

    final found = _findPeriods(q, s, today);
    final rest = found.rest;
    final shop = _shop(rest, s);
    final topic = _topic(shop == null ? rest : rest.replaceAll(shop.phrase, ' '), s);
    final hasIntentWord = _intentWords.hasMatch(q);
    final hasDetail = found.mentions.isNotEmpty || topic != null || shop != null || _amount(q) != null;

    final newer = _newerIntent(q);
    if (newer != null) {
      final period = found.mentions.isEmpty ? null : _combine(q, found, today) ?? found.mentions.first.period;
      return _run(
          AssistantQuery(newer, period: period, topic: topic, shop: shop?.known == true ? shop!.needle : null, amount: _amount(q)),
          s,
          today);
    }

    if (previous != null && !hasIntentWord && (lead != null || hasDetail)) {
      return _followUp(previous, q, found, topic, shop, s, today);
    }

    final comparing = _isCompare(q, found);
    AskPeriod? period;
    if (!comparing && found.mentions.isNotEmpty) {
      period = _combine(q, found, today);
      if (period == null) {
        final a = found.mentions[0].period, b = found.mentions[1].period;
        return AssistantReply(
          'You named more than one period and I am not sure how to join them. Which do you mean?',
          [
            'Compare ${a.label} and ${b.label}',
            'How much did I spend ${a.within}?',
            'How much did I spend ${b.within}?',
          ],
        );
      }
    }

    // A follow-up that asks something new keeps the period already being discussed.
    final refersBack = lead != null || _has(q, ['with that', 'compare that']);
    if (previous != null && refersBack && found.mentions.isEmpty) period = previous.period;

    var query = comparing
        ? _compareQuery(q, found, topic, shop?.needle, period, s, today)
        : _parse(q, s, period, topic, shop);
    // "And the biggest purchases?" stays on the category or shop being discussed.
    const narrows = {AskIntent.biggest, AskIntent.compare};
    if (previous != null && refersBack && query != null && narrows.contains(query.intent) && topic == null && shop == null) {
      query = query.withFilter(previous.topic, previous.shop);
    }
    if (query == null) {
      if (found.mentions.isNotEmpty && !hasIntentWord) {
        final p = period ?? found.mentions.first.period;
        return AssistantReply(
          'What would you like to know ${p.within}?',
          ['How much did I spend ${p.within}?', 'How much did I receive ${p.within}?'],
        );
      }
      final guess = IntentModel.instance?.predict(raw);
      if (guess == null || guess.confidence < _sureEnoughEnglish) return _unknown(s);
      return _answerGuess(guess.intent, q, q, found, topic, shop, s, today);
    }
    return _run(query, s, today);
  }

  // ---- Understanding the question -----------------------------------------

  AssistantQuery? _parse(String q, SpendingStore s, AskPeriod? period, AskTopic? topic, _Shop? shop) {
    AssistantQuery make(AskIntent intent, {AskTopic? t, String? at, double? amount, int limit = 1, bool allTime = false, bool down = false}) =>
        AssistantQuery(intent, period: period, topic: t, shop: at, amount: amount, limit: limit, allTime: allTime, down: down);

    if (_has(q, ['afford', 'can i spend', 'could i spend'])) {
      return make(AskIntent.afford, t: topic, at: shop?.needle, amount: _amount(q));
    }
    if (_has(q, ['budget'])) return make(AskIntent.budget);
    if (_has(q, [
      'increased the most',
      'increased most',
      'biggest increase',
      'gone up the most',
      'decreased the most',
      'decreased most',
      'biggest drop',
      'dropped the most',
    ])) {
      return make(AskIntent.trend, down: _has(q, ['decreas', 'drop']));
    }
    final limit = _biggestLimit(q);
    if (limit != null) return make(AskIntent.biggest, t: topic, at: shop?.needle, limit: limit);
    if (_has(q, ['bank charge', 'service fee'])) {
      final allTime = period == null && _has(q, ['total', 'all', 'ever']);
      return make(AskIntent.charges, allTime: allTime);
    }
    if (_has(q, ['transfer', 'own account', 'between my accounts', 'between accounts'])) return make(AskIntent.transfers);
    if (_has(q, ['which category', 'what category', 'top category', 'biggest category', 'spend the most', 'spent the most', 'most on'])) {
      return make(AskIntent.topCategory);
    }

    final incoming = _incomeIntent(q);
    final moneyWords = _has(q, ['spend', 'spent', 'much', 'total', 'pay', 'paid', 'many', 'often', 'sent', 'send']);
    if (incoming && shop != null) return make(AskIntent.moneyIn, at: shop.needle);
    if (!incoming && (topic != null || shop != null)) {
      // A shop we have never seen is only searched for when money was asked about.
      if (topic != null || moneyWords || shop!.known) return make(AskIntent.spent, t: topic, at: shop?.needle);
    }

    if (_has(q, ['from people'])) return make(AskIntent.fromPeople);
    if (_has(q, ['receive', 'received'])) return make(AskIntent.moneyIn);
    if (_has(q, ['salary', 'earned', 'earn', 'income'])) return make(AskIntent.earned);
    if (_has(q, ['money in', 'came in', 'come in'])) return make(AskIntent.moneyIn);
    if (_has(q, ['spend', 'spent', 'money out', 'spending'])) {
      // "on average" and similar are not totals, so don't answer with one.
      if (_has(q, ['average'])) return null;
      return make(AskIntent.spent);
    }
    if (_has(q, ['left over', 'closing balance', 'bank balance', 'how much do i have', 'how much money do i have'])) {
      return make(AskIntent.balance);
    }
    if (_has(q, ['biggest', 'which category'])) return make(AskIntent.topCategory);
    if (_has(q, ['need review', 'needs review', 'uncategor', 'dont recognise', 'doesnt recognise'])) {
      return make(AskIntent.review);
    }
    return null;
  }

  AssistantReply _followUp(
    AssistantQuery previous,
    String q,
    _Found found,
    AskTopic? topic,
    _Shop? shop,
    SpendingStore s,
    DateTime today,
  ) {
    var next = previous;
    var changed = false;

    if (found.mentions.isNotEmpty) {
      final period = _combine(q, found, today) ?? found.mentions.last.period;
      next = previous.intent == AskIntent.compare
          ? next.copyWith(period: period, against: _before(period))
          : next.copyWith(period: period, allTime: false);
      changed = true;
    }

    // A word we don't recognise after "what about" is treated as a shop name.
    var needle = shop?.needle;
    if (needle == null && topic == null && !changed && _amount(q) == null) {
      final words = _trimFillers(found.rest.split(' '));
      if (words.isNotEmpty && words.length <= 4) needle = words.join(' ');
    }

    if (topic != null || needle != null) {
      const filterable = {
        AskIntent.spent, AskIntent.biggest, AskIntent.compare, AskIntent.afford, AskIntent.average, AskIntent.count, //
      };
      var intent = next.intent;
      final keepsMoneyIn = intent == AskIntent.moneyIn && needle != null && topic == null;
      if (!filterable.contains(intent) && !keepsMoneyIn) intent = AskIntent.spent;
      next = AssistantQuery(
        intent,
        period: next.period,
        against: next.against,
        topic: topic,
        shop: needle,
        amount: next.amount,
        limit: next.limit,
        metric: intent == AskIntent.compare ? AskIntent.spent : next.metric,
      );
      changed = true;
    }

    final amount = _amount(q);
    if (amount != null && next.intent == AskIntent.afford) {
      next = next.copyWith(amount: amount);
      changed = true;
    }

    if (!changed) {
      return AssistantReply(
        'What should I change: the period, the category or the shop? For example "and last month?" or "what about transport?".',
        const ['And last month?', 'What about transport?'],
        query: previous,
      );
    }
    return _run(next, s, today);
  }

  bool _isCompare(String q, _Found found) {
    if (_has(q, ['compare', 'versus', ' vs '])) return true;
    return found.mentions.isNotEmpty && RegExp(r'\b(more|less)\b.*\bthan\b').hasMatch(q);
  }

  AssistantQuery _compareQuery(
    String q,
    _Found found,
    AskTopic? topic,
    String? shop,
    AskPeriod? inherited,
    SpendingStore s,
    DateTime today,
  ) {
    AskPeriod a, b;
    if (found.mentions.length >= 2) {
      final two = [found.mentions[0].period, found.mentions[1].period]..sort((x, y) => y.start!.compareTo(x.start!));
      a = two[0];
      b = two[1];
    } else if (found.mentions.length == 1) {
      final only = found.mentions.single;
      final lead = q.substring(0, only.at);
      if (RegExp(r'\b(than|to|with)\s*(in\s+)?$').hasMatch(lead)) {
        // "more than last month": the named period is the one compared against.
        b = only.period;
        a = _currentLike(b, today);
        if (a.start == b.start) b = _before(a);
      } else {
        a = only.period;
        b = _before(a);
      }
    } else {
      a = inherited ?? _monthPeriod(s.month);
      b = _before(a);
    }
    final metric = _has(q, ['bank charge', 'service fee'])
        ? AskIntent.charges
        : _incomeIntent(q)
            ? AskIntent.moneyIn
            : AskIntent.spent;
    return AssistantQuery(AskIntent.compare, period: a, against: b, topic: topic, shop: shop, metric: metric);
  }

  static int? _biggestLimit(String q) {
    if (q.contains('categor')) return null;
    final asked = RegExp(r'\b(biggest|largest|highest|top)\b.*\b(purchases?|transactions?|payments?|expenses?|buys?|spends?)\b')
            .hasMatch(q) ||
        q.contains('most expensive');
    if (!asked) return null;
    final n = RegExp(r'\btop\s+(\d{1,2})\b|\b(\d{1,2})\s+(?:biggest|largest|highest|most)\b').firstMatch(q);
    if (n != null) return int.parse(n.group(1) ?? n.group(2)!).clamp(1, 20);
    return RegExp(r'\b(purchases|transactions|payments|expenses|buys|spends)\b').hasMatch(q) ? 5 : 1;
  }

  // ---- Answers ------------------------------------------------------------

  AssistantReply _run(AssistantQuery query, SpendingStore s, DateTime today) => switch (query.intent) {
        AskIntent.spent => query.shop != null
            ? _mentioned(query, s, today)
            : query.topic != null
                ? _topicSpend(query, s, today)
                : _spent(query, s, today),
        AskIntent.moneyIn => query.shop != null ? _moneyFrom(query, s, today) : _moneyIn(query, s, today),
        AskIntent.fromPeople => _fromPeople(query, s, today),
        AskIntent.earned => _earned(query, s, today),
        AskIntent.charges => _charges(query, s, today),
        AskIntent.transfers => _transfers(query, s, today),
        AskIntent.biggest => _biggest(query, s, today),
        AskIntent.compare => _compare(query, s, today),
        AskIntent.topCategory => _top(query, s, today),
        AskIntent.trend => _trend(query, s, today),
        AskIntent.budget => _budget(query, s, today),
        AskIntent.afford => _afford(query, s, today),
        AskIntent.balance => _balance(query, s, today),
        AskIntent.review => _review(query, s),
        AskIntent.average => _average(query, s),
        AskIntent.count => _count(query, s, today),
        AskIntent.why => _why(query, s),
        AskIntent.savings => _savings(query, s),
        AskIntent.bills => _bills(query, s),
        AskIntent.cut => _cut(query, s),
      };

  AssistantReply _spent(AssistantQuery query, SpendingStore s, DateTime today) {
    final p = _resolve(query.period, s, today);
    if (p.isEmpty) return _empty(p, query, s);
    final out = _out(p.lines);
    final charges = _out(p.lines, (t) => t.type == TxnType.charge);
    return _ok(
      '${p.opening} you spent ${pula(out.sum)} across ${out.count} transaction${_s(out.count)}. '
      'That is ${pula(out.sum - charges.sum)} of spending plus ${pula(charges.sum)} of bank charges. '
      'Transfers between your own accounts are not included.',
      const ['And the month before?', 'And the biggest purchases?', 'Which category did I spend the most on?'],
      p,
      query,
      [ProofSection('Money out ${p.within}', out.lines)],
    );
  }

  AssistantReply _moneyIn(AssistantQuery query, SpendingStore s, DateTime today) {
    final p = _resolve(query.period, s, today);
    if (p.isEmpty) return _empty(p, query, s);
    final earned = _in(p.lines, (t) => t.cat == Cat.income);
    final people = _in(p.lines, (t) => t.cat == Cat.received);
    return _ok(
      '${p.opening}, ${pula(earned.sum + people.sum)} came in. '
      '${pula(earned.sum)} is income (salary and similar) and ${pula(people.sum)} is from people. '
      'Transfers from your own accounts are not included.',
      const ['And the month before?', 'And how much did I spend?'],
      p,
      query,
      [ProofSection('Income', earned.lines), ProofSection('From people', people.lines)],
    );
  }

  AssistantReply _moneyFrom(AssistantQuery query, SpendingStore s, DateTime today) {
    final p = _resolve(query.period, s, today);
    if (p.isEmpty) return _empty(p, query, s);
    final needle = query.shop!;
    final hit = _in(p.lines, (t) => t.type == TxnType.income && _textHas(t, needle));
    return _ok(
      hit.count == 0
          ? '${p.opening}, no money coming in has "$needle" in the bank description or the name.'
          : '${p.opening}, money in from transactions mentioning "$needle" is ${pula(hit.sum)} (${hit.count}).',
      const ['And the month before?'],
      p,
      query,
      [ProofSection('Money in matching "$needle"', hit.lines)],
    );
  }

  AssistantReply _fromPeople(AssistantQuery query, SpendingStore s, DateTime today) {
    final p = _resolve(query.period, s, today);
    if (p.isEmpty) return _empty(p, query, s);
    final earned = _in(p.lines, (t) => t.cat == Cat.income);
    final people = _in(p.lines, (t) => t.cat == Cat.received);
    return _ok(
      '${p.opening}, ${pula(people.sum)} is saved as money from people (${people.count} transaction${_s(people.count)}). '
      'Salary and other income are separate: ${pula(earned.sum)}.',
      const ['And the month before?', 'And how much did I earn?'],
      p,
      query,
      [ProofSection('From people', people.lines)],
    );
  }

  AssistantReply _earned(AssistantQuery query, SpendingStore s, DateTime today) {
    final p = _resolve(query.period, s, today);
    if (p.isEmpty) return _empty(p, query, s);
    final earned = _in(p.lines, (t) => t.cat == Cat.income);
    final regular = _in(p.lines, (t) => s.isRegularIncome(t));
    return _ok(
      '${p.opening}, income saved on your transactions is ${pula(earned.sum)} (${earned.count} transaction${_s(earned.count)}). '
      '${pula(regular.sum)} of that is from payers seen in at least two months. '
      'Money from people is not included.',
      const ['And the month before?', 'And how much did I receive?'],
      p,
      query,
      [ProofSection('Income ${p.within}', earned.lines)],
    );
  }

  AssistantReply _charges(AssistantQuery query, SpendingStore s, DateTime today) {
    bool isCharge(Txn t) => t.type == TxnType.charge;
    if (query.allTime) {
      final all = _out(_lines(s.txns), isCharge);
      final view = _resolve(null, s, today);
      final here = _out(view.lines, isCharge);
      final extra = view.lines.length == _lines(s.txns).length ? '' : ' ${view.opening} alone it is ${pula(here.sum)}.';
      return AssistantReply(
        'Bank charges saved across every statement: ${pula(all.sum)} (${all.count} transaction${_s(all.count)}).$extra '
        'This is the charge category, not a second copy of fees printed on the statement summary.',
        const ['What about last month?'],
        query: query,
        proof: _proof([ProofSection('All bank charges', all.lines)]),
      );
    }
    final p = _resolve(query.period, s, today);
    if (p.isEmpty) return _empty(p, query, s);
    final charges = _out(p.lines, isCharge);
    return _ok(
      'Bank charges ${p.within}: ${pula(charges.sum)} across ${charges.count} transaction${_s(charges.count)}.',
      const ['And the month before?', 'What are my total bank charges?'],
      p,
      query,
      [ProofSection('Bank charges ${p.within}', charges.lines)],
    );
  }

  AssistantReply _topicSpend(AssistantQuery query, SpendingStore s, DateTime today) {
    final p = _resolve(query.period, s, today);
    if (p.isEmpty) return _empty(p, query, s);
    final topic = query.topic!;
    final hit = _out(p.lines, topic.matches);
    final lines = <String>[
      '${topic.label} ${p.within}: ${pula(hit.sum)} across ${hit.count} transaction${_s(hit.count)}.',
    ];
    if (topic.subOnly && topic.cat != null) {
      final parent = _out(p.lines, (t) => t.cat == topic.cat);
      if ((parent.sum - hit.sum).abs() > 0.009) {
        lines.add(
          'All ${topic.cat!.label} in that period is ${pula(parent.sum)}. '
          'Other ${topic.cat!.label} subcategories are not included in ${topic.label}.',
        );
      }
    } else if (topic.cat != null) {
      final breakdown = _subBreakdown(p.lines, topic.cat!);
      if (breakdown.isNotEmpty) lines.add(breakdown);
    }
    lines.add('Each amount is counted once, under its saved category or split.');
    return _ok(
      lines.join(' '),
      const ['And the month before?', 'What about transport?'],
      p,
      query,
      [ProofSection('${topic.label} ${p.within}', hit.lines)],
    );
  }

  AssistantReply _mentioned(AssistantQuery query, SpendingStore s, DateTime today) {
    final p = _resolve(query.period, s, today);
    if (p.isEmpty) return _empty(p, query, s);
    final needle = query.shop!;
    final topic = query.topic;
    final hit = _out(p.lines, (t) => _textHas(t, needle) && (topic == null || topic.matches(t)));
    final what = topic == null ? '' : '${topic.label} ';
    if (hit.count == 0) {
      return _ok(
        'No ${what}spending transaction ${p.within} has "$needle" in the bank description or the name. '
        "I won't file it under a category it wasn't saved as.",
        const ['And the month before?'],
        p,
        query,
      );
    }
    final byCat = <Cat, double>{};
    for (final l in hit.lines) {
      byCat[l.part.cat] = (byCat[l.part.cat] ?? 0) - l.part.amount;
    }
    final parts = byCat.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final split = parts.map((e) => '${e.key.label} ${pula(e.value)}').join(', ');
    return _ok(
      '${what.isEmpty ? 'Transactions' : '${what}transactions'} ${p.within} whose description mentions "$needle": '
      '${pula(hit.sum)} (${hit.count}). Saved categories: $split. The same merchant is not forced into one category.',
      const ['And the month before?', 'And the biggest purchases?'],
      p,
      query,
      [ProofSection('Matching "$needle" ${p.within}', hit.lines)],
    );
  }

  AssistantReply _biggest(AssistantQuery query, SpendingStore s, DateTime today) {
    final p = _resolve(query.period, s, today);
    if (p.isEmpty) return _empty(p, query, s);
    final topic = query.topic, needle = query.shop;
    final hit = _out(
      p.lines,
      (t) => t.cat != Cat.charges && (topic == null || topic.matches(t)) && (needle == null || _textHas(t, needle)),
    );
    // Splits of one payment are ranked together as that payment.
    final byTxn = Map<Txn, List<ProofLine>>.identity();
    for (final l in hit.lines) {
      byTxn.putIfAbsent(l.txn, () => []).add(l);
    }
    double total(List<ProofLine> l) => l.fold(0.0, (a, e) => a - e.part.amount);
    final ranked = byTxn.values.toList()..sort((a, b) => total(b).compareTo(total(a)));
    final shown = ranked.take(query.limit).toList();
    final filter = '${topic == null ? '' : ' in ${topic.label}'}${needle == null ? '' : ' matching "$needle"'}';
    if (shown.isEmpty) {
      return _ok('No payments$filter are saved ${p.within}.', const ['And the month before?'], p, query);
    }
    String row(List<ProofLine> l) {
      final t = l.first.txn;
      final cats = l.map((e) => e.part.cat.label).toSet().join(' + ');
      return '${pula(total(l))} — ${t.name}, ${shortDate(t.date)} ${t.date.year} ($cats)';
    }

    final text = shown.length == 1
        ? 'Your biggest payment$filter ${p.within} was ${row(shown.single)}.'
        : 'Your ${shown.length} biggest payments$filter ${p.within}:\n'
            '${[for (var i = 0; i < shown.length; i++) '${i + 1}. ${row(shown[i])}'].join('\n')}';
    return _ok(
      '$text\nBank charges and transfers between your own accounts are left out.',
      const ['And the month before?'],
      p,
      query,
      [ProofSection('Biggest payments ${p.within}', [for (final l in shown) ...l])],
    );
  }

  AssistantReply _compare(AssistantQuery query, SpendingStore s, DateTime today) {
    final a = _resolve(query.period, s, today);
    final b = _resolve(query.against, s, today);
    for (final p in [a, b]) {
      if (!p.known) {
        return AssistantReply(
          "I can't compare ${a.label} with ${b.label}: ${p.emptyNote} I won't treat missing statements as zero.",
          suggestedQuestions(s),
          query: query,
        );
      }
    }
    final topic = query.topic, needle = query.shop;
    final moneyIn = query.metric == AskIntent.moneyIn;
    bool match(Txn t) =>
        (query.metric != AskIntent.charges || t.type == TxnType.charge) &&
        (topic == null || topic.matches(t)) &&
        (needle == null || _textHas(t, needle));
    final x = moneyIn ? _in(a.lines, match) : _out(a.lines, match);
    final y = moneyIn ? _in(b.lines, match) : _out(b.lines, match);
    final subject = moneyIn
        ? 'Money in'
        : query.metric == AskIntent.charges
            ? 'Bank charges'
            : '${topic?.label ?? 'Spending'}${needle == null ? '' : ' matching "$needle"'}';
    final diff = x.sum - y.sum;
    final pct = y.sum > 0.009 ? ' (${(diff.abs() / y.sum * 100).round()}%)' : '';
    final verdict = diff.abs() < 0.01
        ? 'They are the same.'
        : '${a.label} is ${pula(diff.abs())}$pct ${diff > 0 ? 'higher' : 'lower'} than ${b.label}.';
    final notes = [
      for (final p in [a, b])
        if (p.note != null) '${p.label}: ${p.note}',
    ];
    return AssistantReply(
      '$subject: ${pula(x.sum)} ${a.within} and ${pula(y.sum)} ${b.within}. $verdict'
      '${notes.isEmpty ? '' : '\n${notes.join('\n')}'}',
      const ['What about transport?', 'Which category has increased the most?'],
      query: query,
      proof: _proof([ProofSection(a.label, x.lines), ProofSection(b.label, y.lines)]),
    );
  }

  AssistantReply _transfers(AssistantQuery query, SpendingStore s, DateTime today) {
    final p = _resolve(query.period, s, today);
    if (p.isEmpty) return _empty(p, query, s);
    final moved = p.lines.where((l) => l.part.type == TxnType.transfer);
    final out = moved.where((l) => l.part.amount < 0).toList();
    final inn = moved.where((l) => l.part.amount > 0).toList();
    double sum(List<ProofLine> l) => l.fold(0.0, (a, e) => a + e.part.amount.abs());
    return _ok(
      '${p.opening}, ${pula(sum(out))} moved to your own accounts (${out.length}) and ${pula(sum(inn))} came back from them (${inn.length}). '
      'These are not counted as spending or income.',
      const ['And the month before?', 'And how much did I spend?'],
      p,
      query,
      [ProofSection('To your own accounts', out), ProofSection('Back from your own accounts', inn)],
    );
  }

  AssistantReply _trend(AssistantQuery query, SpendingStore s, DateTime today) {
    final down = query.down;
    final months = s.months;
    if (months.length < 2) {
      return AssistantReply(
        "Only one month is saved, so I can't compare categories. I won't guess a trend.",
        suggestedQuestions(s),
      );
    }
    final asked = query.period;
    if (asked != null && !asked.isMonth) {
      return AssistantReply(
        'I compare category changes by whole month. Name a month, for example "in ${monthLong(months.first)}".',
        ['Which category has increased the most in ${monthLong(months.first)}?'],
      );
    }
    final current = asked?.start ?? months.first;
    final prev = DateTime(current.year, current.month - 1);
    bool saved(DateTime m) => months.any((x) => x.year == m.year && x.month == m.month);
    for (final m in [current, prev]) {
      if (!saved(m)) {
        return AssistantReply(
          "I don't have ${monthYear(m)} saved, so I can't say what changed from ${monthYear(prev)} to ${monthYear(current)}.",
          suggestedQuestions(s),
        );
      }
    }
    final a = s.categorySpendFor(current);
    final b = s.categorySpendFor(prev);
    final deltas = <Cat, double>{
      for (final c in {...a.keys, ...b.keys}) c: (a[c] ?? 0) - (b[c] ?? 0),
    };
    final picked = deltas.entries.where((e) => down ? e.value < -0.009 : e.value > 0.009).toList()
      ..sort((x, y) => down ? x.value.compareTo(y.value) : y.value.compareTo(x.value));
    final fair = s.coversMonth(current) && s.coversMonth(prev);
    final caveat = fair ? '' : ' One of those months is only partly in the statements, so this is only what was saved.';
    if (picked.isEmpty) {
      return AssistantReply(
        'No category ${down ? 'decreased' : 'increased'} from ${monthYear(prev)} to ${monthYear(current)}.$caveat',
        suggestedQuestions(s),
        query: query,
      );
    }
    final top = picked.first;
    final tied = picked.where((e) => (e.value - top.value).abs() < 0.01).toList();
    final ties = tied.map((e) => e.key.label).join(' and ');
    final before = b[top.key] ?? 0;
    final after = a[top.key] ?? 0;
    final pct = before > 0.009 ? ' (${((after - before).abs() / before * 100).round()}%)' : '';
    List<ProofLine> inMonth(DateTime m) => _out(_lines(s.txnsIn(m)), (t) => t.cat == top.key).lines;
    return AssistantReply(
      '$ties ${down ? 'fell' : 'rose'} the most, from ${pula(before)} in ${monthYear(prev)} to ${pula(after)} in ${monthYear(current)}$pct.$caveat',
      ['How much did I spend on ${top.key.label} in ${monthLong(current)}?'],
      query: query,
      proof: _proof([
        ProofSection('${top.key.label}, ${monthYear(current)}', inMonth(current)),
        ProofSection('${top.key.label}, ${monthYear(prev)}', inMonth(prev)),
      ]),
    );
  }

  AssistantReply _budget(AssistantQuery query, SpendingStore s, DateTime today) {
    if (s.budgets.isEmpty && !s.hasPlan) {
      return const AssistantReply(
        "You haven't saved a budget, so I can't say what's left. I won't invent a limit.",
        ['How much did I spend this month?'],
      );
    }
    final asked = query.period;
    if (asked != null && !asked.isMonth) {
      return AssistantReply(
        'Budgets are monthly, so I check them against a whole month.',
        ['How much of my budget is left in ${monthLong(s.month)}?'],
      );
    }
    final p = _resolve(asked, s, today);
    if (p.isEmpty) return _empty(p, query, s);
    final span = p.oneMonth ? 1 : s.periodMonths;
    final out = _out(p.lines);
    final lines = <String>[];
    if (s.hasPlan) {
      final allowance = (s.plannedIncome ?? 0) * span;
      final left = allowance - out.sum;
      lines.add(
        'Your planned income is ${pula(s.plannedIncome ?? 0)} a month'
        '${span == 1 ? '' : ' × $span months, so ${pula(allowance)} for this view'}. '
        'After money out ${p.within}, ${pula(left)} of that plan is left. '
        'That is not the cash in the account.',
      );
    }
    if (s.budgets.isNotEmpty) {
      final rows = <String>[];
      var unused = 0.0;
      for (final e in s.budgets.entries) {
        final spent = _out(p.lines, (t) => t.cat == e.key).sum;
        final cap = e.value * span;
        final left = cap - spent;
        unused += left;
        rows.add('${e.key.label}: ${pula(spent)} of ${pula(cap)} used, ${pula(left)} left');
      }
      lines.add(
        'Category limits for ${p.label}: unused allowance adds up to ${pula(unused)}. '
        "Don't add that to the income-plan figure — the limits are already part of the plan.",
      );
      lines.add('${rows.join('. ')}.');
    }
    return _ok(
      lines.join(' '),
      const ['Can I afford to spend P500 on shoes?'],
      p,
      query,
      [ProofSection('Money out ${p.within}', out.lines)],
    );
  }

  AssistantReply _afford(AssistantQuery query, SpendingStore s, DateTime today) {
    final amount = query.amount;
    if (amount == null) {
      return const AssistantReply(
        'Tell me the amount in pula, for example "Can I afford P500 on shoes?". I won\'t pick a number for you.',
        ['Can I afford to spend P500 on shoes?'],
      );
    }
    // Limits are monthly, so this is always checked against one month.
    final asked = query.period;
    final month = asked?.end ?? s.month;
    final p = _resolve(_monthPeriod(month), s, today);
    if (p.isEmpty) return _empty(p, query, s);
    final lines = <String>[
      'Checking ${pula(amount)} against ${p.label}. This does not read a live bank balance.',
    ];
    final needle = query.shop;
    if (needle != null) {
      final hit = _out(p.lines, (t) => _textHas(t, needle));
      lines.add(
        hit.count == 0
            ? 'No saved transaction mentions "$needle".'
            : 'Already spent where the description mentions "$needle": ${pula(hit.sum)} (${hit.count}).',
      );
    }
    final cat = query.topic?.cat;
    if (cat != null && s.budgets.containsKey(cat)) {
      final limit = s.budgets[cat]!;
      final spent = _out(p.lines, (t) => t.cat == cat).sum;
      final left = limit - spent;
      final fits = left + 0.009 >= amount;
      lines.add(
        '${cat.label} budget is ${pula(limit)} a month, ${pula(spent)} used ${p.within}, ${pula(left)} left. '
        '${fits ? 'Yes — ${pula(amount)} fits in that leftover budget.' : 'No — ${pula(amount)} is more than the ${pula(left)} left in ${cat.label}.'}',
      );
    } else if (cat != null) {
      lines.add("There is no saved ${cat.label} budget, so I can't judge ${pula(amount)} against a limit.");
    } else {
      lines.add(
        "That isn't a saved category, so I have not picked a budget for it. "
        'Name one if you want that limit checked — for example, "Can I afford P500 on shopping?".',
      );
    }
    final incoming = _in(p.lines, (t) => t.type == TxnType.income);
    final outgoing = _out(p.lines);
    final pocket = incoming.sum - outgoing.sum;
    lines.add(
      'Money in minus money out ${p.within} is ${pula(pocket)}. '
      '${pocket + 0.009 >= amount ? '${pula(amount)} is within that leftover.' : '${pula(amount)} is more than that leftover.'} '
      'Leftover is not the account balance.',
    );
    return _ok(
      lines.join(' '),
      const ['What about P200?', 'How much money do I have left in my budget?'],
      p,
      query,
      [ProofSection('Money in', incoming.lines), ProofSection('Money out', outgoing.lines)],
    );
  }

  AssistantReply _balance(AssistantQuery query, SpendingStore s, DateTime today) {
    final st = s.latestStatement;
    final closing = st?.closingBalance;
    final p = _resolve(query.period, s, today);
    final incoming = _in(p.lines, (t) => t.type == TxnType.income);
    final outgoing = _out(p.lines);
    final lines = <String>[];
    if (closing == null) {
      lines.add("The latest statement has no closing balance saved, so I can't say what is in the account.");
    } else {
      final tail = st?.accountTail;
      final end = st?.periodEnd;
      lines.add(
        'The latest uploaded statement closes at ${pula(closing)}'
        '${tail == null ? '' : ' for account •••• $tail'}'
        '${end == null ? '' : ' on ${shortDate(end)} ${end.year}'}. '
        'Nothing after that statement is in bbt.',
      );
    }
    if (p.isEmpty) return AssistantReply('${lines.join(' ')} ${p.emptyNote}', suggestedQuestions(s));
    lines.add('${p.opening}, money in minus money out is ${pula(incoming.sum - outgoing.sum)}. That is not a new balance.');
    return _ok(
      lines.join(' '),
      const ['And how much did I spend?'],
      p,
      query,
      [ProofSection('Money in', incoming.lines), ProofSection('Money out', outgoing.lines)],
    );
  }

  AssistantReply _top(AssistantQuery query, SpendingStore s, DateTime today) {
    final p = _resolve(query.period, s, today);
    if (p.isEmpty) return _empty(p, query, s);
    final out = _out(p.lines);
    final totals = <Cat, double>{};
    for (final l in out.lines) {
      totals[l.part.cat] = (totals[l.part.cat] ?? 0) - l.part.amount;
    }
    if (totals.isEmpty) return _ok('No spending is saved ${p.within}.', suggestedQuestions(s), p, query);
    final ranked = totals.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final top = ranked.first;
    final share = out.sum <= 0 ? 0 : (top.value / out.sum * 100).round();
    final rest = ranked.take(3).map((e) => '${e.key.label} ${pula(e.value)}').join(', ');
    return _ok(
      'Biggest category ${p.within} is ${top.key.label} at ${pula(top.value)} ($share% of money out). Top: $rest.',
      const ['And the month before?', 'Which category has increased the most?'],
      p,
      query,
      [ProofSection('${top.key.label} ${p.within}', _out(p.lines, (t) => t.cat == top.key).lines)],
    );
  }

  AssistantReply _review(AssistantQuery query, SpendingStore s) {
    final n = s.needsReview;
    if (n == 0) {
      return const AssistantReply(
        'Nothing spending-related is sitting in Other with no category source. I only count what is already saved.',
        ['How much did I spend this month?'],
      );
    }
    final waiting = s.txns.where((t) => t.amount < 0 && t.source == CatSource.none && (t.splits == null || t.splits!.isEmpty));
    return AssistantReply(
      "$n spending transaction${_s(n)} ${n == 1 ? 'is' : 'are'} still Other, with no rule or correction saved. "
      "Home → Review opens them. I won't assign categories from here.",
      const ['How much did I spend this month?'],
      query: query,
      proof: _proof([ProofSection('Waiting for review', _lines(waiting))]),
    );
  }

  AssistantReply _help(SpendingStore s) => AssistantReply(
        s.hasData
            ? 'I answer from the ${s.txns.length} saved transaction${_s(s.txns.length)} and your budgets. I don\'t estimate. '
                'You can name dates or a shop, then follow up with "and last month?".'
            : 'Upload a statement, then ask about spending, income, a category, charges, or your budget.',
        suggestedQuestions(s),
      );

  AssistantReply _unknown(SpendingStore s) => AssistantReply(
        "I don't have a saved figure for that, and I won't guess. Ask about spending, income, a category or shop, "
        'your biggest purchases, a comparison, bank charges, the budget, or whether an amount fits.',
        suggestedQuestions(s),
      );

  AssistantReply _ok(String text, List<String> prompts, _Resolved p, AssistantQuery query,
          [List<ProofSection> proof = const []]) =>
      AssistantReply(p.note == null ? text : '$text ${p.note}', prompts, query: query, proof: _proof(proof));

  AssistantReply _empty(_Resolved p, AssistantQuery query, SpendingStore s) {
    final latest = s.months.first;
    return AssistantReply(
      p.emptyNote!,
      ['What about ${monthYear(latest)}?'],
      query: query,
    );
  }

  static List<ProofSection> _proof(List<ProofSection> sections) =>
      [for (final s in sections) if (s.lines.isNotEmpty) s];

  // ---- Period -------------------------------------------------------------

  /// Gathers the transactions for a period and says how much of it the
  /// statements actually cover. No period means the one selected in the app.
  _Resolved _resolve(AskPeriod? period, SpendingStore s, DateTime today) {
    if (period == null) {
      final label = s.periodLabel.isEmpty ? 'the selected period' : s.periodLabel;
      return _Resolved(label, 'in $label', _lines(s.monthTxns), oneMonth: !s.allMonths || !s.isMultiMonth);
    }
    final start = period.start!, end = period.end!;
    final lines = _lines(s.txns.where((t) {
      final d = _day(t.date);
      return !d.isBefore(start) && !d.isAfter(end);
    }));

    final until = end.isAfter(today) ? today : end;
    final covered = <(DateTime, DateTime)>[
      for (final (a, b) in _coverage(s))
        if (!a.isAfter(until) && !b.isBefore(start)) (a.isAfter(start) ? a : start, b.isBefore(until) ? b : until),
    ];
    final complete = covered.length == 1 && covered.single.$1 == start && covered.single.$2 == until;
    final coverNote = complete || covered.isEmpty
        ? null
        : 'Your statements only cover ${covered.map((c) => _dates(c.$1, c.$2)).join(' and ')} of that period.';

    String? emptyNote;
    if (period.missing != null) {
      emptyNote = period.missing;
    } else if (lines.isEmpty) {
      final last = s.txns.first.date;
      emptyNote = 'No transactions are saved ${period.within}.'
          '${coverNote == null ? '' : ' $coverNote'}'
          '${start.isAfter(last) ? ' The latest one I have is ${shortDate(last)} ${last.year}.' : ''}';
    }
    final notes = [if (period.note != null) period.note!, if (coverNote != null) coverNote];
    return _Resolved(
      period.label,
      period.within,
      lines,
      oneMonth: period.isMonth,
      note: notes.isEmpty ? null : notes.join(' '),
      emptyNote: emptyNote,
      known: period.missing == null && (lines.isNotEmpty || covered.isNotEmpty),
    );
  }

  /// Date ranges covered by statements, oldest first and merged. Falls back to
  /// the first and last transaction when statement dates are not saved.
  List<(DateTime, DateTime)> _coverage(SpendingStore s) {
    final dated = s.statements.every((st) => st.periodStart != null && st.periodEnd != null);
    if (s.statements.isEmpty || !dated) {
      return s.txns.isEmpty ? [] : [(_day(s.txns.last.date), _day(s.txns.first.date))];
    }
    final ranges = [for (final st in s.statements) (_day(st.periodStart!), _day(st.periodEnd!))]
      ..sort((a, b) => a.$1.compareTo(b.$1));
    final merged = <(DateTime, DateTime)>[ranges.first];
    for (final r in ranges.skip(1)) {
      final last = merged.last;
      if (!r.$1.isAfter(_addDays(last.$2, 1))) {
        merged[merged.length - 1] = (last.$1, r.$2.isAfter(last.$2) ? r.$2 : last.$2);
      } else {
        merged.add(r);
      }
    }
    return merged;
  }

  /// Finds every period named in the question. [_Found.rest] is the question
  /// with those words blanked out, so dates are never mistaken for shop names.
  _Found _findPeriods(String q, SpendingStore s, DateTime today) {
    final found = <_Mention>[];
    var rest = q;
    void scan(String pattern, AskPeriod? Function(RegExpMatch m) build) {
      for (final m in RegExp(pattern).allMatches(rest).toList()) {
        final p = build(m);
        if (p == null) continue;
        found.add(_Mention(m.start, m.end, p));
        rest = rest.replaceRange(m.start, m.end, ' ' * (m.end - m.start));
      }
    }

    const mon = '(january|february|march|april|may|june|july|august|september|october|november|december|'
        'jan|feb|mar|apr|jun|jul|aug|sept|sep|oct|nov|dec)';
    const nth = r'(?:st|nd|rd|th)?';
    const year = r'(?:\s+(20\d{2}))?';
    int number(String name) => _monthKeys.indexOf(name.substring(0, 3)) + 1;

    AskPeriod? day(String d, String name, String? y) {
      final month = number(name);
      final yr = y == null ? _yearFor(month, s, today) : int.parse(y);
      final date = DateTime(yr, month, int.parse(d));
      return date.month == month ? _rangePeriod(date, date) : null;
    }

    // "between 3 and 10 november"
    scan('\\b(?:between|from)\\s+(\\d{1,2})$nth\\s+(?:and|to|until)\\s+(\\d{1,2})$nth\\s+(?:of\\s+)?$mon\\b$year', (m) {
      final a = day(m[1]!, m[3]!, m[4]), b = day(m[2]!, m[3]!, m[4]);
      return a == null || b == null || b.start!.isBefore(a.start!) ? null : _rangePeriod(a.start!, b.end!);
    });
    // "5 november", then "november 5"
    scan('(?<!top )\\b(\\d{1,2})$nth\\s+(?:of\\s+)?$mon\\b$year', (m) => day(m[1]!, m[2]!, m[3]));
    scan('\\b$mon\\s+(\\d{1,2})$nth\\b$year', (m) => day(m[2]!, m[1]!, m[3]));

    final monday = _addDays(today, 1 - today.weekday);
    scan(r'\btoday\b', (_) => _rangePeriod(today, today, name: 'today'));
    scan(r'\byesterday\b', (_) => _rangePeriod(_addDays(today, -1), _addDays(today, -1), name: 'yesterday'));
    scan(r'\bthis week\b', (_) => _rangePeriod(monday, _addDays(monday, 6)));
    scan(r'\b(?:last|previous) week\b', (_) => _rangePeriod(_addDays(monday, -7), _addDays(monday, -1)));
    scan(r'\bpast week\b', (_) => _rangePeriod(_addDays(today, -6), today));
    scan(r'\bpast month\b', (_) => _rangePeriod(_addDays(today, -29), today));
    scan(r'\b(?:last|past|previous)\s+(\d{1,3}|two|three|four|five|six)\s+(day|week|month)s?\b', (m) {
      final n = int.tryParse(m[1]!) ?? const {'two': 2, 'three': 3, 'four': 4, 'five': 5, 'six': 6}[m[1]]!;
      if (n < 1) return null;
      if (m[2] == 'month') {
        return _rangePeriod(DateTime(today.year, today.month - n), DateTime(today.year, today.month, 0));
      }
      return _rangePeriod(_addDays(today, 1 - n * (m[2] == 'week' ? 7 : 1)), today);
    });
    scan(r'\b(?:this|current) month\b', (_) => _monthPeriod(today));
    scan(r'\b(?:last|previous) month\b', (_) => _monthPeriod(DateTime(today.year, today.month - 1)));
    scan(r'\bthis year\b', (_) => _rangePeriod(DateTime(today.year), DateTime(today.year, 12, 31)));
    scan(r'\blast year\b', (_) => _rangePeriod(DateTime(today.year - 1), DateTime(today.year - 1, 12, 31)));

    scan('\\b$mon\\b$year', (m) {
      final name = m[1]!;
      // "may" is usually the verb, so it needs a clue that the month is meant.
      if (name == 'may' && m[2] == null) {
        final before = m.input.substring(0, m.start);
        if (!RegExp(r'\b(in|during|for|since|from|to|between|and|vs|versus|than|compare|about)\s+$').hasMatch(before)) {
          return null;
        }
      }
      final month = number(name);
      if (m[2] != null) return _monthPeriod(DateTime(int.parse(m[2]!), month));
      final hits = s.months.where((x) => x.month == month).toList();
      if (hits.isEmpty) {
        final p = _monthPeriod(DateTime(_yearFor(month, s, today), month));
        final long = monthLong(p.start!);
        return AskPeriod(long, 'in $long', start: p.start, end: p.end, isMonth: true, missing: 'None of your statements include $long.');
      }
      final p = _monthPeriod(hits.first); // newest first
      return hits.length == 1
          ? p
          : AskPeriod(p.label, p.within,
              start: p.start,
              end: p.end,
              isMonth: true,
              note: 'More than one ${monthLong(hits.first)} is saved; this is ${p.label}. Name the year for another.');
    });

    found.sort((a, b) => a.at.compareTo(b.at));
    return _Found(found, rest.replaceAll(RegExp(r'\s+'), ' ').trim());
  }

  /// One period for the whole question, or null when two were named and it
  /// isn't clear how they join.
  AskPeriod? _combine(String q, _Found found, DateTime today) {
    final m = found.mentions;
    final first = m.first;
    if (m.length == 1) {
      if (RegExp(r'\bsince\s+$').hasMatch(q.substring(0, first.at))) {
        var from = first.period.start!;
        if (from.isAfter(today)) from = DateTime(from.year - 1, from.month, from.day);
        return _rangePeriod(from, today);
      }
      return first.period;
    }
    if (m.length != 2) return null;
    var a = m[0].period;
    final b = m[1].period;
    final between = q.substring(m[0].end, m[1].at).trim();
    final lead = q.substring(0, m[0].at);
    final isRange = between == 'to' || between == 'until' || (between == 'and' && RegExp(r'\bbetween\s+$').hasMatch(lead));
    final adjacent = between == 'and' && _addDays(a.end!, 1) == b.start;
    if (!isRange && !adjacent) return null;
    var from = a.start!;
    // "from October to January" starts in the year before.
    if (from.isAfter(b.end!)) from = DateTime(from.year - 1, from.month, from.day);
    return from.isAfter(b.end!) ? null : _rangePeriod(from, b.end!);
  }

  static int _yearFor(int month, SpendingStore s, DateTime today) {
    for (final m in s.months) {
      if (m.month == month) return m.year;
    }
    return month > today.month ? today.year - 1 : today.year;
  }

  static AskPeriod _monthPeriod(DateTime m) {
    final start = DateTime(m.year, m.month), end = DateTime(m.year, m.month + 1, 0);
    final label = monthYear(start);
    return AskPeriod(label, 'in $label', start: start, end: end, isMonth: true);
  }

  static AskPeriod _rangePeriod(DateTime start, DateTime end, {String? name}) {
    if (start.day == 1 && end == DateTime(start.year, start.month + 1, 0)) return _monthPeriod(start);
    if (start == end) {
      final date = '${shortDate(start)} ${start.year}';
      final label = name == null ? date : '$name ($date)';
      return AskPeriod(label, name == null ? 'on $label' : label, start: start, end: end);
    }
    final label = _dates(start, end);
    final from = start.year == end.year ? shortDate(start) : '${shortDate(start)} ${start.year}';
    return AskPeriod(label, 'from $from to ${shortDate(end)} ${end.year}', start: start, end: end);
  }

  static AskPeriod _before(AskPeriod p) {
    final start = p.start!, end = p.end!;
    if (p.isMonth) return _monthPeriod(DateTime(start.year, start.month - 1));
    final wholeMonths = start.day == 1 && _addDays(end, 1).day == 1;
    if (wholeMonths) {
      final n = (end.year - start.year) * 12 + end.month - start.month + 1;
      return _rangePeriod(DateTime(start.year, start.month - n), _addDays(start, -1));
    }
    final days = DateTime.utc(end.year, end.month, end.day)
            .difference(DateTime.utc(start.year, start.month, start.day))
            .inDays +
        1;
    return _rangePeriod(_addDays(start, -days), _addDays(start, -1));
  }

  /// The period of the same kind that includes today, or the one following [p].
  static AskPeriod _currentLike(AskPeriod p, DateTime today) {
    if (p.isMonth) return _monthPeriod(today);
    final start = _addDays(p.end!, 1);
    final days = DateTime.utc(p.end!.year, p.end!.month, p.end!.day)
        .difference(DateTime.utc(p.start!.year, p.start!.month, p.start!.day))
        .inDays;
    return _rangePeriod(start, _addDays(start, days));
  }

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);
  static DateTime _addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);

  static String _dates(DateTime a, DateTime b) {
    if (a == b) return '${shortDate(a)} ${a.year}';
    final from = a.year == b.year ? shortDate(a) : '${shortDate(a)} ${a.year}';
    return '$from – ${shortDate(b)} ${b.year}';
  }

  // ---- Matching -----------------------------------------------------------

  AskTopic? _topic(String q, SpendingStore s) {
    if (_phrase(q, 'from people')) return null;

    // Longest phrase wins, so "cash withdrawal" stays that subcategory and
    // "Shopping" stays the whole category rather than a sub-label of the same name.
    AskTopic? best;
    var bestLen = -1;
    void consider(AskTopic t, int len) {
      if (len < 3) return;
      final replace = best == null || len > bestLen || (len == bestLen && !t.subOnly && best!.subOnly);
      if (replace) {
        best = t;
        bestLen = len;
      }
    }

    for (final c in Cat.values) {
      if (c == Cat.income || c == Cat.received || c == Cat.transfer) continue;
      if (_phrase(q, c.label)) {
        consider(AskTopic(label: c.label, cat: c, sub: _sameNameSub(c, s)), _phraseLen(c.label));
      } else if (_word(q, c.name)) {
        consider(AskTopic(label: c.label, cat: c, sub: _sameNameSub(c, s)), c.name.length);
      }
    }
    if (_word(q, 'loans')) consider(const AskTopic(label: 'Debt & loans', cat: Cat.debt), 5);

    final subs = <String, (String, Cat)>{};
    for (final l in _lines(s.txns)) {
      final sub = l.part.sub.trim();
      if (sub.length < 3) continue;
      subs.putIfAbsent(sub.toLowerCase(), () => (sub, l.part.cat));
    }
    for (final known in _knownSubs) {
      subs.putIfAbsent(known.$1.toLowerCase(), () => known);
    }
    for (final alias in _subAliases) {
      subs.putIfAbsent(alias.$1, () => alias.$2);
    }
    final labels = subs.keys.toList()..sort((a, b) => b.length.compareTo(a.length));
    for (final label in labels) {
      if (!_phrase(q, label)) continue;
      final (pretty, cat) = subs[label]!;
      if (pretty.toLowerCase() == cat.label.toLowerCase()) continue;
      consider(AskTopic(label: pretty, cat: cat, sub: pretty, subOnly: true), _phraseLen(label));
    }
    return best;
  }

  String? _sameNameSub(Cat c, SpendingStore s) {
    for (final known in _knownSubs) {
      if (known.$1.toLowerCase() == c.label.toLowerCase()) return known.$1;
    }
    for (final t in s.txns) {
      if (t.sub.toLowerCase() == c.label.toLowerCase()) return t.sub;
    }
    return null;
  }

  /// The shop or person named in the question: the words after "at", "on",
  /// "from" and so on, or a saved transaction name typed on its own.
  _Shop? _shop(String q, SpendingStore s) {
    final words = q.split(' ');
    const triggers = {'at', 'on', 'from', 'to', 'with', 'paid', 'pay'};
    const stops = {
      'in', 'during', 'for', 'since', 'between', 'vs', 'versus', 'than', 'compared', 'and', 'so', 'altogether',
      'at', 'on', 'from', 'to', 'with', 'last', 'this',
    };
    for (var i = 0; i < words.length; i++) {
      if (!triggers.contains(words[i])) continue;
      var j = i + 1;
      if (j < words.length && words[j] == 'to') j++; // "paid to ..."
      final taken = <String>[];
      while (j < words.length && !stops.contains(words[j]) && taken.length < 5) {
        taken.add(words[j++]);
      }
      final phrase = _trimFillers(taken);
      if (phrase.isEmpty) continue;
      final text = phrase.join(' ');
      if (text == 'people' || RegExp(r'^p?\d+(\.\d+)?$').hasMatch(text)) continue;
      // A phrase that is only a category name belongs to the category.
      final topic = _topic(text, s);
      if (topic != null && _isOnlyTopic(text, topic, s)) continue;
      return _Shop(text, text, s.txns.any((t) => _textHas(t, text)));
    }

    _Shop? best;
    for (final t in s.txns) {
      if (t.name == kNoDescription) continue;
      final words = _plain(t.name).split(' ');
      // The whole name, or as much of its start as was typed.
      for (var n = words.length; n > 0; n--) {
        final candidate = words.take(n).join(' ');
        if (candidate.length < 4 || _generic.contains(candidate) || !_word(q, candidate)) continue;
        if (_topic(candidate, s) != null) continue;
        if (best == null || candidate.length > best.needle.length) best = _Shop(candidate, candidate, true);
      }
    }
    return best;
  }

  bool _isOnlyTopic(String phrase, AskTopic topic, SpendingStore s) {
    final names = <String>[
      topic.label,
      if (topic.cat != null) topic.cat!.name,
      if (topic.sub != null) topic.sub!,
      if (topic.cat == Cat.debt) 'loans',
      for (final a in _subAliases)
        if (a.$2.$1 == topic.sub) a.$1,
    ];
    return names.any((n) => _plain(n) == phrase);
  }

  static List<String> _trimFillers(List<String> words) {
    var a = 0, b = words.length;
    while (a < b && (words[a].isEmpty || _fillers.contains(words[a]))) {
      a++;
    }
    while (b > a && (words[b - 1].isEmpty || _fillers.contains(words[b - 1]))) {
      b--;
    }
    return words.sublist(a, b);
  }

  bool _textHas(Txn t, String needle) {
    final n = _plain(needle);
    if (n.isEmpty) return false;
    final bare = n.endsWith('s') && n.length > 4 ? n.substring(0, n.length - 1) : null;
    bool has(String value) {
      final v = _plain(value);
      // Short words must match whole; longer ones may start a longer word.
      bool at(String x) => RegExp('\\b${RegExp.escape(x)}${x.length < 4 ? r'\b' : ''}').hasMatch(v);
      if (at(n) || (bare != null && at(bare))) return true;
      final squashed = n.replaceAll(' ', '');
      return squashed.length >= 6 && v.replaceAll(' ', '').contains(squashed);
    }

    return has(t.name) || has(t.raw);
  }

  String _subBreakdown(Iterable<ProofLine> lines, Cat cat) {
    final m = <String, double>{};
    for (final l in _out(lines, (t) => t.cat == cat).lines) {
      final key = l.part.sub.trim().isEmpty ? cat.label : l.part.sub.trim();
      m[key] = (m[key] ?? 0) - l.part.amount;
    }
    if (m.length < 2) return '';
    final rows = m.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return '${cat.label} is made of ${rows.map((e) => '${e.key} ${pula(e.value)}').join(', ')}.';
  }

  // ---- Totals -------------------------------------------------------------

  static List<ProofLine> _lines(Iterable<Txn> txns) => [
        for (final t in txns)
          for (final part in SpendingStore.partsOf(t)) ProofLine(t, part),
      ];

  /// Money out. A split transaction counts as one transaction.
  _Tally _out(Iterable<ProofLine> lines, [bool Function(Txn)? match]) => _Tally([
        for (final l in lines)
          if (l.part.cat.isOutflow && l.part.amount < 0 && (match == null || match(l.part))) l,
      ]);

  /// Money in. Transfers from the user's own accounts are never included.
  _Tally _in(Iterable<ProofLine> lines, bool Function(Txn) match) => _Tally([
        for (final l in lines)
          if (l.part.type == TxnType.income && l.part.amount > 0 && match(l.part)) l,
      ]);

  // ---- Small helpers ------------------------------------------------------

  static String _norm(String raw) {
    var s = raw.toLowerCase().replaceAll(RegExp("['’]"), '').replaceAll('&', ' ');
    while (RegExp(r'\d,\d').hasMatch(s)) {
      s = s.replaceAllMapped(RegExp(r'(\d),(\d)'), (m) => '${m[1]}${m[2]}');
    }
    return s
        .replaceAll(RegExp(r'\.(?!\d)'), ' ')
        .replaceAll(RegExp(r'[^a-z0-9. ]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _plain(String raw) => raw
      .toLowerCase()
      .replaceAll(RegExp("['’]"), '')
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  static bool _has(String q, List<String> phrases) => phrases.any((p) => q.contains(p.replaceAll('&', ' ')));

  static bool _word(String q, String w) => RegExp('\\b${RegExp.escape(w.toLowerCase())}\\b').hasMatch(q);

  static bool _phrase(String q, String phrase) {
    final p = phrase.toLowerCase().replaceAll('&', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (p.isEmpty) return false;
    return RegExp('\\b${p.split(' ').map(RegExp.escape).join(r'\s+')}\\b').hasMatch(q);
  }

  static bool _incomeIntent(String q) =>
      _has(q, ['receive', 'received', 'salary', 'earned', 'income', 'money in', 'came in', 'from people']) &&
      !_has(q, ['spend', 'spent', 'spending']);

  static bool _isHelp(String q) {
    if (_has(q, ['what can you', 'what can i ask', 'how does this', 'what do you know'])) return true;
    return _word(q, 'help') && !_has(q, ['spend', 'spent', 'budget', 'afford', 'receive', 'charge', 'categor']);
  }

  static int _phraseLen(String phrase) =>
      phrase.toLowerCase().replaceAll('&', ' ').replaceAll(RegExp(r'\s+'), ' ').trim().length;

  static String _s(int n) => n == 1 ? '' : 's';

  static double? _amount(String q) {
    final m = RegExp(
      r'(?:\bp\s*|pula\s*)(\d{1,7})(?:[.,](\d{1,2}))?|\b(\d{1,7})(?:[.,](\d{1,2}))?\s*(?:pula|p)\b',
    ).firstMatch(q);
    if (m == null) return null;
    final whole = m.group(1) ?? m.group(3);
    if (whole == null) return null;
    final frac = m.group(2) ?? m.group(4);
    return double.parse(frac == null ? whole : '$whole.$frac');
  }
}

enum AskIntent {
  spent,
  moneyIn,
  fromPeople,
  earned,
  charges,
  transfers,
  biggest,
  compare,
  topCategory,
  trend,
  budget,
  afford,
  balance,
  review,
  average,
  count,
  why,
  savings,
  bills,
  cut,
}

/// A stretch of whole days, both ends included.
class AskPeriod {
  final String label; // "October 2026"
  final String within; // "in October 2026"
  final DateTime? start;
  final DateTime? end;
  final bool isMonth;
  final String? note;
  final String? missing; // set when no statement has this period at all
  const AskPeriod(this.label, this.within, {this.start, this.end, this.isMonth = false, this.note, this.missing});
}

/// What was understood from a question.
class AssistantQuery {
  final AskIntent intent;
  final AskPeriod? period; // null: the period selected in the app
  final AskPeriod? against; // compare only
  final AskTopic? topic;
  final String? shop;
  final double? amount; // afford only
  final int limit; // biggest only
  final bool allTime; // charges only
  final bool down; // trend only
  final AskIntent metric; // compare only
  const AssistantQuery(this.intent,
      {this.period,
      this.against,
      this.topic,
      this.shop,
      this.amount,
      this.limit = 1,
      this.allTime = false,
      this.down = false,
      this.metric = AskIntent.spent});

  AssistantQuery withFilter(AskTopic? topic, String? shop) => AssistantQuery(intent,
      period: period,
      against: against,
      topic: topic,
      shop: shop,
      amount: amount,
      limit: limit,
      allTime: allTime,
      down: down,
      metric: metric);

  AssistantQuery copyWith({AskPeriod? period, AskPeriod? against, double? amount, bool? allTime}) => AssistantQuery(
        intent,
        period: period ?? this.period,
        against: against ?? this.against,
        topic: topic,
        shop: shop,
        amount: amount ?? this.amount,
        limit: limit,
        allTime: allTime ?? this.allTime,
        down: down,
        metric: metric,
      );
}

class AssistantReply {
  final String text;
  final List<String> prompts;

  /// Pass this back as `previous` on the next question.
  final AssistantQuery? query;

  /// The saved transactions the figures in [text] were worked out from.
  final List<ProofSection> proof;
  const AssistantReply(this.text, this.prompts, {this.query, this.proof = const []});
}

class ProofSection {
  final String title;
  final List<ProofLine> lines;
  const ProofSection(this.title, this.lines);

  double get total => lines.fold(0.0, (a, l) => a + l.part.amount.abs());
}

/// One counted amount: a whole transaction, or one split of it.
class ProofLine {
  final Txn txn; // the saved transaction
  final Txn part; // what was counted
  const ProofLine(this.txn, this.part);

  bool get isSplit => !identical(txn, part);
}

class AskTopic {
  final String label;
  final Cat? cat;
  final String? sub;
  final bool subOnly;
  const AskTopic({required this.label, this.cat, this.sub, this.subOnly = false});

  bool matches(Txn t) {
    if (!t.cat.isOutflow) return false;
    final subHit = sub != null && t.sub.toLowerCase() == sub!.toLowerCase();
    final catHit = cat != null && t.cat == cat;
    if (subOnly) return subHit;
    if (sub != null) return catHit || subHit;
    return catHit;
  }
}

class _Resolved {
  final String label;
  final String within;
  final List<ProofLine> lines;
  final bool oneMonth;
  final String? note;
  final String? emptyNote;
  final bool known; // the statements say something about this period
  const _Resolved(this.label, this.within, this.lines,
      {required this.oneMonth, this.note, this.emptyNote, this.known = true});

  bool get isEmpty => emptyNote != null;
  String get opening => '${within[0].toUpperCase()}${within.substring(1)}';
}

class _Mention {
  final int at;
  final int end;
  final AskPeriod period;
  const _Mention(this.at, this.end, this.period);
}

class _Found {
  final List<_Mention> mentions;
  final String rest;
  const _Found(this.mentions, this.rest);
}

class _Shop {
  final String needle;
  final String phrase;
  final bool known; // at least one saved transaction mentions it
  const _Shop(this.needle, this.phrase, this.known);
}

class _Tally {
  final List<ProofLine> lines;
  _Tally(this.lines);

  double get sum => lines.fold(0.0, (a, l) => a + l.part.amount.abs());
  int get count => (Set<Txn>.identity()..addAll(lines.map((l) => l.txn))).length;
}

const _monthKeys = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];

final _followUpLead = RegExp(r'^(and what about|and how about|and|what about|how about|what of|same for|also|then)\b');
final _showAgain = RegExp(r'^(show( me)?( them| those| these)?|list (them|those)|which ones|what (were|are) (they|those))$');
final _beforeThat = RegExp(r'\b(month|week|period|one) before\b|\bbefore that\b');
final _intentWords = RegExp(
  r'\b(spend|spent|spending|receive|received|earn|earned|income|salary|charges?|fees?|budget|afford|compare|'
  r'biggest|largest|highest|top|expensive|balance|transfers?|money|much|many|which|category|increased|decreased|review)\b',
);

/// Words that are never part of a shop name on their own.
const _fillers = {
  'the', 'my', 'a', 'an', 'any', 'some', 'new', 'extra', 'more', 'all', 'total', 'stuff', 'things', 'purchase',
  'purchases', 'transaction', 'transactions', 'payment', 'payments', 'items', 'bank', 'account', 'accounts',
  'money', 'it', 'that', 'those', 'these', 'this', 'me', 'i', 'do', 'did', 'day', 'week', 'month', 'year', 'far',
  'spend', 'spending', 'spent', 'now', 'average', 'there', 'please', 'was', 'were', 'about', 'how', 'what',
  'much', 'in', 'of', 'for', 'show', 'since', 'between', 'from', 'to', 'and', 'before', 'one', 'period', 'than',
};

/// First words of saved names that don't identify a shop.
const _generic = {
  'bank', 'cash', 'card', 'payment', 'purchase', 'transfer', 'money', 'send', 'sent', 'from', 'withdrawal',
  'deposit', 'debit', 'credit', 'online', 'mobile', 'service', 'monthly', 'total', 'what', 'much', 'month',
  'week', 'year', 'spend', 'spent', 'income', 'salary', 'budget', 'last', 'this',
};

/// Sub-labels the built-in rules already use. A total of zero still means
/// "nothing is saved under this name", not a guess.
const _knownSubs = <(String, Cat)>[
  ('Groceries', Cat.food),
  ('Eating out', Cat.food),
  ('Fuel', Cat.transport),
  ('Rides', Cat.transport),
  ('Travel', Cat.transport),
  ('Airtime & data', Cat.bills),
  ('Electricity', Cat.bills),
  ('Water', Cat.bills),
  ('TV & internet', Cat.bills),
  ('Rent', Cat.bills),
  ('Insurance', Cat.bills),
  ('Loan repayment', Cat.bills),
  ('Subscription', Cat.entertainment),
  ('Going out', Cat.entertainment),
  ('Clothing', Cat.shopping),
  ('Cash withdrawal', Cat.cash),
  ('Mobile money', Cat.cash),
  ('Cash for yourself', Cat.cash),
];

const _subAliases = <(String, (String, Cat))>[
  ('grocery', ('Groceries', Cat.food)),
  ('groceries', ('Groceries', Cat.food)),
  ('petrol', ('Fuel', Cat.transport)),
  ('diesel', ('Fuel', Cat.transport)),
  ('airtime', ('Airtime & data', Cat.bills)),
  ('takeaway', ('Eating out', Cat.food)),
  ('takeaways', ('Eating out', Cat.food)),
];

/// App-wide instance.
const assistant = FinanceAssistant();