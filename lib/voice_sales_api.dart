import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:supplier_connect/backend_api.dart';

class VoiceSalesPreviewItem {
  const VoiceSalesPreviewItem({
    required this.spokenName,
    required this.quantity,
    required this.productId,
    required this.inventoryId,
    required this.productName,
    required this.unitPrice,
    required this.enoughStock,
    this.quantityNote,
    this.candidateNames = const [],
  });

  final String spokenName;
  final int quantity;
  final String? productId;
  final String? inventoryId;
  final String? productName;
  final double? unitPrice;
  final bool enoughStock;

  /// Why the owner must check the quantity, or null when it was clear.
  final String? quantityNote;

  /// Products that could be meant when the spoken name fits more than one.
  final List<String> candidateNames;

  VoiceSalesPreviewItem withCheckedQuantity(int value, bool hasStock) =>
      VoiceSalesPreviewItem(
        spokenName: spokenName,
        quantity: value,
        productId: productId,
        inventoryId: inventoryId,
        productName: productName,
        unitPrice: unitPrice,
        enoughStock: hasStock,
        candidateNames: candidateNames,
      );

  VoiceSalesPreviewItem withoutProduct() => VoiceSalesPreviewItem(
    spokenName: spokenName,
    quantity: quantity,
    productId: null,
    inventoryId: null,
    productName: null,
    unitPrice: null,
    enoughStock: true,
    quantityNote: quantityNote,
    candidateNames: candidateNames,
  );

  VoiceSalesPreviewItem copyWith({
    int? quantity,
    String? productId,
    String? inventoryId,
    String? productName,
    double? unitPrice,
    bool? enoughStock,
  }) => VoiceSalesPreviewItem(
    spokenName: spokenName,
    quantity: quantity ?? this.quantity,
    productId: productId ?? this.productId,
    inventoryId: inventoryId ?? this.inventoryId,
    productName: productName ?? this.productName,
    unitPrice: unitPrice ?? this.unitPrice,
    enoughStock: enoughStock ?? this.enoughStock,
    quantityNote: quantityNote,
    candidateNames: candidateNames,
  );
}

class VoiceSalesApiException implements Exception {
  const VoiceSalesApiException(this.message);

  final String message;

  @override
  String toString() => message;
}

abstract interface class VoiceSalesService {
  Future<List<VoiceSalesPreviewItem>> preview(String transcript);

  Future<String> confirm(
    List<VoiceSalesPreviewItem> items, {
    required String saleId,
  });

  Future<String> confirmSale({
    required String saleId,
    required String source,
    required List<Map<String, Object?>> items,
  });
}

class VoiceSalesApi implements VoiceSalesService {
  VoiceSalesApi({http.Client? client, FirebaseAuth? auth, String? baseUrl})
    : _client = client ?? http.Client(),
      _auth = auth ?? FirebaseAuth.instance,
      _baseUrl =
          baseUrl ?? backendBaseUrl;

  final http.Client _client;
  final FirebaseAuth _auth;
  final String _baseUrl;

  void close() => _client.close();

  @override
  Future<List<VoiceSalesPreviewItem>> preview(String transcript) async {
    if (transcript.trim().isEmpty) {
      throw const VoiceSalesApiException('Speak or enter the items first.');
    }
    final response = await _post('sales/voice/preview', {
      'transcript': transcript.trim(),
    });
    final payload = _decodeObject(response.body);
    final items = payload['items'];
    if (items is! List) {
      throw const VoiceSalesApiException(
        'The voice sales server returned an invalid preview.',
      );
    }
    return items
        .map((item) {
          if (item is! Map) {
            throw const VoiceSalesApiException(
              'The voice sales server returned an invalid preview item.',
            );
          }
          return _parseItem(Map<String, dynamic>.from(item));
        })
        .toList(growable: false);
  }

  @override
  Future<String> confirm(
    List<VoiceSalesPreviewItem> items, {
    required String saleId,
  }) {
    if (items.isEmpty ||
        items.any(
          (item) =>
              (item.inventoryId ?? item.productId) == null ||
              item.quantity <= 0,
        )) {
      throw const VoiceSalesApiException(
        'Select a product and a valid quantity for every item.',
      );
    }
    return confirmSale(
      saleId: saleId,
      source: 'voice',
      items: [
        for (final item in items)
          {
            'inventoryId': item.inventoryId ?? item.productId!,
            'quantity': item.quantity,
            if (item.unitPrice != null) 'unitPrice': item.unitPrice!,
          },
      ],
    );
  }

