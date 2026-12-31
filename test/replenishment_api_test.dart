import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supplier_connect/replenishment_api.dart';

void main() {
  test('getProposals parses consolidated proposal and supplier comparisons', () async {
    final client = MockClient((request) async {
      expect(request.url.path, '/agent/proposals');
      expect(request.headers['Authorization'], 'Bearer token-1');
      return http.Response(
        jsonEncode({
          'proposals': [
            {
              'id': 'prop-1',
              'status': 'pending_approval',
              'version': 2,
              'totalCost': 13600,
              'items': [
                {
                  'inventoryId': 'shop-1_sugar',
                  'productId': 'sugar',
                  'productName': 'Sugar',
                  'unit': 'bag',
                  'currentStock': 2,
                  'incomingQuantity': 0,
                  'forecastDailyDemand': 3.5,
                  'forecastConfidence': 'high',
                  'reorderPoint': 10,
                  'recommendedQuantity': 2,
                  'selectedSupplierUid': 'sup-1',
                  'selectedSupplierName': 'Capital Grocery',
                  'unitPrice': 6800,
                  'estimatedDeliveryDays': 2,
                  'lineTotal': 13600,
                  'explanation': 'Stock below ROP.',
                  'supplierComparisons': [
                    {
                      'supplierUid': 'sup-1',
                      'supplierName': 'Capital Grocery',
                      'productId': 'sugar',
                      'unitPrice': 6800,
                      'leadTimeDays': 2,
                      'availableStock': 50,
                      'minimumOrder': 1,
                      'totalScore': 91.5,
                    },
                  ],
                },
              ],
            },
          ],
        }),
        200,
      );
    });

    final api = ReplenishmentApi(
      client: client,
      auth: _FakeFirebaseAuth(_FakeUser()),
      baseUrl: 'https://supplier.example',
    );

    final proposals = await api.getProposals();
    expect(proposals.length, 1);
    expect(proposals.first.version, 2);
    expect(proposals.first.items.first.selectedSupplierName, 'Capital Grocery');
    expect(proposals.first.items.first.supplierComparisons.length, 1);
    api.close();
  });

  test('approveProposal sends exact reviewed version and returns purchase order IDs', () async {
    late http.Request sent;
    final client = MockClient((request) async {
      sent = request;
      return http.Response(
        jsonEncode({
          'ok': true,
          'purchaseOrderIds': ['po-1', 'po-2'],
        }),
        200,
      );
    });

    final api = ReplenishmentApi(
      client: client,
      auth: _FakeFirebaseAuth(_FakeUser()),
      baseUrl: 'https://supplier.example',
    );

    final orderIds = await api.approveProposal('prop-1', version: 3);
    expect(sent.url.path, '/agent/proposals/prop-1/approve');
    expect(jsonDecode(sent.body), {'version': 3});
    expect(orderIds, ['po-1', 'po-2']);
    api.close();
  });
}

class _FakeUser implements User {
  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async => 'token-1';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFirebaseAuth implements FirebaseAuth {
  _FakeFirebaseAuth(this._user);

  final User _user;

  @override
  User? get currentUser => _user;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
