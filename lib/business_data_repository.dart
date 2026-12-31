import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:supplier_connect/backend_api.dart';

/// Status names written by earlier versions, shown under today's names.
const _legacyOrderStatus = {
  'pending': 'New',
  'Pending': 'New',
  'accepted': 'Confirmed',
  'processing': 'Preparing',
  'dispatched': 'Dispatched',
  'partially delivered': 'Partially Received',
  'delivered': 'Received',
  'rejected': 'Rejected',
  'cancelled': 'Cancelled',
};

/// Orders the wholesaler accepted, so the shop owes money for them.
const acceptedOrderStatuses = {
  'Confirmed',
  'Preparing',
  'Dispatched',
  'Delivered',
  'Partially Received',
  'Received',
};

const completedOrderStatuses = {'Received', 'Rejected', 'Cancelled'};

/// 1 item, 2 items.
String countOf(int count, String word) =>
    '$count $word${count == 1 ? '' : 's'}';

class BusinessRecord {
  const BusinessRecord({required this.id, required this.data});

  final String id;
  final Map<String, dynamic> data;

  String text(String key, [String fallback = '']) =>
      data[key] is String ? data[key] as String : fallback;

  int number(String key, [int fallback = 0]) =>
      (data[key] as num?)?.toInt() ?? fallback;

  double amount(String key, [double fallback = 0]) =>
      (data[key] as num?)?.toDouble() ?? fallback;