  @override
  Future<String> confirmSale({
    required String saleId,
    required String source,
    required List<Map<String, Object?>> items,
  }) async {
    if (saleId.isEmpty || !['manual', 'voice'].contains(source)) {
      throw const VoiceSalesApiException(
        'Sale confirmation details are invalid.',
      );
    }
    final response = await _post('sales/confirm', {
      'saleId': saleId,
      'source': source,
      'items': items,
    });
    final payload = _decodeObject(response.body);
    if (payload['saleId'] is! String || payload['saleId'] != saleId) {
      throw const VoiceSalesApiException(
        'The sales server returned an invalid confirmation.',
      );
    }
    return saleId;
  }

  Future<http.Response> _post(String path, Map<String, Object?> body) async {
    final baseUrl = _baseUrl.trim();
    final baseUri = Uri.tryParse(baseUrl);
    if (baseUrl.isEmpty ||
        baseUri == null ||
        !['http', 'https'].contains(baseUri.scheme) ||
        baseUri.host.isEmpty) {
      throw const VoiceSalesApiException(
        'Voice sales backend URL is not configured. Set '
        'VOICE_SALES_API_BASE_URL to your backend URL.',
      );
    }
    final user = _auth.currentUser;
    if (user == null) {
      throw const VoiceSalesApiException('Sign in before using voice sales.');
    }
    final uri = baseUri.replace(
      path: '${baseUri.path.replaceFirst(RegExp(r'/$'), '')}/$path',
    );
    try {
      var token = await user.getIdToken();
      if (token == null || token.isEmpty) {
        throw const VoiceSalesApiException(
          'Could not get an authentication token. Sign in again and retry.',
        );
      }
      var response = await _client
          .post(
            uri,
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(body),
          )
          .timeout(backendTimeout);

      if (response.statusCode == 401) {
        final refreshed = await user.getIdToken(true);
        if (refreshed != null && refreshed.isNotEmpty) {
          token = refreshed;
          response = await _client
              .post(
                uri,
                headers: {
                  'Authorization': 'Bearer $token',
                  'Content-Type': 'application/json',
                },
                body: jsonEncode(body),
              )
              .timeout(backendTimeout);
        }
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        final message = _errorMessage(response.body);
        throw VoiceSalesApiException(
          message ?? 'Voice sales request failed (HTTP ${response.statusCode}).',
        );
      }
      return response;
    } on TimeoutException {
      throw const VoiceSalesApiException(
        'The server took too long to answer. Try again.',
      );
    } on http.ClientException {
      throw const VoiceSalesApiException(backendUnreachableMessage);
    }
  }

  VoiceSalesPreviewItem _parseItem(Map<String, dynamic> item) {
    final name = item['spokenName'] ?? item['name'];
    final quantity = item['quantity'];
    final productId = item['matchedProductId'] ?? item['productId'];
    final inventoryId = item['matchedInventoryId'] ?? item['inventoryId'];
    final productName = item['matchedProductName'] ?? item['productName'];
    final unitPrice = item['unitPrice'];
    final enoughStock = item['enoughStock'];
    if (name is! String ||
        quantity is! num ||
        quantity <= 0 ||
        quantity != quantity.round() ||
        (productId != null && productId is! String) ||
        (inventoryId != null && inventoryId is! String) ||
        (productName != null && productName is! String) ||
        (unitPrice != null && (unitPrice is! num || unitPrice < 0)) ||
        enoughStock is! bool) {
      throw const VoiceSalesApiException(
        'The voice sales server returned an invalid preview item.',
      );
    }
    final candidates = item['candidates'];
    return VoiceSalesPreviewItem(
      spokenName: name,
      quantity: quantity.toInt(),
      productId: productId as String?,
      inventoryId: inventoryId as String?,
      productName: productName as String?,
      unitPrice: (unitPrice as num?)?.toDouble(),
      enoughStock: enoughStock,
      quantityNote: item['quantityNote'] as String?,
      candidateNames: [
        if (candidates is List)
          for (final candidate in candidates)
            if (candidate is Map && candidate['name'] is String)
              candidate['name'] as String,
      ],
    );
  }

  Map<String, dynamic> _decodeObject(String body) {
    try {
      final payload = jsonDecode(body);
      if (payload is Map<String, dynamic>) return payload;
    } on FormatException {
      throw const VoiceSalesApiException(
        'The voice sales server returned invalid JSON.',
      );
    }
    throw const VoiceSalesApiException(
      'The voice sales server returned an invalid response.',
    );
  }

  String? _errorMessage(String body) {
    try {
      final payload = jsonDecode(body);
      if (payload is Map<String, dynamic>) {
        final message = payload['message'] ?? payload['error'];
        if (message is String && message.trim().isNotEmpty) {
          return message.trim();
        }
      }
    } on FormatException {
      return null;
    }
    return null;
  }
}
