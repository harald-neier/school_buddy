import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:school_buddy/features/safety/community_safety.dart';
import 'package:school_buddy/features/notebooks/daily_share_context.dart';
import 'package:school_buddy/features/notebooks/daily_share_disclosure.dart';

void main() {
  test('report status labels and all reasons are defined', () {
    expect(reportReasons.keys, containsAll(['bullying', 'sexual', 'violence', 'privacy', 'spam', 'other']));
    expect(reportStatusLabel('open'), 'In Prüfung');
    expect(reportStatusLabel('removed'), 'Inhalt entfernt');
    expect(communityTermsVersion, 1);
  });

  testWidgets('menu distinguishes reporting content, users, and blocking', (tester) async {
    CommunityAction? selected;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: CommunityMenu(onSelected: (action) => selected = action)),
    ));
    await tester.tap(find.byTooltip('Melden oder blockieren'));
    await tester.pumpAndSettle();
    expect(find.text('Mitschrift melden'), findsOneWidget);
    expect(find.text('Benutzer melden'), findsOneWidget);
    await tester.tap(find.text('Benutzer blockieren'));
    await tester.pumpAndSettle();
    expect(selected, CommunityAction.blockUser);
  });

  testWidgets('daily moderation menu remains hidden until expansion', (tester) async {
    const key = ('2026-12-22', 'year', 'geo');
    const share = DailyShare(id: 'share', key: key, author: 'Testperson', className: '4A', pageCount: 1);
    CommunityAction? selected;
    DailyShare? selectedShare;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DailyShareDisclosure(
      contextKey: key, shares: const [share], onOpen: (_) {},
      onModerate: (s, action) { selectedShare = s; selected = action; },
    ))));
    expect(find.byTooltip('Melden oder blockieren'), findsNothing);
    await tester.tap(find.text('1 Klassenmitschrift'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Melden oder blockieren'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mitschrift melden'));
    await tester.pumpAndSettle();
    expect(selectedShare?.id, 'share');
    expect(selected, CommunityAction.reportContent);
  });
}
