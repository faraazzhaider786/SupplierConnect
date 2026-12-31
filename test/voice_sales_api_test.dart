import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supplier_connect/voice_sales_api.dart';

void main() {
  test('preview sends the transcript with the Firebase ID token', () async {
    late http.Request sentRequest;
    final client = MockClient((request) async {
      sentRequest = request;
      return http.Response(
        jsonEncode({
          'items': [
            {
              'spokenName': 'rice',
              'quantity': 2,
              'productId': 'rice-1',
              'matchedInventoryId': 'shop-rice-1',
              'productName': 'Rice',
              'unitPrice': 12.5,
              'enoughStock': true,
            },
          ],
        }),
        200,
      );
    });
    final api = VoiceSalesApi(
      client: client,
      auth: _FakeFirebaseAuth(_FakeUser()),
      baseUrl: 'https://supplier.example/api/',
    );

    final items = await api.preview('two bags of rice');

    expect(sentRequest.url.path, '/api/sales/voice/preview');
    expect(sentRequest.headers['Authorization'], 'Bearer test-id-token');
    expect(jsonDecode(sentRequest.body), {'transcript': 'two bags of rice'});
    expect(items.single.spokenName, 'rice');
    expect(items.single.productId, 'rice-1');
    expect(items.single.inventoryId, 'shop-rice-1');
    expect(items.single.unitPrice, 12.5);
    expect(items.single.quantity, 2);
    api.close();
  });

  test('confirm sends selected inventory IDs with an idempotency ID', () async {
    late http.Request sentRequest;
    final client = MockClient((request) async {
      sentRequest = request;
      return http.Response(
        jsonEncode({'ok': true, 'saleId': 'sale-test-1'}),
        200,
      );
    });
    final api = VoiceSalesApi(
      client: client,
      auth: _FakeFirebaseAuth(_FakeUser()),
      baseUrl: 'https://supplier.example',
    );

    final saleId = await api.confirm([
      const VoiceSalesPreviewItem(
        spokenName: 'rice',
        quantity: 3,
        productId: 'rice-1',
        inventoryId: 'shop-rice-1',
        productName: 'Rice',
        unitPrice: 12,
        enoughStock: true,
      ),
    ], saleId: 'sale-test-1');

    expect(saleId, 'sale-test-1');
    expect(sentRequest.url.path, '/sales/confirm');
    expect(jsonDecode(sentRequest.body), {
      'saleId': 'sale-test-1',
      'source': 'voice',
      'items': [
        {'inventoryId': 'shop-rice-1', 'quantity': 3, 'unitPrice': 12},
      ],
    });
    api.close();
  });

  test(
    'manual sale confirmation uses the same protected sales endpoint',
    () async {
      late http.Request sentRequest;
      final client = MockClient((request) async {
        sentRequest = request;
        return http.Response(
          jsonEncode({'ok': true, 'saleId': 'manual-sale-1'}),
          200,
        );
      });
      final api = VoiceSalesApi(
        client: client,
        auth: _FakeFirebaseAuth(_FakeUser()),
        baseUrl: 'https://supplier.example',
      );

      await api.confirmSale(
        saleId: 'manual-sale-1',
        source: 'manual',
        items: [
          {'inventoryId': 'shop-rice-1', 'quantity': 2, 'unitPrice': 20.5},
        ],
      );

      expect(sentRequest.url.path, '/sales/confirm');
      expect(jsonDecode(sentRequest.body), {
        'saleId': 'manual-sale-1',
        'source': 'manual',
        'items': [
          {'inventoryId': 'shop-rice-1', 'quantity': 2, 'unitPrice': 20.5},
        ],
      });
      api.close();
    },
  );
}

class _FakeFirebaseAuth implements FirebaseAuth {
  _FakeFirebaseAuth(this.currentUser);

  @override
  final User? currentUser;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeUser implements User {
  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async =>
      'test-id-token';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
