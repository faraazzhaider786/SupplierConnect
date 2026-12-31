// Responsiveness: opens each main screen on five device sizes. A screen that
// does not fit makes Flutter report an overflow, which fails the test. Pictures
// are saved in test_results/screens.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supplier_connect/main.dart';
import 'package:supplier_connect/workspace.dart';

import 'support/fakes.dart';

const _devices = <(String, Size, double)>[
  ('small phone', Size(320, 568), 1),
  ('common phone', Size(360, 800), 1),
  ('large phone', Size(412, 915), 1),
  ('large text', Size(360, 800), 1.3),
  ('tablet', Size(800, 1280), 1),
];

/// Screen name and the texts to tap, one after another, to reach it.
const _shopScreens = <(String, List<String>)>[
  ('Dashboard', []),
  ('Notifications', ['icon']),
  ('Marketplace', ['Suppliers']),
  ('Product details', ['Suppliers', 'Sugar 1 kg']),
  ('Purchase cart', ['Suppliers', 'Sugar 1 kg', 'Add to Cart']),
  ('Checkout', ['Suppliers', 'Sugar 1 kg', 'Add to Cart', 'Continue to checkout']),
  ('Inventory', ['Inventory']),
  ('Inventory item', ['Inventory', 'Sugar 1 kg']),
  ('Adjust stock', ['Inventory', 'Sugar 1 kg', 'Adjust Stock']),
  ('Stock ledger', ['Inventory', 'Sugar 1 kg', 'Movement History']),
  ('Add product', ['Inventory', 'Add Product']),
  ('Orders', ['Orders']),
  ('Order details', ['Orders', 'Bismillah Traders o3']),
  ('New sale', ['New Sale']),
  ('Voice sales', ['Voice Sales Entry']),
  ('Sales history', ['View Sales', 'Sales History']),
  ('Inventory intelligence', ['Inventory Intelligence']),
  ('AI proposal', ['AI Proposal']),
  ('Profile', ['Profile']),
  ('Edit profile', ['Profile', 'Edit Profile']),
  ('Reports', ['Profile', 'Reports']),
];
const _wholesalerScreens = <(String, List<String>)>[
  ('Dashboard', []),
  ('Products', ['Products']),
  ('Add product', ['Products', 'Add Product']),
  ('Orders', ['Orders']),
  ('Order details', ['Orders', 'Madina Store o1']),
  ('Deliveries', ['Delivery Management']),
  ('Customers', ['Customers']),
  ('Customer details', ['Customers', 'Rashid Mehmood']),
  ('Profile', ['Profile']),
  ('Reports', ['Profile', 'Business Reports']),
];

Future<void> _loadFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root == null) return;
  final folder = '$root/bin/cache/artifacts/material_fonts';
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    var found = false;
    for (final name in files) {
      final file = File('$folder/$name');
      if (!file.existsSync()) continue;
      found = true;
      loader.addFont(
        Future.value(ByteData.sublistView(file.readAsBytesSync())),
      );
    }
    if (found) await loader.load();
  }

  await load('Roboto', [
    'Roboto-Regular.ttf',
    'Roboto-Medium.ttf',
    'Roboto-Bold.ttf',
  ]);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
}

void main() {
  final records = <Map<String, Object?>>[];
  final folder = Directory('test_results/screens');

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    folder.createSync(recursive: true);
    await _loadFonts();
  });
  tearDownAll(() {
    File('test_results/responsive.json').writeAsStringSync(
      jsonEncode({
        'suite': 'responsive',
        'ranAt': DateTime.now().toIso8601String(),
        'records': records,
      }),
    );
  });

  for (final (device, size, textScale) in _devices) {
    for (final wholesaler in [false, true]) {
      final side = wholesaler ? 'Wholesaler' : 'Shop';
      for (final (name, taps) in wholesaler ? _wholesalerScreens : _shopScreens) {
        testWidgets('$side $name fits on a $device', (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = textScale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final record = <String, Object?>{
            'side': side,
            'screen': name,
            'device': device,
            'size': '${size.width.toInt()} x ${size.height.toInt()}',
            'result': 'Fail',
          };
          records.add(record);
          final boundary = GlobalKey();
          await tester.pumpWidget(
            RepaintBoundary(
              key: boundary,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: buildAppTheme(),
                home: Scaffold(
                  body: SupplierWorkspace(
                    isWholesaler: wholesaler,
                    repository: DemoRepository(),
                    voiceSalesApi: DemoSalesApi(),
                    replenishmentApi: DemoReplenishment(),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          for (final text in taps) {
            final finder = text == 'icon'
                ? find.byIcon(Icons.notifications_none)
                : find.text(text).last;
            await tester.ensureVisible(finder);
            await tester.pumpAndSettle();
            await tester.tap(finder);
            await tester.pumpAndSettle();
          }
          // Brings the parts below the fold on screen as well.
          await tester.drag(
            find.byType(SingleChildScrollView).first,
            const Offset(0, -400),
          );
          await tester.pumpAndSettle();
          await tester.drag(
            find.byType(SingleChildScrollView).first,
            const Offset(0, 800),
          );
          await tester.pumpAndSettle();
          if (textScale == 1) {
            await tester.runAsync(() async {
              final render =
                  boundary.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary;
              final image = await render.toImage(pixelRatio: 2);
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              final file = '$side $name ${size.width.toInt()}'
                  .toLowerCase()
                  .replaceAll(' ', '_');
              File(
                '${folder.path}/$file.png',
              ).writeAsBytesSync(bytes!.buffer.asUint8List());
              image.dispose();
            });
          }
          expect(tester.takeException(), isNull);
          record['result'] = 'Pass';
        });
      }
    }
  }

  testWidgets('sales history opens quickly with 1,000 sales', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SupplierWorkspace(repository: DemoRepository(saleCount: 1000)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('View Sales'));
    await tester.tap(find.text('View Sales'));
    await tester.pumpAndSettle();
    final watch = Stopwatch()..start();
    await tester.tap(find.text('Sales History').last);
    await tester.pumpAndSettle();
    watch.stop();
    records.add({
      'side': 'Shop',
      'screen': 'Sales history with 1,000 sales',
      'device': 'common phone',
      'size': '${watch.elapsedMilliseconds} ms to open',
      'result': watch.elapsedMilliseconds < 2000 ? 'Pass' : 'Fail',
    });
    expect(find.textContaining('Show more (950 older)'), findsOneWidget);
    expect(watch.elapsedMilliseconds, lessThan(2000));
  });
}
