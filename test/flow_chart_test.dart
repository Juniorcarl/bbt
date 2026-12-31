import 'package:bbt/data/models.dart';
import 'package:bbt/data/spending_store.dart';
import 'package:bbt/widgets/charts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Tiny amounts are drawn at least 2px tall, so the right side can be a little
/// taller than the left. That used to keep the chart drawing forever.
void main() {
  Future<void> draw(WidgetTester tester, double earned, List<double> out) async {
    const cats = [Cat.bills, Cat.people, Cat.food, Cat.transport, Cat.shopping, Cat.charges];
    final spent = out.fold(0.0, (a, b) => a + b);
    final short = spent > earned ? spent - earned : 0.0;
    final data = FlowData(
      earned: earned,
      received: 0,
      income: earned,
      fromBalance: short,
      outflows: {for (var i = 0; i < out.length; i++) cats[i]: out[i]},
      leftOver: spent < earned ? earned - spent : 0,
      transfersOut: 0,
      transfersIn: 0,
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox(width: 340, child: FlowChart(data)))));
    expect(tester.takeException(), isNull);
  }

  testWidgets('a small bank fee does not freeze the chart', (tester) async {
    await draw(tester, 9000, [3050, 2300, 1020, 400, 250, 65]);
  });

  testWidgets('draws whatever the size of the smallest amount', (tester) async {
    for (final fee in [0.05, 1.0, 5.0, 20.0, 64.0, 80.0, 500.0]) {
      await draw(tester, 9000, [3050, 2300, 1020, 400, 250, fee]); // money left over
      await draw(tester, 7020, [3050, 2300, 1020, 400, 250, fee]); // a little from the balance
      await draw(tester, 3000, [3050, 2300, 1020, fee, fee, fee]); // a lot from the balance
    }
  });
}
