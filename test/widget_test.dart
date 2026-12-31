import 'package:material_ui/material_ui.dart';
import 'package:supplier_connect/business_data_repository.dart';
import 'package:supplier_connect/firebase_backend.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supplier_connect/main.dart';
import 'package:supplier_connect/voice_sales_api.dart';
import 'package:supplier_connect/workspace.dart';
import 'package:supplier_connect/wholesaler_workspace.dart';

void main() {
  final backend = _FakeFirebaseBackend();
  final repository = _FakeBusinessDataRepository();

  testWidgets('onboarding lets the user choose a wholesaler account', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      SupplierConnectApp(backend: backend, repository: repository),
    );
    await tester.tap(find.byKey(const ValueKey('splash')));
    await tester.pumpAndSettle();

    expect(find.text('Your shop and suppliers, in one place'), findsOneWidget);
    await tester.tap(find.text('Get Started'));
    await tester.pumpAndSettle();

    expect(find.text('How will you use the app?'), findsOneWidget);
    await tester.ensureVisible(find.text('Wholesaler'));
    await tester.tap(find.text('Wholesaler'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.text('Your details'), findsOneWidget);
    expect(
      find.text('You will list products and receive shop orders.'),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('Full name')),
      'Tariq Ahmed',
    );
    await tester.enterText(
      find.byKey(const ValueKey('Mobile number')),
      '03001234567',
    );
    await tester.enterText(
      find.byKey(const ValueKey('Email address')),
      'tariq@example.com',
    );
    await tester.enterText(
      find.byKey(const ValueKey('Password')),
      'password123',
    );
    await tester.enterText(
      find.byKey(const ValueKey('Confirm password')),
      'password123',
    );
    await tester.ensureVisible(find.byType(Checkbox).first);
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Create Account'));
    await tester.tap(find.text('Create Account'));
    await tester.pumpAndSettle();
    expect(find.text('Wholesale business'), findsOneWidget);
    expect(backend.createdEmail, 'tariq@example.com');
    expect(backend.createdPhoneNumber, '+923001234567');
    await tester.enterText(
      find.byKey(const ValueKey('Business name')),
      'Tariq Traders',
    );
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Business address'), findsOneWidget);

    await tester.tap(find.text('Save Address'));
    await tester.pumpAndSettle();
    expect(find.text('Account registered'), findsOneWidget);
    await tester.tap(find.text('Go to Dashboard'));
    await tester.pumpAndSettle();
    expect(find.text('Your wholesaler business'), findsOneWidget);
  });

  testWidgets('login can open the password reset screen', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      SupplierConnectApp(backend: backend, repository: repository),
    );
    await tester.tap(find.byKey(const ValueKey('splash')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Login'));
    await tester.pumpAndSettle();

    expect(find.text('Welcome back'), findsOneWidget);
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();

    expect(find.text('Forgot your password?'), findsOneWidget);
    expect(find.text('Send password reset link'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('Email address')),
      'tariq@example.com',
    );
    await tester.tap(find.text('Send password reset link'));
    await tester.pumpAndSettle();
    expect(backend.passwordResetEmail, 'tariq@example.com');
    expect(find.text('Password reset email sent.'), findsOneWidget);
  });

  testWidgets('login authenticates with email and password', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      SupplierConnectApp(backend: backend, repository: repository),
    );
    await tester.tap(find.byKey(const ValueKey('splash')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Login'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('Email address')),
      'tariq@example.com',
    );
    await tester.enterText(
      find.byKey(const ValueKey('Password')),
      'password123',
    );
    await tester.tap(find.text('Login').last);
    await tester.pumpAndSettle();

    expect(backend.loginEmail, 'tariq@example.com');
    expect(backend.loginPassword, 'password123');
    expect(find.text('Your wholesaler business'), findsOneWidget);
  });

  testWidgets('shop dashboard uses Firestore empty states, not sample data', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SafeArea(child: SupplierWorkspace(repository: repository)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Business dashboard'), findsOneWidget);
    expect(find.text('No sales recorded yet.'), findsOneWidget);
    expect(find.text('Inventory is empty.'), findsOneWidget);
    expect(find.text('No purchase orders yet.'), findsOneWidget);
    expect(find.byKey(const ValueKey('voice-sales-dashboard')), findsOneWidget);
    expect(find.text('Al-Madina Traders'), findsNothing);
  });

  testWidgets('wholesaler dashboard shows its role-specific empty state', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: SupplierWorkspace(
              isWholesaler: true,
              repository: repository,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Your wholesaler business'), findsOneWidget);
    expect(find.text('Incoming orders'), findsOneWidget);
    expect(find.text('Al-Madina Traders'), findsNothing);
  });

  testWidgets('wholesaler can save supplier lead time with a product', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final productRepository = _ProductCaptureRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WholesalerWorkspace(repository: productRepository),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Add Product').first);
    await tester.tap(find.text('Add Product').first);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('product-lead-time-days')),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextFormField).at(0), 'Ghee');
    await tester.enterText(find.byType(TextFormField).at(2), 'Food');
    await tester.enterText(find.byType(TextFormField).at(4), 'kg');
    await tester.enterText(find.byType(TextFormField).at(5), '100');
    await tester.enterText(find.byType(TextFormField).at(6), '20');
    await tester.enterText(
      find.byKey(const ValueKey('product-lead-time-days')),
      '5',
    );

    await tester.ensureVisible(find.text('Save Product'));
    await tester.tap(find.text('Save Product'));
    await tester.pumpAndSettle();

    expect(productRepository.savedLeadTimeDays, 5);
  });

  testWidgets('shop inventory displays the saved supplier lead time', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SupplierWorkspace(repository: _VoiceSalesRepository()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inventory').last);
    await tester.pumpAndSettle();

    expect(find.textContaining('5 day lead time'), findsOneWidget);
  });

  testWidgets('shop owner sees supplier lead time before ordering', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SupplierWorkspace(repository: _LeadTimeProductRepository()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Suppliers').last);
    await tester.pumpAndSettle();

    expect(find.textContaining('Lead 5 days'), findsOneWidget);
    await tester.tap(find.text('Ghee').last);
    await tester.pumpAndSettle();

    expect(find.text('Supplier lead time'), findsOneWidget);
    expect(find.text('5 days'), findsOneWidget);
  });

  testWidgets('wholesaler sales include orders received by the shop', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WholesalerWorkspace(
            repository: _OrdersRepository([
              BusinessRecord(
                id: 'received-order',
                data: {'status': 'Received', 'total': 2500},
              ),
              BusinessRecord(
                id: 'rejected-order',
                data: {'status': 'Rejected', 'total': 800},
              ),
            ]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Rs. 2,500'), findsOneWidget);
  });

  testWidgets('voice sale preview can resolve, edit, and confirm items', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final voiceSalesApi = _FakeVoiceSalesApi([
      const VoiceSalesPreviewItem(
        spokenName: 'rice',
        quantity: 4,
        productId: 'rice-product',
        inventoryId: 'rice-stock',
        productName: 'Rice',
        unitPrice: 15,
        enoughStock: false,
      ),
      const VoiceSalesPreviewItem(
        spokenName: 'oil',
        quantity: 1,
        productId: null,
        inventoryId: null,
        productName: null,
        unitPrice: null,
        enoughStock: true,
      ),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: SupplierWorkspace(
              repository: _VoiceSalesRepository(),
              voiceSalesApi: voiceSalesApi,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('View Sales'));
    await tester.tap(find.text('View Sales'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Voice Sales Entry'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('voice-sales-transcript')),
      'four rice and one oil',
    );
    await tester.tap(find.byKey(const ValueKey('voice-sales-preview')));
    await tester.pumpAndSettle();

    expect(voiceSalesApi.transcript, 'four rice and one oil');
    expect(find.text('Not enough stock · 3 available.'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('voice-product-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('voice-product-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Oil · 2 in stock').last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Edit quantity').first);
    await tester.tap(find.text('Edit quantity').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '2');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not enough stock'), findsNothing);

    await tester.ensureVisible(
      find.byKey(const ValueKey('voice-sales-confirm')),
    );
    await tester.tap(find.byKey(const ValueKey('voice-sales-confirm')));
    await tester.pumpAndSettle();
    expect(voiceSalesApi.confirmedItems, hasLength(2));
    expect(voiceSalesApi.confirmedItems.first.quantity, 2);
    expect(voiceSalesApi.confirmedItems.last.productId, 'oil-product');
    expect(
      find.text('Sale confirmed. Stock has been reduced.'),
      findsOneWidget,
    );
  });

  testWidgets('only the typed quantity is received from an order', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final receiptRepository = _ReceiptRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SupplierWorkspace(repository: receiptRepository)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('City Wholesale'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm Received Stock'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('received-rice')), '7');
    await tester.tap(find.text('Confirm Received Stock').last);
    await tester.pumpAndSettle();
    expect(receiptRepository.received, {'rice': 7});
    expect(receiptRepository.requestId, isNotNull);
  });

  testWidgets('wholesaler can accept a new order', (tester) async {
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WholesalerWorkspace(
            repository: _OrdersRepository([
              const BusinessRecord(
                id: 'ai-order',
                data: {
                  'status': 'New',
                  'total': 500,
                  'buyerBusinessName': 'Ali Store',
                },
              ),
            ]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ali Store'));
    await tester.pumpAndSettle();
    expect(find.text('Accept Order'), findsOneWidget);
    expect(find.text('Reject Order'), findsOneWidget);
  });

  testWidgets('wholesaler orders are numbered from the oldest', (tester) async {
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    BusinessRecord order(String id, int day) => BusinessRecord(
      id: id,
      data: {
        'status': 'New',
        'total': 500,
        'buyerBusinessName': 'Shop $id',
        'createdAt': DateTime(2026, 1, day),
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WholesalerWorkspace(
            repository: _OrdersRepository([order('xYz', 2), order('aBc', 1)]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Order 2 · Rs. 500'), findsOneWidget);
    expect(find.text('Order 1 · Rs. 500'), findsOneWidget);
  });

  testWidgets('shop data loading reports a stalled Firestore stream', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: SupplierWorkspace(repository: _StuckInventoryRepository()),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 16));
    expect(
      find.textContaining('Firestore has not responded after 15 seconds'),
      findsOneWidget,
    );
  });
}

class _ReceiptRepository extends _FakeBusinessDataRepository {
  Map<String, int>? received;
  String? requestId;

  @override
  Stream<List<BusinessRecord>> watchOrders({required bool asSupplier}) =>
      Stream.value([
        const BusinessRecord(
          id: 'order-1',
          data: {
            'status': 'Dispatched',
            'supplierName': 'City Wholesale',
            'total': 1000,
            'items': <dynamic>[
              <String, dynamic>{
                'productId': 'rice',
                'productName': 'Rice',
                'unit': 'bag',
                'quantity': 10,
                'unitPrice': 100,
              },
            ],
          },
        ),
      ]);

  @override
  Future<void> receiveOrder(
    String orderId,
    Map<String, int> received, {
    bool closeOrder = false,
    String? requestId,
  }) async {
    this.received = received;
    this.requestId = requestId;
  }
}

class _StuckInventoryRepository extends _FakeBusinessDataRepository {
  @override
  Stream<List<BusinessRecord>> watchInventory() =>
      Stream<List<BusinessRecord>>.multi((_) {});
}

class _OrdersRepository extends _FakeBusinessDataRepository {
  _OrdersRepository(this.orders);

  final List<BusinessRecord> orders;

  @override
  Stream<List<BusinessRecord>> watchOrders({required bool asSupplier}) =>
      Stream.value(orders);
}

class _ProductCaptureRepository extends _FakeBusinessDataRepository {
  int? savedLeadTimeDays;

  @override
  Future<String> saveProduct({
    String? productId,
    required String name,
    required String brand,
    required String category,
    required String description,
    required String unit,
    required double price,
    required int stock,
    required int minimumOrder,
    required int leadTimeDays,
    required bool available,
    required String ownerName,
  }) async {
    savedLeadTimeDays = leadTimeDays;
    return 'new-product';
  }
}

class _LeadTimeProductRepository extends _FakeBusinessDataRepository {
  @override
  Stream<List<BusinessRecord>> watchProducts({String? ownerUid}) =>
      Stream.value([
        const BusinessRecord(
          id: 'ghee-product',
          data: {
            'ownerUid': 'supplier-1',
            'ownerName': 'Test Supplier',
            'name': 'Ghee',
            'brand': 'Farm',
            'unit': 'kg',
            'price': 100,
            'stock': 20,
            'minimumOrder': 1,
            'leadTimeDays': 5,
            'available': true,
          },
        ),
      ]);
}

class _VoiceSalesRepository extends _FakeBusinessDataRepository {
  @override
  Stream<List<BusinessRecord>> watchInventory() =>
      Stream<List<BusinessRecord>>.multi((controller) {
        controller.add([
          const BusinessRecord(
            id: 'rice-stock',
            data: {
              'productId': 'rice-product',
              'name': 'Rice',
              'quantity': 3,
              'retailPrice': 15,
              'leadTimeDays': 5,
            },
          ),
          const BusinessRecord(
            id: 'oil-stock',
            data: {
              'productId': 'oil-product',
              'name': 'Oil',
              'quantity': 2,
              'retailPrice': 20,
            },
          ),
        ]);
        controller.close();
      });

  @override
  Stream<List<BusinessRecord>> watchSales() =>
      Stream<List<BusinessRecord>>.multi((controller) {
        controller.add([]);
        controller.close();
      });
}

class _FakeVoiceSalesApi implements VoiceSalesService {
  _FakeVoiceSalesApi(this.previewItems);

  final List<VoiceSalesPreviewItem> previewItems;
  String? transcript;
  List<VoiceSalesPreviewItem> confirmedItems = [];
  String? confirmedSaleId;

  @override
  Future<List<VoiceSalesPreviewItem>> preview(String transcript) async {
    this.transcript = transcript;
    return previewItems;
  }

  @override
  Future<String> confirm(
    List<VoiceSalesPreviewItem> items, {
    required String saleId,
  }) async {
    confirmedItems = List.of(items);
    confirmedSaleId = saleId;
    return saleId;
  }

  @override
  Future<String> confirmSale({
    required String saleId,
    required String source,
    required List<Map<String, Object?>> items,
  }) async => saleId;
}

class _FakeBusinessDataRepository extends BusinessDataRepository {
  var _nextSaleId = 0;

  @override
  String newSaleId() => 'test-sale-${_nextSaleId++}';
  @override
  String? get currentUid => 'test-user';

  @override
  String? get currentDisplayName => null;

  @override
  String? get currentEmail => 'test@example.com';

  @override
  String? get currentPhoneNumber => null;

  @override
  Stream<BusinessRecord?> watchCurrentProfile() => Stream.value(null);

  @override
  Stream<List<BusinessRecord>> watchProducts({String? ownerUid}) =>
      Stream.value([]);

  @override
  Stream<List<BusinessRecord>> watchOrders({required bool asSupplier}) =>
      Stream.value([]);

  @override
  Stream<List<BusinessRecord>> watchInventory() => Stream.value([]);

  @override
  Stream<List<BusinessRecord>> watchSales() => Stream.value([]);

  @override
  Stream<List<BusinessRecord>> watchCustomers() => Stream.value([]);

  @override
  Stream<List<BusinessRecord>> watchNotifications() => Stream.value([]);

  @override
  Stream<List<BusinessRecord>> watchLedger(String inventoryId) =>
      Stream.value([]);
}

class _FakeFirebaseBackend extends FirebaseBackend {
  String? passwordResetEmail;
  String? createdEmail;
  String? createdPhoneNumber;
  String? loginEmail;
  String? loginPassword;

  @override
  String? get currentUid => null;

  @override
  Future<void> createAccount({
    required String name,
    required String email,
    required String password,
    required String phoneNumber,
    required String role,
  }) async {
    createdEmail = email;
    createdPhoneNumber = phoneNumber;
  }

  @override
  Future<void> saveBusinessProfile({
    required String name,
    required String phoneNumber,
    required String role,
    required String businessName,
    required String businessType,
    required String province,
    required String city,
    required String area,
    required String streetAddress,
  }) async {}

  @override
  Future<void> signInWithEmail({
    required String email,
    required String password,
  }) async {
    loginEmail = email;
    loginPassword = password;
  }

  @override
  Future<String?> loadCurrentUserRole() async => 'Wholesaler';

  @override
  Future<void> sendPasswordResetEmail(String email) async {
    passwordResetEmail = email;
  }
}
