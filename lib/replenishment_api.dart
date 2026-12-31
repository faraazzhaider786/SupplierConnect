import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:supplier_connect/backend_api.dart';

class ReplenishmentApiException implements Exception {
  const ReplenishmentApiException(this.message);

  final String message;

  @override
  String toString() => message;
}

class SupplierComparison {
  const SupplierComparison({
    required this.supplierUid,
    required this.supplierName,
    required this.productId,
    required this.unitPrice,
    required this.leadTimeDays,
    required this.availableStock,
    required this.minimumOrder,
    required this.totalScore,
    required this.dataFlags,
    required this.selectionExplanation,
  });

  factory SupplierComparison.fromJson(Map<String, dynamic> json) =>
      SupplierComparison(
        supplierUid: json['supplierUid'] as String? ?? '',
        supplierName: json['supplierName'] as String? ?? 'Wholesaler',
        productId: json['productId'] as String? ?? '',
        unitPrice: (json['unitPrice'] as num?)?.toDouble() ?? 0,
        leadTimeDays: (json['leadTimeDays'] as num?)?.toInt() ?? 2,
        availableStock: (json['availableStock'] as num?)?.toInt() ?? 0,
        minimumOrder: (json['minimumOrder'] as num?)?.toInt() ?? 1,
        totalScore: (json['totalScore'] as num?)?.toDouble() ?? 0,
        dataFlags: (json['dataFlags'] as List<dynamic>? ?? [])
            .whereType<String>()
            .toList(growable: false),
        selectionExplanation: json['selectionExplanation'] as String? ?? '',
      );

  final String supplierUid;
  final String supplierName;
  final String productId;
  final double unitPrice;
  final int leadTimeDays;
  final int availableStock;
  final int minimumOrder;
  final double totalScore;
  final List<String> dataFlags;
  final String selectionExplanation;
}

class ReplenishmentProposalItem {
  const ReplenishmentProposalItem({
    required this.inventoryId,
    required this.productId,
    required this.productName,
    required this.unit,
    required this.currentStock,
    required this.incomingQuantity,
    required this.forecastDailyDemand,
    required this.forecastConfidence,
    required this.reorderPoint,
    required this.recommendedQuantity,
    required this.selectedSupplierUid,
    required this.selectedSupplierName,
    required this.unitPrice,
    required this.estimatedDeliveryDays,
    required this.lineTotal,
    required this.explanation,
    required this.supplierComparisons,
    required this.dataFlags,
  });

  factory ReplenishmentProposalItem.fromJson(Map<String, dynamic> json) =>
      ReplenishmentProposalItem(
        inventoryId: json['inventoryId'] as String? ?? '',
        productId: json['productId'] as String? ?? '',
        productName: json['productName'] as String? ?? 'Product',
        unit: json['unit'] as String? ?? 'unit',
        currentStock: (json['currentStock'] as num?)?.toInt() ?? 0,
        incomingQuantity: (json['incomingQuantity'] as num?)?.toInt() ?? 0,
        forecastDailyDemand:
            (json['forecastDailyDemand'] as num?)?.toDouble() ?? 0,
        forecastConfidence: json['forecastConfidence'] as String? ?? 'low',
        reorderPoint: (json['reorderPoint'] as num?)?.toInt() ?? 0,
        recommendedQuantity:
            (json['recommendedQuantity'] as num?)?.toInt() ?? 0,
        selectedSupplierUid: json['selectedSupplierUid'] as String? ?? '',
        selectedSupplierName:
            json['selectedSupplierName'] as String? ?? 'Wholesaler',
        unitPrice: (json['unitPrice'] as num?)?.toDouble() ?? 0,
        estimatedDeliveryDays:
            (json['estimatedDeliveryDays'] as num?)?.toInt() ?? 2,
        lineTotal: (json['lineTotal'] as num?)?.toDouble() ?? 0,
        explanation: json['explanation'] as String? ??
            json['selectionExplanation'] as String? ??
            '',
        supplierComparisons:
            (json['supplierComparisons'] as List<dynamic>? ?? [])
                .whereType<Map<String, dynamic>>()
                .map(SupplierComparison.fromJson)
                .toList(growable: false),
        dataFlags: (json['dataFlags'] as List<dynamic>? ?? [])
            .whereType<String>()
            .toList(growable: false),
      );

