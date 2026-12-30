import 'dart:convert';
import 'dart:io';

import 'package:bbt/data/finance_assistant.dart';
import 'package:bbt/data/intent_model.dart';
import 'package:bbt/data/models.dart';
import 'package:bbt/data/smart_categorizer.dart';
import 'package:bbt/data/spending_store.dart';
import 'package:bbt/data/statement_parser.dart';
import 'package:flutter_test/flutter_test.dart';

/// Two full months. Made-up figures.
const _statement = '''
2026-10-01 Opening balance 1000.00
2026-10-01 Salary Acme Ltd 5000.00 6000.00
2026-10-03 Card purchase Choppies -400.00 5600.00
2026-10-05 Card purchase Spar -100.00 5500.00
2026-10-10 Rent landlord -2000.00 3500.00
2026-10-15 Netflix -100.00 3400.00
2026-10-20 KFC -50.00 3350.00
2026-10-31 Monthly account fee -30.00 3320.00
2026-11-01 Salary Acme Ltd 5000.00 8320.00
2026-11-02 Payment from Thabo Molefe 300.00 8620.00
2026-11-03 Card purchase Choppies -600.00 8020.00
2026-11-05 Card purchase Spar -150.00 7870.00
2026-11-06 Card purchase Spar -50.00 7820.00
2026-11-10 Rent landlord -2000.00 5820.00
2026-11-15 Netflix -100.00 5720.00
2026-11-20 KFC -250.00 5470.00
2026-11-30 Monthly account fee -30.00 5440.00
2026-11-30 Closing balance 5440.00
''';

