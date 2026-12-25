import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:school_buddy/features/notebooks/daily_share_context.dart';
import 'package:school_buddy/features/notebooks/daily_share_disclosure.dart';

const geoKey = ('2026-12-22', 'year', 'geo');
const nextDayKey = ('2026-12-23', 'year', 'geo');

DailyShare note(int n, {DailyShareKey context = geoKey}) => DailyShare(
  id: '${context.$1}-$n',
  key: context,
  author: 'Person $n',
  className: '4A',
  pageCount: n,
);

Widget host(List<Widget> children) => MaterialApp(
  home: Scaffold(body: ListView(children: children)),
);

void main() {
  testWidgets(
    'ten shares are collapsed, expandable, clickable and collapsible',
    (tester) async {
      DailyShare? opened;
      await tester.pumpWidget(
        host([
          DailyShareDisclosure(
            contextKey: geoKey,
            shares: List.generate(10, (i) => note(i + 1)),
            onOpen: (s) => opened = s,
          ),
        ]),
      );
      expect(find.text('10 Klassenmitschriften'), findsOneWidget);
      expect(find.text('Person 1'), findsNothing);
      expect(find.text('Person 10'), findsNothing);
      await tester.tap(find.text('10 Klassenmitschriften'));
      await tester.pumpAndSettle();
      expect(find.text('Person 1'), findsOneWidget);
      expect(find.text('4A · 1 Seite'), findsOneWidget);
      await tester.tap(find.text('Person 1'));
      expect(opened?.id, note(1).id);
      await tester.tap(find.text('10 Klassenmitschriften'));
      await tester.pumpAndSettle();
      expect(find.text('Person 1'), findsNothing);
    },
  );

  testWidgets('date contexts stay independent and refresh retains open state', (
    tester,
  ) async {
    late StateSetter update;
    var shares = [note(1)];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, setState) {
              update = setState;
              return ListView(
                children: [
                  DailyShareDisclosure(
                    contextKey: geoKey,
                    shares: shares,
                    onOpen: (_) {},
                  ),
                  DailyShareDisclosure(
                    contextKey: nextDayKey,
                    shares: [note(8, context: nextDayKey)],
                    onOpen: (_) {},
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    final one = find.text('1 Klassenmitschrift');
    expect(one, findsNWidgets(2));
    await tester.tap(one.first);
    await tester.pumpAndSettle();
    expect(find.text('Person 1'), findsOneWidget);
    expect(find.text('Person 8'), findsNothing);
    update(() => shares = [note(1), note(2)]);
    await tester.pumpAndSettle();
    expect(find.text('2 Klassenmitschriften'), findsOneWidget);
    expect(find.text('Person 2'), findsOneWidget);
    expect(find.text('Person 8'), findsNothing);
  });

  testWidgets('zero shares have no indicator', (tester) async {
    await tester.pumpWidget(
      host([
        DailyShareDisclosure(
          contextKey: geoKey,
          shares: const [],
          onOpen: (_) {},
        ),
      ]),
    );
    expect(find.byType(ExpansionTile), findsNothing);
    expect(find.textContaining('Klassenmitschrift'), findsNothing);
  });
}
