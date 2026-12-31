import 'package:supplier_connect/business_data_repository.dart';
import 'package:supplier_connect/firebase_backend.dart';
import 'package:supplier_connect/replenishment_api.dart';
import 'package:supplier_connect/voice_sales_api.dart';

const _products = [
  ('atta', 'Sunridge Chakki Atta 10 kg', 'bag', 1380.0, 1480.0, 2),
  ('sugar', 'Sugar 1 kg', 'packet', 142.0, 155.0, 6),
  ('oil', 'Dalda Cooking Oil 1 litre', 'pouch', 545.0, 580.0, 24),
  ('tea', 'Tapal Danedar 430 g', 'packet', 860.0, 930.0, 0),
  ('soap', 'Lux Soap 130 g', 'bar', 142.0, 165.0, 40),
];

/// A repository with realistic records that also remembers what was sent.
class DemoRepository extends BusinessDataRepository {
  DemoRepository({this.saleCount = 12, this.orderStatus = 'Confirmed'});

  final int saleCount;
  final String orderStatus;
  var _nextId = 0;
  final adjustments = <(String, String, int)>[];
  final statusChanges = <(String, String)>[];
  final receipts = <(Map<String, int>, String?)>[];
  final payments = <(String, double)>[];

  @override
  String newSaleId() => 'id${_nextId++}';
  @override
  String? get currentUid => 'me';
  @override
  String? get currentDisplayName => 'Ahmed Raza';
  @override
  String? get currentEmail => 'madina@supplierconnect.test';
  @override
  String? get currentPhoneNumber => null;

  @override
  Stream<BusinessRecord?> watchCurrentProfile() => Stream.value(
    const BusinessRecord(
      id: 'me',
      data: {
        'name': 'Ahmed Raza',
        'businessName': 'Madina Kiryana Store',
        'businessType': 'Kiryana store',
        'phoneNumber': '+923000000200',
        'email': 'madina@supplierconnect.test',
        'deliveryCharge': 300,
        'replenishmentBudget': 60000,
        'address': <String, dynamic>{
          'province': 'Islamabad Capital Territory',
          'city': 'Islamabad',
          'area': 'G-10 Markaz',
          'street': 'Shop 5, Street 48',
        },
      },
    ),
  );

  @override
  Stream<List<BusinessRecord>> watchProducts({String? ownerUid}) =>
      Stream.value([
        for (final (id, name, unit, price, _, _) in _products)
          BusinessRecord(
            id: 'p-$id',
            data: {
              'ownerUid': 'w1',
              'ownerName': 'Bismillah Traders',
              'name': name,
              'brand': name.split(' ').first,
              'category': id == 'soap' ? 'Household' : 'Grocery',
              'unit': unit,
              'price': price,
              'stock': 240,
              'minimumOrder': 5,
              'leadTimeDays': 1,
              'available': true,
              'description': '$name, sold per $unit.',
            },
          ),
      ]);

  @override
  Future<BusinessRecord> loadWholesaler(String wholesalerUid) async =>
      BusinessRecord(
        id: wholesalerUid,
        data: const {
          'businessName': 'Bismillah Traders',
          'ownerName': 'Muhammad Arshad',
          'businessType': 'Grocery wholesaler',
          'phoneNumber': '+923000000100',
          'deliveryCharge': 300,
        },
      );

  @override
  Stream<List<BusinessRecord>> watchInventory() => Stream.value([
    for (final (id, name, unit, cost, price, quantity) in _products)
      BusinessRecord(
        id: 'i-$id',
        data: {
          'productId': id,
          'name': name,
          'unit': unit,
          'quantity': quantity,
          'costPrice': cost,
          'retailPrice': price,
          'leadTimeDays': 2,
          'minStock': 5,
          'safetyStock': 4,
          'forecastDailyDemand': 3.4,
          'forecastConfidence': 'high',
        },
      ),
  ]);

  @override
  Stream<List<BusinessRecord>> watchSales() => Stream.value([
    for (var index = 0; index < saleCount; index++)
      BusinessRecord(
        id: 'sale-$index',
        data: {
          'total': 1705,
          'createdAt': DateTime.now().subtract(Duration(hours: index * 9)),
          'items': <dynamic>[
            <String, dynamic>{
              'productName': 'Sugar 1 kg',
              'quantity': 11,
              'unitPrice': 155,
              'unitCost': 142,
            },
          ],
        },
      ),
  ]);

  @override
  Stream<List<BusinessRecord>> watchOrders({required bool asSupplier}) =>
      Stream.value([
        for (final (id, status) in [
          ('o1', orderStatus),
          ('o2', 'Dispatched'),
          ('o3', 'Received'),
        ])
          BusinessRecord(
            id: id,
            data: {
              'status': status,
              'buyerUid': 'shop1',
              'supplierUid': 'w1',
              'supplierName': 'Bismillah Traders $id',
              'buyerName': 'Ahmed Raza',
              'buyerBusinessName': 'Madina Store $id',
              'buyerPhoneNumber': '+923000000200',
              'deliveryAddress': 'Shop 5, Street 48, G-10 Markaz, Islamabad',
              'total': 5270,
              if (id == 'o3') ...{
                'closedShort': true,
                'orderedTotal': 5980,
                'shortfallAmount': 710,
              },
              'deliveryCharge': 300,
              'createdAt': DateTime(2026, 12, 20),
              'items': <dynamic>[
                <String, dynamic>{
                  'productId': 'p-sugar',
                  'productName': 'Sugar 1 kg',
                  'unit': 'packet',
                  'quantity': 40,
                  'receivedQuantity': id == 'o3' ? 35 : 0,
                  'unitPrice': 142,
                },
              ],
            },
          ),
      ]);