void main() {
  final model = IntentModel.fromJson(
      jsonDecode(File('assets/intent_model.json').readAsStringSync()) as Map<String, dynamic>);
  final fixture = (jsonDecode(File('test/fixtures/intent_parity.json').readAsStringSync()) as List)
      .cast<Map<String, dynamic>>();
  final store = SpendingStore()
    ..categoriserForTesting = SmartCategorizer()
    ..load(parseStatementText(_statement), 'test');
  final now = DateTime(2026, 12, 10); // so "last month" is November

  AssistantReply ask(String q, {AssistantQuery? previous}) =>
      const FinanceAssistant().ask(q, data: store, previous: previous, now: now);

  setUp(() => IntentModel.instance = model);
  tearDown(() => IntentModel.instance = null);

  test('the model gives the same answers in the app as in Python', () {
    expect(fixture.length, greaterThan(50));
    for (final f in fixture) {
      final g = model.predict(f['q'] as String);
      expect(g.intent, f['got'], reason: f['q'] as String);
      expect(g.confidence, closeTo(f['p'] as num, 0.001), reason: f['q'] as String);
    }
  });

  test('real questions: rarely wrong when it is sure enough to answer', () {
    final sure = fixture.where((f) => model.labels.contains(f['want']) && (f['p'] as num) >= 0.5).toList();
    final right = sure.where((f) => f['want'] == f['got']).length;
    expect(right / sure.length, greaterThan(0.9));
  });

  group('Setswana and mixed questions', () {
    void understands(String q, AskIntent intent, {String? period, String? topic, String? shop, String? says}) {
      test(q, () {
        final r = ask(q);
        expect(r.query?.intent, intent, reason: r.text);
        expect(r.query?.period?.label, period, reason: r.text);
        expect(r.query?.topic?.label, topic, reason: r.text);
        expect(r.query?.shop, shop, reason: r.text);
        if (says != null) expect(r.text, contains(says));
      });
    }

    understands('ke dirisitse bokae kgwedi e e fetileng?', AskIntent.spent, period: 'November 2026', says: 'P 3,180.00');
    understands('Ke dirisitse bokae ka Phalane?', AskIntent.spent, period: 'October 2026', says: 'P 2,680.00');
    understands('ke dirisitse bokae mo go dijo kgwedi e e fetileng', AskIntent.spent,
        period: 'November 2026', topic: 'Food', says: 'P 1,050.00');
    understands('ke spendile bokae ko Choppies last month', AskIntent.spent,
        period: 'November 2026', shop: 'choppies', says: 'P 600.00');
    understands('ke jele bokae kwa Spar ka Phalane', AskIntent.spent, period: 'October 2026', shop: 'spar', says: 'P 100.00');
    understands('ke ile kwa Spar makgetlo a le kae kgwedi e e fetileng', AskIntent.count,
        period: 'November 2026', shop: 'spar', says: '2 payments');
    understands('ka palogare ke dirisa bokae mo go dijo ka kgwedi', AskIntent.average, topic: 'Food', says: 'P 800.00');
    understands('madi a me a ya kae thata', AskIntent.topCategory);
    understands('ke dirisitse bokae mo go rente ka Phalane', AskIntent.spent,
        period: 'October 2026', topic: 'Rent', says: 'P 2,000.00');
    understands('ke amogetse bokae kgwedi e e fetileng?', AskIntent.moneyIn, period: 'November 2026', says: 'P 5,300.00');
    understands('batho ba nthometse bokae ka Ngwanatsele?', AskIntent.fromPeople, period: 'November 2026', says: 'P 300.00');
    understands('banka e tsere bokae kgwedi e e fetileng', AskIntent.charges, period: 'November 2026', says: 'P 30.00');
    understands('ke na le bokae mo account?', AskIntent.balance);
    understands('goreng ke dirisitse madi a mantsi kgwedi e e fetileng', AskIntent.why,
        period: 'November 2026', says: 'P 500.00 more');
    understands('nka boloka bokae kgwedi e e tlang', AskIntent.savings, says: 'P 2,220.00 a month');
    understands('ke duelela eng kgwedi le kgwedi', AskIntent.bills, says: 'Netflix about P 100.00');
    understands('nka fokotsa kae', AskIntent.cut, says: 'Eating out P 150.00');
    understands('bapisa Phalane le Ngwanatsele', AskIntent.compare, period: 'November 2026');

    test('a follow-up changes one part of the last question', () {
      final first = ask('ke dirisitse bokae mo go dijo kgwedi e e fetileng');
      final next = ask('le ka Phalane?', previous: first.query);
      expect((next.query?.intent, next.query?.period?.label, next.query?.topic?.label),
          (AskIntent.spent, 'October 2026', 'Food'), reason: next.text);
    });

    test('unclear questions are asked back, not guessed', () {
      final r = ask('madi?');
      expect(r.query, isNull);
      expect(r.text, contains("won't guess"));
      expect(r.prompts, hasLength(3));
    });

    test('a greeting gets a greeting', () => expect(ask('Dumela').text, startsWith('Dumela!')));
  });

  group('English', () {
    void stays(String q, AskIntent intent) => test(q, () => expect(ask(q).query?.intent, intent, reason: ask(q).text));

    stays('How much did I spend in October?', AskIntent.spent);
    stays('How much did I spend on groceries in October?', AskIntent.spent);
    stays('How much did I receive in October?', AskIntent.moneyIn);
    stays('What were my biggest purchases in October?', AskIntent.biggest);
    stays('Which category has increased the most?', AskIntent.trend);
    stays('Can I afford to spend P500 on shoes?', AskIntent.afford);
    stays('How much money do I have?', AskIntent.balance);
    stays('How much did I spend at Spar last month?', AskIntent.spent);
    stays('Compare October and November', AskIntent.compare);
    stays('How much did I spend on bills?', AskIntent.spent);
    // Newer question types
    stays('How much do I usually spend on food?', AskIntent.average);
    stays('How often did I go to Spar?', AskIntent.count);
    stays('Why did I spend so much in November?', AskIntent.why);
    stays('How can I save more money?', AskIntent.savings);
    stays('What payments repeat every month?', AskIntent.bills);
    stays('Where can I cut back?', AskIntent.cut);

    test('still works when the model is not loaded', () {
      IntentModel.instance = null;
      expect(ask('How much did I spend in October?').query?.intent, AskIntent.spent);
      expect(ask('ke dirisitse bokae').text, isNotEmpty);
    });
  });

  test('every question offered as a button is understood', () {
    final seen = <String>{};
    var queue = [...FinanceAssistant.suggestedQuestions(store), ...ask('madi?').prompts];
    AssistantQuery? last = ask('How much did I spend in October?').query;
    while (queue.isNotEmpty) {
      final next = <String>[];
      for (final q in queue) {
        if (!seen.add(q)) continue;
        final r = ask(q, previous: last);
        expect(r.text, isNot(contains("I don't have a saved figure for that")), reason: q);
        expect(r.text, isNot(contains("I'm not sure what you mean")), reason: q);
        next.addAll(r.prompts);
      }
      queue = next;
    }
    expect(seen.length, greaterThan(15));
  });

  test('answers never count transfers or money in as spending', () {
    final r = ask('ke dirisitse bokae ka Phalane');
    expect(r.proof.expand((p) => p.lines).every((l) => l.part.cat.type != TxnType.income), isTrue);
  });
}
