// App-side regression tests. The IDs match the defect log in the report.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supplier_connect/main.dart';
import 'package:supplier_connect/wholesaler_workspace.dart';
import 'package:supplier_connect/workspace.dart';

import 'support/fakes.dart';

Future<void> _open(WidgetTester tester, Widget body) async {
  tester.view.physicalSize = const Size(400, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: body)));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String text) async {
  final finder = find.text(text).last;
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('D01 every stock adjustment gets its own request ID', (
    tester,
  ) async {
    final repository = DemoRepository();
    await _open(tester, SupplierWorkspace(repository: repository));
    await _tap(tester, 'Inventory');
    await _tap(tester, 'Lux Soap 130 g');
    await _tap(tester, 'Adjust Stock');
    await _tap(tester, 'Save Adjustment');
    // Saving opens the movement history, which has its own Adjust button.
    await _tap(tester, 'Adjust Stock');
    await _tap(tester, 'Save Adjustment');
    expect(repository.adjustments, hasLength(2));
    expect(repository.adjustments[0].$1, isNot(repository.adjustments[1].$1));
  });

  testWidgets('D03 the shop can cancel an accepted order', (tester) async {
    final repository = DemoRepository();
    await _open(tester, SupplierWorkspace(repository: repository));
    await _tap(tester, 'Orders');
    await _tap(tester, 'Bismillah Traders o1');
    await _tap(tester, 'Cancel Order');
    await _tap(tester, 'Cancel order');
    expect(repository.statusChanges, [('o1', 'Cancelled')]);
  });

  testWidgets('D03 the wholesaler can cancel an accepted order', (
    tester,
  ) async {
    final repository = DemoRepository();
    await _open(tester, WholesalerWorkspace(repository: repository));
    await _tap(tester, 'Orders');
    await _tap(tester, 'Madina Store o1');
    await _tap(tester, 'Cancel Order');
    await _tap(tester, 'Cancel order');
    expect(repository.statusChanges, [('o1', 'Cancelled')]);
  });

  testWidgets('D02 a short order shows what was taken off the bill', (
    tester,
  ) async {
    await _open(tester, SupplierWorkspace(repository: DemoRepository()));
    await _tap(tester, 'Orders');
    await _tap(tester, 'Bismillah Traders o3');
    expect(find.text('- Rs. 710'), findsOneWidget);
    expect(find.text('Rs. 5,980'), findsOneWidget);
  });

  testWidgets('D04 the shop app has no customer or udhaar entry', (
    tester,
  ) async {
    await _open(tester, SupplierWorkspace(repository: DemoRepository()));
    expect(find.textContaining('Customers'), findsNothing);
    await _tap(tester, 'New Sale');
    await _tap(tester, 'Lux Soap 130 g');
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('View Cart'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Payment:'), findsNothing);
    expect(find.textContaining('Udhaar'), findsNothing);
  });

  testWidgets('D06 a receipt carries a request ID', (tester) async {
    final repository = DemoRepository();
    await _open(tester, SupplierWorkspace(repository: repository));
    await _tap(tester, 'Orders');
    await _tap(tester, 'Bismillah Traders o2');
    await _tap(tester, 'Confirm Received Stock');
    await _tap(tester, 'Confirm Received Stock');
    expect(repository.receipts.single.$1, {'p-sugar': 40});
    expect(repository.receipts.single.$2, isNotNull);
  });

  testWidgets('D07 a signed-in user never sees the welcome page while loading', (
    tester,
  ) async {
    await tester.pumpWidget(
      SupplierConnectApp(
        backend: SlowBackend(const Duration(seconds: 4)),
        repository: DemoRepository(),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Get Started'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Business dashboard'), findsOneWidget);
  });

  testWidgets('D07 a profile that never loads ends with a clear message', (
    tester,
  ) async {
    await tester.pumpWidget(
      SupplierConnectApp(
        backend: SlowBackend(const Duration(seconds: 40)),
        repository: DemoRepository(),
      ),
    );
    await tester.pump(const Duration(seconds: 16));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Get Started'), findsOneWidget);
    expect(find.textContaining('could not be loaded'), findsOneWidget);
    await tester.pump(const Duration(seconds: 40));
    await tester.pumpAndSettle();
  });

  testWidgets('D08 the owner can ask the AI about a proposal', (tester) async {
    final service = DemoReplenishment();
    await _open(
      tester,
      SupplierWorkspace(
        repository: DemoRepository(),
        replenishmentApi: service,
      ),
    );
    await _tap(tester, 'AI Proposal');
    await _tap(tester, 'Ask AI About This Proposal');
    await tester.enterText(
      find.byKey(const ValueKey('proposal-question')),
      'Why this wholesaler?',
    );
    await _tap(tester, 'Ask');
    expect(service.question, 'Why this wholesaler?');
    expect(find.text('Its price is the lowest.'), findsOneWidget);
  });
}