  @override
  Stream<List<BusinessRecord>> watchCustomers() => Stream.value([
    const BusinessRecord(
      id: 'c1',
      data: {
        'businessName': 'Rashid Mehmood',
        'contactName': 'House 12',
        'phoneNumber': '+923000000301',
        'buyerUid': 'shop1',
        'totalPurchases': 4200,
        'totalPaid': 2500,
      },
    ),
  ]);

  @override
  Stream<List<BusinessRecord>> watchCustomerPayments({
    required String customerId,
    String? buyerUid,
  }) => Stream.value([
    BusinessRecord(
      id: 'pay1',
      data: {
        'amount': 2500,
        'method': 'Cash',
        'paidAt': DateTime(2026, 12, 21),
      },
    ),
  ]);

  @override
  Stream<List<BusinessRecord>> watchNotifications() => Stream.value([
    BusinessRecord(
      id: 'n1',
      data: {
        'type': 'proposal_ready',
        'title': 'Purchase proposal ready',
        'body': '4 product(s), total Rs. 23,480. Waiting for your approval.',
        'read': false,
        'createdAt': DateTime(2026, 12, 30),
      },
    ),
  ]);

  @override
  Stream<List<BusinessRecord>> watchLedger(String inventoryId) =>
      Stream.value([
        BusinessRecord(
          id: 'l1',
          data: {
            'type': 'Sale',
            'quantity': -2,
            'stockAfter': 6,
            'createdAt': DateTime(2026, 12, 30),
          },
        ),
      ]);

  @override
  Future<void> adjustStock({
    required String id,
    required String inventoryId,
    required int change,
    required bool damaged,
    required String reason,
  }) async => adjustments.add((id, inventoryId, change));

  @override
  Future<void> updateOrderStatus(String orderId, String status) async =>
      statusChanges.add((orderId, status));

  @override
  Future<void> receiveOrder(
    String orderId,
    Map<String, int> received, {
    bool closeOrder = false,
    String? requestId,
  }) async => receipts.add((received, requestId));

  @override
  Future<void> recordPayment({
    required String customerId,
    String? buyerUid,
    required double amount,
    String method = 'Cash',
    String reference = '',
    DateTime? paidAt,
  }) async => payments.add((customerId, amount));

  @override
  Future<void> markNotificationsRead(Iterable<String> ids) async {}
}

class DemoSalesApi implements VoiceSalesService {
  List<Map<String, Object?>>? items;

  @override
  Future<List<VoiceSalesPreviewItem>> preview(String transcript) async =>
      const [];

  @override
  Future<String> confirm(
    List<VoiceSalesPreviewItem> items, {
    required String saleId,
  }) async => saleId;

  @override
  Future<String> confirmSale({
    required String saleId,
    required String source,
    required List<Map<String, Object?>> items,
  }) async {
    this.items = items;
    return saleId;
  }
}

class DemoReplenishment implements ReplenishmentService {
  String? question;

  static final proposal = ReplenishmentProposal.fromJson({
    'id': 'prop1',
    'status': 'pending_approval',
    'version': 2,
    'totalCost': 9814,
    'deliveryTotal': 300,
    'items': <dynamic>[
      <String, dynamic>{
        'inventoryId': 'i-sugar',
        'productId': 'sugar',
        'productName': 'Sugar 1 kg',
        'unit': 'packet',
        'currentStock': 6,
        'forecastDailyDemand': 9.2,
        'forecastConfidence': 'high',
        'reorderPoint': 28,
        'recommendedQuantity': 67,
        'selectedSupplierUid': 'w1',
        'selectedSupplierName': 'Bismillah Traders',
        'unitPrice': 142,
        'estimatedDeliveryDays': 1,
        'lineTotal': 9514,
        'explanation':
            'Stock is 6 packets and about 9 are sold each day. Bismillah '
            'Traders has the best score.',
        'supplierComparisons': <dynamic>[
          <String, dynamic>{
            'supplierUid': 'w1',
            'supplierName': 'Bismillah Traders',
            'unitPrice': 142,
          },
        ],
      },
    ],
  });

  @override
  Future<ReplenishmentRunResult> runReplenishment() async =>
      ReplenishmentRunResult(proposal: proposal);

  @override
  Future<List<ReplenishmentProposal>> getProposals() async => [proposal];

  @override
  Future<ReplenishmentProposal> updateProposalItems(
    String proposalId,
    List<Map<String, Object?>> updates,
  ) async => proposal;

  @override
  Future<List<String>> approveProposal(
    String proposalId, {
    required int version,
  }) async => ['o1'];

  @override
  Future<void> rejectProposal(String proposalId, {String reason = ''}) async {}

  @override
  Future<String> askProposal(String proposalId, String question) async {
    this.question = question;
    return 'Its price is the lowest.';
  }
}

/// A signed-in user whose profile takes [delay] to load.
class SlowBackend extends FirebaseBackend {
  SlowBackend(this.delay, {this.role = 'Shop Owner'});

  final Duration delay;
  final String? role;

  @override
  String? get currentUid => 'me';

  @override
  Future<String?> loadCurrentUserRole() => Future.delayed(delay, () => role);
}