  final String inventoryId;
  final String productId;
  final String productName;
  final String unit;
  final int currentStock;
  final int incomingQuantity;
  final double forecastDailyDemand;
  final String forecastConfidence;
  final int reorderPoint;
  final int recommendedQuantity;
  final String selectedSupplierUid;
  final String selectedSupplierName;
  final double unitPrice;
  final int estimatedDeliveryDays;
  final double lineTotal;
  final String explanation;
  final List<SupplierComparison> supplierComparisons;
  final List<String> dataFlags;
}

class ReplenishmentProposal {
  const ReplenishmentProposal({
    required this.id,
    required this.status,
    required this.version,
    required this.totalCost,
    required this.items,
    required this.expiresAt,
    this.deliveryTotal = 0,
    this.createdAt,
  });

  factory ReplenishmentProposal.fromJson(Map<String, dynamic> json) =>
      ReplenishmentProposal(
        id: json['id'] as String? ?? json['proposalId'] as String? ?? '',
        status: json['status'] as String? ?? 'pending_approval',
        version: (json['version'] as num?)?.toInt() ?? 1,
        totalCost: (json['totalCost'] as num?)?.toDouble() ?? 0,
        items: (json['items'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(ReplenishmentProposalItem.fromJson)
            .toList(growable: false),
        expiresAt: json['expiresAt'],
        deliveryTotal: (json['deliveryTotal'] as num?)?.toDouble() ?? 0,
        createdAt: _parseTimestamp(json['createdAt']),
      );

  final String id;
  final String status;
  final int version;
  final double totalCost;
  final List<ReplenishmentProposalItem> items;
  final Object? expiresAt;
  final double deliveryTotal;
  final DateTime? createdAt;

  static DateTime? _parseTimestamp(Object? value) {
    final seconds = value is Map ? value['_seconds'] : null;
    return seconds is num
        ? DateTime.fromMillisecondsSinceEpoch(seconds.toInt() * 1000)
        : null;
  }
}

/// A product the agent could not include, with the reason code.
class ReplenishmentDiagnostic {
  const ReplenishmentDiagnostic({
    required this.productName,
    required this.reason,
  });

  final String productName;
  final String reason;
}

class ReplenishmentRunResult {
  const ReplenishmentRunResult({this.proposal, this.diagnostics = const []});

  final ReplenishmentProposal? proposal;
  final List<ReplenishmentDiagnostic> diagnostics;
}

abstract interface class ReplenishmentService {
  Future<ReplenishmentRunResult> runReplenishment();

  Future<List<ReplenishmentProposal>> getProposals();

  Future<ReplenishmentProposal> updateProposalItems(
    String proposalId,
    List<Map<String, Object?>> updates,
  );

  Future<List<String>> approveProposal(
    String proposalId, {
    required int version,
  });

  Future<void> rejectProposal(String proposalId, {String reason = ''});

  Future<String> askProposal(String proposalId, String question);
}

class ReplenishmentApi implements ReplenishmentService {
  ReplenishmentApi({http.Client? client, FirebaseAuth? auth, String? baseUrl})
    : _client = client ?? http.Client(),
      _auth = auth ?? FirebaseAuth.instance,
      _baseUrl =
          baseUrl ?? backendBaseUrl;

  final http.Client _client;
  final FirebaseAuth _auth;
  final String _baseUrl;

  void close() => _client.close();

  @override
  Future<ReplenishmentRunResult> runReplenishment() async {
    final payload = await _request('POST', 'agent/replenishment/run', {});
    final proposal = payload['proposal'];
    final diagnostics = payload['diagnostics'];
    return ReplenishmentRunResult(
      proposal: proposal is Map<String, dynamic>
          ? ReplenishmentProposal.fromJson(proposal)
          : null,
      diagnostics: [
        if (diagnostics is List)
          for (final entry in diagnostics)
            if (entry is Map)
              ReplenishmentDiagnostic(
                productName: entry['productName'] as String? ?? 'Product',
                reason: entry['reason'] as String? ?? '',
              ),
      ],
    );
  }

  @override
  Future<List<ReplenishmentProposal>> getProposals() async {
    final payload = await _request('GET', 'agent/proposals', null);
    final list = payload['proposals'];
    if (list is! List) return const [];
    return list
        .whereType<Map<String, dynamic>>()
        .map(ReplenishmentProposal.fromJson)
        .toList(growable: false);
  }

  @override
  Future<ReplenishmentProposal> updateProposalItems(
    String proposalId,
    List<Map<String, Object?>> updates,
  ) async {
    final payload = await _request(
      'PATCH',
      'agent/proposals/$proposalId',
      {'updates': updates},
    );
    final proposal = payload['proposal'];
    if (proposal is! Map<String, dynamic>) {
      throw const ReplenishmentApiException(
        'Server returned an invalid updated proposal.',
      );
    }
    return ReplenishmentProposal.fromJson(proposal);
  }

  @override
  Future<List<String>> approveProposal(
    String proposalId, {
    required int version,
  }) async {
    final payload = await _request(
      'POST',
      'agent/proposals/$proposalId/approve',
      {'version': version},
    );
    final orderIds = payload['purchaseOrderIds'];
    if (orderIds is List) {
      return orderIds.whereType<String>().toList(growable: false);
    }
    return const [];
  }

  @override
  Future<void> rejectProposal(String proposalId, {String reason = ''}) async {
    await _request('POST', 'agent/proposals/$proposalId/reject', {
      'reason': reason,
    });
  }

  @override
  Future<String> askProposal(String proposalId, String question) async {
    final payload = await _request('POST', 'agent/proposals/$proposalId/ask', {
      'question': question,
    });
    return payload['answer'] as String? ?? 'No answer available.';
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path,
    Map<String, Object?>? body,
  ) async {
    final baseUrl = _baseUrl.trim();
    final baseUri = Uri.tryParse(baseUrl);
    if (baseUrl.isEmpty ||
        baseUri == null ||
        !['http', 'https'].contains(baseUri.scheme) ||
        baseUri.host.isEmpty) {
      throw const ReplenishmentApiException(
        'Backend API URL is not configured. Set VOICE_SALES_API_BASE_URL.',
      );
    }
    final user = _auth.currentUser;
    if (user == null) {
      throw const ReplenishmentApiException('Sign in before using AI replenishment.');
    }
    final uri = baseUri.replace(
      path: '${baseUri.path.replaceFirst(RegExp(r'/$'), '')}/$path',
    );

    Future<http.Response> sendWithToken(String token) {
      final headers = {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      };
      const timeout = backendTimeout;
      if (method == 'GET') {
        return _client.get(uri, headers: headers).timeout(timeout);
      } else if (method == 'PATCH') {
        return _client
            .patch(uri, headers: headers, body: jsonEncode(body))
            .timeout(timeout);
      }
      return _client
          .post(uri, headers: headers, body: jsonEncode(body))
          .timeout(timeout);
    }

    late http.Response response;
    try {
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) {
        throw const ReplenishmentApiException('Could not get authentication token.');
      }
      response = await sendWithToken(token);
      if (response.statusCode == 401) {
        final refreshed = await user.getIdToken(true);
        if (refreshed != null && refreshed.isNotEmpty) {
          response = await sendWithToken(refreshed);
        }
      }
    } on TimeoutException {
      throw const ReplenishmentApiException(
        'The server took too long to answer. Try again.',
      );
    } on http.ClientException {
      throw const ReplenishmentApiException(backendUnreachableMessage);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      String message = 'Request failed (HTTP ${response.statusCode}).';
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['error'] is String) {
          message = decoded['error'] as String;
        }
      } catch (_) {}
      throw ReplenishmentApiException(message);
    }
    final decoded = jsonDecode(response.body);
    if (decoded is Map<String, dynamic>) return decoded;
    throw const ReplenishmentApiException('Invalid JSON response from server.');
  }
}