  List<Map<String, dynamic>> get items =>
      (data['items'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .toList(growable: false);
}

class BusinessDataRepository {
  BusinessDataRepository({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    BackendApi? api,
  }) : _firestoreOverride = firestore,
       _authOverride = auth,
       _apiOverride = api;

  final FirebaseFirestore? _firestoreOverride;
  final FirebaseAuth? _authOverride;
  final BackendApi? _apiOverride;
  late final BackendApi _api = _apiOverride ?? BackendApi(auth: _auth);
  late final FirebaseFirestore _firestore =
      _firestoreOverride ?? FirebaseFirestore.instance;
  late final FirebaseAuth _auth = _authOverride ?? FirebaseAuth.instance;

  String? get currentUid => _auth.currentUser?.uid;
  String? get currentDisplayName => _auth.currentUser?.displayName;
  String? get currentEmail => _auth.currentUser?.email;
  String? get currentPhoneNumber => _auth.currentUser?.phoneNumber;

  String get uid {
    final userId = currentUid;
    if (userId == null) throw StateError('Sign in to access business data.');
    return userId;
  }

  Future<void> signOut() => _auth.signOut();

  Stream<BusinessRecord?> watchCurrentProfile() => _firestore
      .collection('users')
      .doc(uid)
      .snapshots()
      .map(
        (snapshot) => snapshot.exists
            ? BusinessRecord(id: snapshot.id, data: snapshot.data()!)
            : null,
      );

  CollectionReference<Map<String, dynamic>> get _products =>
      _firestore.collection('products');
  CollectionReference<Map<String, dynamic>> get _orders =>
      _firestore.collection('orders');
  CollectionReference<Map<String, dynamic>> get _inventory =>
      _firestore.collection('inventory');
  CollectionReference<Map<String, dynamic>> get _sales =>
      _firestore.collection('sales');
  CollectionReference<Map<String, dynamic>> get _customers =>
      _firestore.collection('customers');
  CollectionReference<Map<String, dynamic>> get _customerPayments =>
      _firestore.collection('customer_payments');
  CollectionReference<Map<String, dynamic>> get _ledger =>
      _firestore.collection('inventory_ledger');

  BusinessRecord _record(QueryDocumentSnapshot<Map<String, dynamic>> doc) =>
      BusinessRecord(id: doc.id, data: doc.data());

  BusinessRecord _orderRecord(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data();
    final status = data['status'];
    return BusinessRecord(
      id: doc.id,
      data: {...data, 'status': _legacyOrderStatus[status] ?? status},
    );
  }

  Stream<List<BusinessRecord>> watchProducts({String? ownerUid}) {
    Query<Map<String, dynamic>> query = _products;
    if (ownerUid == null) {
      query = query.where('available', isEqualTo: true);
    } else {
      query = query.where('ownerUid', isEqualTo: ownerUid);
    }
    return query.snapshots().map(
      (snapshot) => snapshot.docs.map(_record).toList(),
    );
  }

  Stream<List<BusinessRecord>> watchOrders({required bool asSupplier}) {
    final field = asSupplier ? 'supplierUid' : 'buyerUid';
    return _orders
        .where(field, isEqualTo: uid)
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((snapshot) => snapshot.docs.map(_orderRecord).toList());
  }

  Stream<List<BusinessRecord>> watchInventory() => _inventory
      .where('ownerUid', isEqualTo: uid)
      .snapshots()
      .map((snapshot) => snapshot.docs.map(_record).toList());

  Stream<List<BusinessRecord>> watchSales() => _sales
      .where('ownerUid', isEqualTo: uid)
      .orderBy('createdAt', descending: true)
      .snapshots()
      .map((snapshot) => snapshot.docs.map(_record).toList());

  Stream<List<BusinessRecord>> watchCustomers() => _customers
      .where('ownerUid', isEqualTo: uid)
      .orderBy('businessName')
      .snapshots()
      .map((snapshot) => snapshot.docs.map(_record).toList());

  Stream<List<BusinessRecord>> watchCustomerPayments({
    required String customerId,
    String? buyerUid,
  }) {
    Query<Map<String, dynamic>> query = _customerPayments.where(
      'ownerUid',
      isEqualTo: uid,
    );
    query = buyerUid == null
        ? query.where('customerId', isEqualTo: customerId)
        : query.where('buyerUid', isEqualTo: buyerUid);
    return query
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((snapshot) => snapshot.docs.map(_record).toList());
  }

  Stream<List<BusinessRecord>> watchLedger(String inventoryId) => _ledger
      .where('ownerUid', isEqualTo: uid)
      .where('inventoryId', isEqualTo: inventoryId)
      .orderBy('createdAt', descending: true)
      .snapshots()
      .map((snapshot) => snapshot.docs.map(_record).toList());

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
    if (leadTimeDays < 0) {
      throw ArgumentError.value(leadTimeDays, 'leadTimeDays');
    }
    final ref = productId == null ? _products.doc() : _products.doc(productId);
    final data = <String, Object?>{
      'ownerUid': uid,
      'ownerName': ownerName,
      'name': name.trim(),
      'brand': brand.trim(),
      'category': category.trim(),
      'description': description.trim(),
      'unit': unit.trim(),
      'price': price,
      'stock': stock,
      'minimumOrder': minimumOrder,
      'leadTimeDays': leadTimeDays,
      'available': available,
      'updatedAt': FieldValue.serverTimestamp(),
    };
    if (productId == null) data['createdAt'] = FieldValue.serverTimestamp();
    await ref.set(data, SetOptions(merge: true));
    return ref.id;
  }

  Future<void> deleteProduct(String productId) =>
      _products.doc(productId).delete();

  Future<void> placeOrder({
    required String orderId,
    required String supplierUid,
    required String buyerBusinessName,
    required String phoneNumber,
    required String deliveryAddress,
    required String notes,
    required double expectedTotal,
    required List<Map<String, Object?>> items,
  }) async {
    await _api.request('POST', 'orders', {
      'orderId': orderId,
      'supplierUid': supplierUid,
      'buyerBusinessName': buyerBusinessName,
      'phoneNumber': phoneNumber,
      'deliveryAddress': deliveryAddress,
      'notes': notes,
      'expectedTotal': expectedTotal,
      'items': items,
    });
  }

  Future<void> updateOrderStatus(String orderId, String status) async {
    await _api.request('POST', 'orders/$orderId/status', {'status': status});
  }

  /// Adds only [received] quantities, keyed by product ID, to the inventory.
  Future<void> receiveOrder(
    String orderId,
    Map<String, int> received, {
    bool closeOrder = false,
    String? requestId,
  }) async {
    await _api.request('POST', 'purchases/orders/$orderId/receive', {
      'closeOrder': closeOrder,
      'requestId': ?requestId,
      'items': [
        for (final entry in received.entries)
          {'productId': entry.key, 'receivedQuantity': entry.value},
      ],
    });
  }

  Future<void> addInventoryProduct({
    required String id,
    required String name,
    required String unit,
    required int quantity,
    double? costPrice,
    required Map<String, num> settings,
  }) async {
    await _api.request('POST', 'inventory', {
      'id': id,
      'name': name,
      'unit': unit,
      'quantity': quantity,
      'costPrice': ?costPrice,
      'settings': settings,
    });
  }

  Future<void> adjustStock({
    required String id,
    required String inventoryId,
    required int change,
    required bool damaged,
    required String reason,
  }) async {
    await _api.request('POST', 'inventory/$inventoryId/adjust', {
      'id': id,
      'change': change,
      'movementType': damaged ? 'damaged' : 'adjustment',
      'reason': reason,
    });
  }

  Future<void> updateInventorySettings(
    String inventoryId,
    Map<String, num> settings,
  ) async {
    await _api.request('PATCH', 'inventory/$inventoryId', settings);
  }

  Future<BusinessRecord> loadWholesaler(String wholesalerUid) async {
    final payload = await _api.request('GET', 'wholesalers/$wholesalerUid');
    return BusinessRecord(
      id: wholesalerUid,
      data: payload['wholesaler'] as Map<String, dynamic>,
    );
  }

  Stream<List<BusinessRecord>> watchNotifications() => _firestore
      .collection('notifications')
      .where('recipientUid', isEqualTo: uid)
      .snapshots()
      .map((snapshot) {
        // Sorted here so this list does not depend on a Firestore index.
        int time(BusinessRecord entry) {
          final createdAt = entry.data['createdAt'];
          return createdAt is Timestamp ? createdAt.millisecondsSinceEpoch : 0;
        }

        final entries = snapshot.docs.map(_record).toList()
          ..sort((a, b) => time(b).compareTo(time(a)));
        return entries.take(50).toList();
      });

  Future<void> markNotificationsRead(Iterable<String> ids) async {
    final batch = _firestore.batch();
    for (final id in ids) {
      batch.update(_firestore.collection('notifications').doc(id), {
        'read': true,
      });
    }
    await batch.commit();
  }

  Future<void> updateProfile({
    required String name,
    required String businessName,
    required String phoneNumber,
    required Map<String, String> address,
    Map<String, Object?> extra = const {},
  }) async {
    await _firestore.collection('users').doc(uid).update({
      'name': name.trim(),
      'businessName': businessName.trim(),
      'phoneNumber': phoneNumber.trim(),
      'address': address,
      ...extra,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    await _auth.currentUser?.updateDisplayName(name.trim());
  }

  String newSaleId() => _sales.doc().id;

  Future<void> recordPayment({
    required String customerId,
    String? buyerUid,
    required double amount,
    String method = 'Cash',
    String reference = '',
    DateTime? paidAt,
  }) async {
    if (amount <= 0) throw ArgumentError.value(amount, 'amount');
    final batch = _firestore.batch();
    batch.update(_customers.doc(customerId), {
      'lastPayment': amount,
      'lastPaymentAt': FieldValue.serverTimestamp(),
      'totalPaid': FieldValue.increment(amount),
    });
    final paymentRef = _customerPayments.doc();
    batch.set(paymentRef, {
      'ownerUid': uid,
      'buyerUid': buyerUid,
      'customerType': 'wholesale',
      'customerId': customerId,
      'amount': amount,
      'method': method,
      'reference': reference.trim(),
      'paidAt': Timestamp.fromDate(paidAt ?? DateTime.now()),
      'createdAt': FieldValue.serverTimestamp(),
    });
    await batch.commit();
  }
}
