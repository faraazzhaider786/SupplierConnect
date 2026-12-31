import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'package:supplier_connect/business_data_repository.dart';
import 'package:supplier_connect/replenishment_api.dart';
import 'package:supplier_connect/voice_sales_api.dart';
import 'package:supplier_connect/wholesaler_workspace.dart';

const _primary = Color(0xFF087F5B);
const _navy = Color(0xFF172B3A);
const _background = Color(0xFFF7F9F8);
const _surface = Colors.white;
const _text = Color(0xFF202B33);
const _muted = Color(0xFF5F6B73);
const _border = Color(0xFFE3E8E6);
const _success = Color(0xFF1B6E35);
const _successTint = Color(0xFFE6F4EA);
const _warning = Color(0xFF805300);
const _warningTint = Color(0xFFFFF3D6);

enum _WorkspaceScreen {
  dashboard,
  notifications,
  marketplace,
  supplier,
  product,
  purchaseCart,
  checkout,
  purchaseOrder,
  confirmReceived,
  setPrices,
  inventoryUpdated,
  inventory,
  addInventory,
  sugar,
  ledger,
  adjustStock,
  sales,
  voiceSales,
  newSale,
  salesCart,
  saleComplete,
  salesHistory,
  saleDetail,
  assistant,
  reorderAdvice,
  reviewDraft,
  profile,
  editProfile,
  settings,
  reports,
}

class SupplierWorkspace extends StatefulWidget {
  const SupplierWorkspace({
    super.key,
    this.isWholesaler = false,
    this.repository,
    this.onSignOut,
    this.voiceSalesApi,
    this.replenishmentApi,
  });

  final bool isWholesaler;
  final BusinessDataRepository? repository;
  final Future<void> Function()? onSignOut;
  final VoiceSalesService? voiceSalesApi;
  final ReplenishmentService? replenishmentApi;

  @override
  State<SupplierWorkspace> createState() => _SupplierWorkspaceState();
}

class _SupplierWorkspaceState extends State<SupplierWorkspace> {
  _WorkspaceScreen _screen = _WorkspaceScreen.dashboard;
  int _cartQuantity = 1;
  late final BusinessDataRepository _repository =
      widget.repository ?? BusinessDataRepository();
  late final _CachedRecordStream _marketProductsStream = _cachedStream(
    () => _repository.watchProducts(),
  );
  late final _CachedRecordStream _ordersStream = _cachedStream(
    () => _repository.watchOrders(asSupplier: false),
  );
  late final _CachedRecordStream _inventoryCachedStream = _cachedStream(
    () => _repository.watchInventory(),
  );
  late final _CachedRecordStream _salesCachedStream = _cachedStream(
    () => _repository.watchSales(),
  );
  late final _CachedRecordStream _notificationsStream = _cachedStream(
    () => _repository.watchNotifications(),
  );

  Stream<List<BusinessRecord>> get _marketProducts => _marketProductsStream.stream;
  Stream<List<BusinessRecord>> get _orders => _ordersStream.stream;
  Stream<List<BusinessRecord>> get _inventoryStream => _inventoryCachedStream.stream;
  Stream<List<BusinessRecord>> get _salesStream => _salesCachedStream.stream;
  BusinessRecord? _selectedProduct;
  BusinessRecord? _selectedOrder;
  BusinessRecord? _selectedInventory;
  BusinessRecord? _selectedSale;
  final List<Map<String, Object?>> _purchaseItems = [];
  final List<Map<String, Object?>> _saleItems = [];
  final _voiceSpeech = SpeechToText();
  final _voiceTranscript = TextEditingController();
  final List<VoiceSalesPreviewItem> _voiceSalesItems = [];
  VoiceSalesApi? _ownedVoiceSalesApi;
  ReplenishmentApi? _ownedReplenishmentApi;
  ReplenishmentProposal? _activeProposal;
  List<ReplenishmentProposal> _proposals = const [];
  List<ReplenishmentDiagnostic> _diagnostics = const [];
  bool _proposalBusy = false;
  String? _proposalError;
  String? _proposalMessage;
  final Map<String, int> _receivedQuantities = {};
  bool _voiceSpeechInitialized = false;
  bool _voiceSpeechAvailable = false;
  bool _voiceListening = false;
  bool _voiceBusy = false;
  String? _voiceError;
  String? _voiceMessage;
  bool _voiceInUrdu = false;
  bool _voiceReceiptReady = false;
  String? _pendingVoiceSaleId;
  String? _pendingVoiceSignature;
  String? _pendingManualSaleId;
  String? _pendingManualSignature;
  String? _pendingOrderId;
  String? _pendingAdjustId;
  String? _pendingReceiptId;
  List<Map<String, Object?>> _lastSaleItems = [];
  String? _lastSaleId;
  double _lastSaleTotal = 0;
  Object? _lastSaleDate;
  BusinessRecord? _wholesaler;
  String? _wholesalerError;
  String _deliveryAddress = '';
  String _orderNotes = '';
  String _buyerBusinessName = '';
  String _buyerPhoneNumber = '';
  String _adjustReason = '';
  String _searchQuery = '';
  String _inventorySearch = '';
  String _saleSearch = '';
  int _historyLimit = 50;
  String _orderFilter = 'All';
  bool _pricingReceivedStock = false;
  final Map<String, String> _itemForm = {};
  final Map<String, String> _profileForm = {};
  BusinessRecord? _editedProfile;
  int _adjustQuantity = 1;
  String _adjustDirection = 'Damaged';
  bool _isWriting = false;
  String? _writeError;
  String _category = 'All';

  VoiceSalesService get _voiceSalesApi =>
      widget.voiceSalesApi ?? (_ownedVoiceSalesApi ??= VoiceSalesApi());

  ReplenishmentService get _replenishmentApi =>
      widget.replenishmentApi ?? (_ownedReplenishmentApi ??= ReplenishmentApi());

  _CachedRecordStream _cachedStream(
    Stream<List<BusinessRecord>> Function() create,
  ) => _CachedRecordStream(create);

  Stream<List<BusinessRecord>> _safeStream(
    Stream<List<BusinessRecord>> Function() create,
  ) {
    try {
      return create();
    } catch (error) {
      return Stream<List<BusinessRecord>>.error(error);
    }
  }

  Future<void> _write(
    Future<dynamic> Function() operation, {
    VoidCallback? onSuccess,
  }) async {
    if (_isWriting) return;
    setState(() {
      _isWriting = true;
      _writeError = null;
    });
    try {
      await operation();
      if (mounted) onSuccess?.call();
    } catch (error) {
      if (mounted) setState(() => _writeError = error.toString());
    } finally {
      if (mounted) setState(() => _isWriting = false);
    }
  }

  Widget _records(
    Stream<List<BusinessRecord>> stream, {
    required String emptyMessage,
    required Widget Function(List<BusinessRecord> records) builder,
  }) => _RecordStreamView(
    stream: stream,
    builder: builder,
    emptyBuilder: () => _messagePanel(emptyMessage),
    errorBuilder: (error) =>
        _messagePanel('Unable to load business data: $error', error: true),
  );

  Widget _messagePanel(String message, {bool error = false}) => _panel(
    color: error ? const Color(0xFFFDEBE9) : _surface,
    child: Row(
      children: [
        Icon(
          error ? Icons.error_outline : Icons.inbox_outlined,
          color: error ? const Color(0xFFB42318) : _muted,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            message,
            style: TextStyle(color: error ? const Color(0xFFB42318) : _muted),
          ),
        ),
      ],
    ),
  );

  String _dateText(Object? value) {
    DateTime? date;
    if (value is DateTime) date = value;
    if (value != null && date == null) {
      try {
        date = (value as dynamic).toDate() as DateTime;
      } catch (_) {}
    }
    if (date == null) return 'Date unavailable';
    return '${date.day} ${_month(date.month)} ${date.year}';
  }

  String _month(int month) => const [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ][month - 1];

  String _recordName(BusinessRecord record) =>
      record.text('name', record.text('productName', 'Unnamed item'));

  String _price(num value) {
    if (value == value.roundToDouble()) return 'Rs. ${_money(value.round())}';
    final parts = value.toStringAsFixed(2).split('.');
    return 'Rs. ${_money(int.parse(parts.first))}.${parts.last}';
  }

  /// The newest copy of [selected], so an open page never shows old values.
  BusinessRecord _latest(
    List<BusinessRecord> records,
    BusinessRecord selected,
  ) => records.firstWhere(
    (record) => record.id == selected.id,
    orElse: () => selected,
  );

  DateTime? _dateOf(Object? value) {
    if (value is DateTime) return value;
    if (value == null) return null;
    try {
      return (value as dynamic).toDate() as DateTime;
    } catch (_) {
      return null;
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _signOut() async {
    try {
      if (widget.onSignOut != null) {
        await widget.onSignOut!();
      } else {
        await _repository.signOut();
      }
    } catch (error) {
      if (mounted) setState(() => _writeError = error.toString());
    }
  }

  String _initials(String value) {
    final words = value
        .trim()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty);
    return words
        .take(2)
        .map((word) => word.substring(0, 1).toUpperCase())
        .join();
  }

  Future<void> _promptSaleItem(BusinessRecord item) async {
    var quantityText = '1';
    var priceText = item.amount('retailPrice') > 0
        ? _plainNumber(item.amount('retailPrice'))
        : '';
    final entered = await showDialog<(int, double)>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Add ${_recordName(item)}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              key: const ValueKey('sale-quantity'),
              initialValue: quantityText,
              onChanged: (value) => quantityText = value,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Quantity'),
            ),
            TextFormField(
              key: const ValueKey('sale-price'),
              initialValue: priceText,
              onChanged: (value) => priceText = value,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Sale price per unit (Rs.)',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final quantity = int.tryParse(quantityText.trim());
              final price = double.tryParse(priceText.trim());
              if (quantity == null ||
                  quantity <= 0 ||
                  price == null ||
                  price <= 0) {
                return;
              }
              Navigator.pop(context, (quantity, price));
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (entered == null || !mounted) return;
    if (entered.$1 > item.number('quantity')) {
      setState(
        () => _writeError =
            'Only ${item.number('quantity')} ${item.text('unit', 'units')} of ${_recordName(item)} in stock.',
      );
      return;
    }
    if (_saleItems.any((saleItem) => saleItem['inventoryId'] == item.id)) {
      setState(
        () => _writeError = 'This stock item is already in the cart. Remove it before adding it again.',
      );
      return;
    }
    setState(() {
      _saleItems.add({
        'inventoryId': item.id,
        'productName': _recordName(item),
        'unit': item.text('unit', 'unit'),
        'quantity': entered.$1,
        'unitPrice': entered.$2,
      });
    });
  }

  static const _titles = <_WorkspaceScreen, (String, String)>{
    _WorkspaceScreen.dashboard: ('Dashboard', 'Your shop workspace'),
    _WorkspaceScreen.notifications: ('Notifications', 'Business updates'),
    _WorkspaceScreen.marketplace: (
      'Supplier Marketplace',
      'Available products',
    ),
    _WorkspaceScreen.supplier: ('Supplier Products', 'Available catalog'),
    _WorkspaceScreen.product: ('Product Details', 'Catalog item'),
    _WorkspaceScreen.purchaseCart: ('Purchase Cart', 'Selected products'),
    _WorkspaceScreen.checkout: ('Checkout', 'Review your order'),
    _WorkspaceScreen.purchaseOrder: ('Purchase Orders', 'Your order history'),
    _WorkspaceScreen.confirmReceived: (
      'Confirm Received Stock',
      'Delivered order details',
    ),
    _WorkspaceScreen.setPrices: ('Price & Restock', 'Settings for this item'),
    _WorkspaceScreen.inventoryUpdated: (
      'Inventory Updated',
      'Order received successfully',
    ),
    _WorkspaceScreen.inventory: ('Inventory', 'Your shop stock'),
    _WorkspaceScreen.addInventory: (
      'Add Product',
      'Stock already on your shelves',
    ),
    _WorkspaceScreen.sugar: ('Inventory Item', 'Stock details'),
    _WorkspaceScreen.ledger: ('Stock Ledger', 'Newest first'),
    _WorkspaceScreen.adjustStock: ('Adjust Stock', 'Recorded in the ledger'),
    _WorkspaceScreen.sales: ('Sales', 'Completed sales'),
    _WorkspaceScreen.voiceSales: (
      'Voice Sales Entry',
      'Speak items and confirm stock changes',
    ),
    _WorkspaceScreen.newSale: ('New Sale', 'Tap Add to build the bill'),
    _WorkspaceScreen.salesCart: (
      'Sales Cart',
      'Stock changes only on completion',
    ),
    _WorkspaceScreen.saleComplete: ('Receipt', 'Saved sale'),
    _WorkspaceScreen.salesHistory: ('Sales History', 'All completed sales'),
    _WorkspaceScreen.saleDetail: ('Sale Details', 'Receipt'),
    _WorkspaceScreen.assistant: (
      'Inventory Intelligence',
      'Forecasts, reorder points & stock health',
    ),
    _WorkspaceScreen.reorderAdvice: (
      'Reorder Advice',
      'Items below reorder point',
    ),
    _WorkspaceScreen.reviewDraft: (
      'AI Replenishment Proposal',
      'Review, edit and approve once',
    ),
    _WorkspaceScreen.profile: ('Profile', 'Account details'),
    _WorkspaceScreen.editProfile: ('Edit Profile', 'Business and contact details'),
    _WorkspaceScreen.settings: ('Settings', 'Account and support'),
    _WorkspaceScreen.reports: ('Reports', 'Live business overview'),
  };

  void _go(_WorkspaceScreen screen) => setState(() {
    _screen = screen;
    _writeError = null;
  });

  void _back() {
    const parents = <_WorkspaceScreen, _WorkspaceScreen>{
      _WorkspaceScreen.notifications: _WorkspaceScreen.dashboard,
      _WorkspaceScreen.marketplace: _WorkspaceScreen.dashboard,
      _WorkspaceScreen.supplier: _WorkspaceScreen.marketplace,
      _WorkspaceScreen.product: _WorkspaceScreen.supplier,
      _WorkspaceScreen.purchaseCart: _WorkspaceScreen.product,
      _WorkspaceScreen.checkout: _WorkspaceScreen.purchaseCart,
      _WorkspaceScreen.purchaseOrder: _WorkspaceScreen.dashboard,
      _WorkspaceScreen.confirmReceived: _WorkspaceScreen.purchaseOrder,
      _WorkspaceScreen.setPrices: _WorkspaceScreen.sugar,
      _WorkspaceScreen.inventoryUpdated: _WorkspaceScreen.inventory,
      _WorkspaceScreen.inventory: _WorkspaceScreen.dashboard,
      _WorkspaceScreen.addInventory: _WorkspaceScreen.inventory,
      _WorkspaceScreen.sugar: _WorkspaceScreen.inventory,
      _WorkspaceScreen.ledger: _WorkspaceScreen.sugar,
      _WorkspaceScreen.adjustStock: _WorkspaceScreen.sugar,
      _WorkspaceScreen.sales: _WorkspaceScreen.dashboard,
      _WorkspaceScreen.voiceSales: _WorkspaceScreen.sales,
      _WorkspaceScreen.newSale: _WorkspaceScreen.sales,
      _WorkspaceScreen.salesCart: _WorkspaceScreen.newSale,
      _WorkspaceScreen.saleComplete: _WorkspaceScreen.sales,
      _WorkspaceScreen.salesHistory: _WorkspaceScreen.sales,
      _WorkspaceScreen.saleDetail: _WorkspaceScreen.salesHistory,
      _WorkspaceScreen.assistant: _WorkspaceScreen.dashboard,
      _WorkspaceScreen.reorderAdvice: _WorkspaceScreen.assistant,
      _WorkspaceScreen.reviewDraft: _WorkspaceScreen.assistant,
      _WorkspaceScreen.profile: _WorkspaceScreen.dashboard,
      _WorkspaceScreen.editProfile: _WorkspaceScreen.profile,
      _WorkspaceScreen.settings: _WorkspaceScreen.profile,
      _WorkspaceScreen.reports: _WorkspaceScreen.profile,
    };
    _go(parents[_screen] ?? _WorkspaceScreen.dashboard);
  }

  int get _navIndex {
    switch (_screen) {
      case _WorkspaceScreen.marketplace:
      case _WorkspaceScreen.supplier:
      case _WorkspaceScreen.product:
      case _WorkspaceScreen.purchaseCart:
      case _WorkspaceScreen.checkout:
        return 1;
      case _WorkspaceScreen.inventory:
      case _WorkspaceScreen.addInventory:
      case _WorkspaceScreen.sugar:
      case _WorkspaceScreen.ledger:
      case _WorkspaceScreen.adjustStock:
      case _WorkspaceScreen.setPrices:
      case _WorkspaceScreen.inventoryUpdated:
        return 2;
      case _WorkspaceScreen.purchaseOrder:
      case _WorkspaceScreen.confirmReceived:
        return 3;
      case _WorkspaceScreen.profile:
      case _WorkspaceScreen.editProfile:
      case _WorkspaceScreen.settings:
      case _WorkspaceScreen.reports:
        return 4;
      default:
        return 0;
    }
  }

  @override
  void dispose() {
    _voiceTranscript.dispose();
    unawaited(_voiceSpeech.cancel());
    _ownedVoiceSalesApi?.close();
    _ownedReplenishmentApi?.close();
    _marketProductsStream.dispose();
    _ordersStream.dispose();
    _inventoryCachedStream.dispose();
    _salesCachedStream.dispose();
    _notificationsStream.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isWholesaler) {
      return WholesalerWorkspace(repository: _repository, onSignOut: _signOut);
    }

    final title = _titles[_screen]!;
    return PopScope(
      canPop: _screen == _WorkspaceScreen.dashboard,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _screen != _WorkspaceScreen.dashboard) _back();
      },
      child: ColoredBox(
      color: _background,
      child: Column(
        children: [
          _header(title.$1, title.$2),
          Expanded(
            child: SingleChildScrollView(
              key: ValueKey(_screen),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_writeError != null) ...[
                    _messagePanel('Unable to save: $_writeError', error: true),
                    const SizedBox(height: 10),
                  ],
                  _screenBody(),
                ],
              ),
            ),
          ),
          _bottomNavigation(),
        ],
      ),
      ),
    );
  }

  Widget _header(String title, String subtitle) {
    return Container(
      width: double.infinity,
      color: _navy,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Row(
        children: [
          if (_screen != _WorkspaceScreen.dashboard)
            IconButton(
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 40, height: 40),
              onPressed: _back,
              icon: const Icon(Icons.arrow_back, color: Colors.white),
            )
          else
            const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFFDCE5E8),
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
          if (_screen == _WorkspaceScreen.dashboard)
            IconButton(
              onPressed: () => _go(_WorkspaceScreen.notifications),
              icon: StreamBuilder<List<BusinessRecord>>(
                stream: _notificationsStream.stream,
                builder: (context, snapshot) {
                  final unread = (snapshot.data ?? const <BusinessRecord>[])
                      .where((entry) => entry.data['read'] != true)
                      .length;
                  return Badge(
                    isLabelVisible: unread > 0,
                    label: Text('$unread'),
                    child: const Icon(
                      Icons.notifications_none,
                      color: Colors.white,
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _bottomNavigation() {
    const destinations = [
      (Icons.home_outlined, 'Home', _WorkspaceScreen.dashboard),
      (Icons.storefront_outlined, 'Suppliers', _WorkspaceScreen.marketplace),
      (Icons.inventory_2_outlined, 'Inventory', _WorkspaceScreen.inventory),
      (Icons.receipt_long_outlined, 'Orders', _WorkspaceScreen.purchaseOrder),
      (Icons.person_outline, 'Profile', _WorkspaceScreen.profile),
    ];
    return Container(
      decoration: const BoxDecoration(
        color: _surface,
        border: Border(top: BorderSide(color: _border)),
      ),
      child: NavigationBar(
        height: 66,
        selectedIndex: _navIndex,
        backgroundColor: _surface,
        indicatorColor: const Color(0xFFE6F4EF),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        onDestinationSelected: (index) => _go(destinations[index].$3),
        destinations: [
          for (final destination in destinations)
            NavigationDestination(
              icon: Icon(destination.$1),
              label: destination.$2,
            ),
        ],
      ),
    );
  }

  Widget _screenBody() {
    switch (_screen) {
      case _WorkspaceScreen.dashboard:
        return _dashboard();
      case _WorkspaceScreen.notifications:
        return _notifications();
      case _WorkspaceScreen.marketplace:
        return _marketplace();
      case _WorkspaceScreen.supplier:
        return _supplier();
      case _WorkspaceScreen.product:
        return _productDetails();
      case _WorkspaceScreen.purchaseCart:
        return _purchaseCart();
      case _WorkspaceScreen.checkout:
        return _checkout();
      case _WorkspaceScreen.purchaseOrder:
        return _purchaseOrder();
      case _WorkspaceScreen.confirmReceived:
        return _confirmReceived();
      case _WorkspaceScreen.setPrices:
        return _setPrices();
      case _WorkspaceScreen.inventoryUpdated:
        return _inventoryUpdated();
      case _WorkspaceScreen.inventory:
        return _inventory();
      case _WorkspaceScreen.addInventory:
        return _addInventory();
      case _WorkspaceScreen.sugar:
        return _sugar();
      case _WorkspaceScreen.ledger:
        return _ledger();
      case _WorkspaceScreen.adjustStock:
        return _adjustStock();
      case _WorkspaceScreen.sales:
        return _sales();
      case _WorkspaceScreen.voiceSales:
        return _voiceSales();
      case _WorkspaceScreen.newSale:
        return _newSale();
      case _WorkspaceScreen.salesCart:
        return _salesCart();
      case _WorkspaceScreen.saleComplete:
        return _saleComplete();
      case _WorkspaceScreen.salesHistory:
        return _salesHistory();
      case _WorkspaceScreen.saleDetail:
        return _saleDetail();
      case _WorkspaceScreen.assistant:
        return _assistant();
      case _WorkspaceScreen.reorderAdvice:
        return _reorderAdvice();
      case _WorkspaceScreen.reviewDraft:
        return _reviewDraft();
      case _WorkspaceScreen.profile:
        return _profile();
      case _WorkspaceScreen.editProfile:
        return _editProfile();
      case _WorkspaceScreen.settings:
        return _settings();
      case _WorkspaceScreen.reports:
        return _reports();
    }
  }

  Widget _dashboard() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Assalam-o-Alaikum${_repository.currentDisplayName == null ? '' : ', ${_repository.currentDisplayName}'}',
              style: const TextStyle(color: _muted),
            ),
            const SizedBox(height: 4),
            const Text(
              'Business dashboard',
              style: TextStyle(
                color: _text,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      _records(
        _salesStream,
        emptyMessage: 'No sales recorded yet.',
        builder: (sales) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _metric(
                      'Sales today',
                      _price(_salesTotal(_salesSince(sales, 1))),
                      icon: Icons.trending_up,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _metric(
                      'Last 30 days',
                      _price(_salesTotal(_salesSince(sales, 30))),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _sectionTitle('Recent sales'),
              for (final sale in sales.take(3)) _saleTile(sale),
            ],
          );
        },
      ),
      const SizedBox(height: 8),
      SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          key: const ValueKey('voice-sales-dashboard'),
          onPressed: () => _go(_WorkspaceScreen.voiceSales),
          icon: const Icon(Icons.mic_none),
          label: const Text('Voice Sales Entry'),
        ),
      ),
      const SizedBox(height: 10),
      _records(
        _inventoryStream,
        emptyMessage: 'Inventory is empty.',
        builder: (items) {
          final low = items.where(_isLowStock).toList();
          return Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: _metric('Inventory items', '${items.length}'),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _metric(
                      'Low stock',
                      '${low.length}',
                      tint: low.isEmpty ? _surface : _warningTint,
                    ),
                  ),
                ],
              ),
              if (low.isNotEmpty)
                _listItem(
                  '!',
                  'Restock needed',
                  low.map(_recordName).take(5).join(', '),
                  tint: _warningTint,
                  onTap: () => _go(_WorkspaceScreen.reorderAdvice),
                ),
            ],
          );
        },
      ),
      const SizedBox(height: 12),
      _sectionTitle('Quick actions'),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _smallButton('New Sale', () => _go(_WorkspaceScreen.newSale)),
          _smallButton(
            'Purchase Stock',
            () => _go(_WorkspaceScreen.marketplace),
          ),
          _smallButton('View Inventory', () => _go(_WorkspaceScreen.inventory)),
          _smallButton('Orders', () => _go(_WorkspaceScreen.purchaseOrder)),
          _smallButton(
            'Inventory Intelligence',
            () => _go(_WorkspaceScreen.assistant),
          ),
          _smallButton('AI Proposal', _openProposals),
        ],
      ),
      const SizedBox(height: 16),
      _sectionTitle('Recent orders'),
      const SizedBox(height: 8),
      _records(
        _orders,
        emptyMessage: 'No purchase orders yet.',
        builder: (orders) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '${orders.where((order) => !completedOrderStatuses.contains(order.text('status'))).length} pending of ${orders.length} orders',
                style: const TextStyle(color: _muted),
              ),
            ),
            ...orders
              .take(3)
              .map(
                (order) => _tapPanel(
                  onTap: () {
                    _selectedOrder = order;
                    _go(_WorkspaceScreen.purchaseOrder);
                  },
                  child: _titleLine(
                    order.text('supplierName', 'Supplier'),
                    _price(order.amount('total')),
                    order.text('status', 'Status unknown'),
                  ),
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      _smallButton('View Sales', () => _go(_WorkspaceScreen.sales)),
    ],
  );

  bool _isLowStock(BusinessRecord item) =>
      item.number('quantity') <= _computedRop(item);

  /// Sales of the last [days] calendar days, today included.
  List<BusinessRecord> _salesSince(List<BusinessRecord> sales, int days) {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day - (days - 1));
    return sales.where((sale) {
      final date = _dateOf(sale.data['createdAt']);
      // A sale saved a moment ago may not have its server time yet.
      return date == null || !date.isBefore(start);
    }).toList();
  }

  double _salesTotal(List<BusinessRecord> sales) =>
      sales.fold<double>(0, (sum, sale) => sum + sale.amount('total'));

  /// Sales are numbered 1, 2, 3… from the oldest. The list is newest first.
  String _saleName(String? saleId) {
    final sales = _salesCachedStream.latest;
    final index = sales.indexWhere((sale) => sale.id == saleId);
    return index < 0 ? 'New sale' : 'Sale ${sales.length - index}';
  }

  Widget _saleTile(BusinessRecord sale) => _listItem(
    'Sa',
    _saleName(sale.id),
    '${_dateText(sale.data['createdAt'])} · ${countOf(sale.items.length, 'item')}',
    badge: _price(sale.amount('total')),
    onTap: () {
      _selectedSale = sale;
      _go(_WorkspaceScreen.saleDetail);
    },
  );

  Widget _notifications() => _records(
    _notificationsStream.stream,
    emptyMessage: 'No notifications yet.',
    builder: (entries) {
      final unread = entries
          .where((entry) => entry.data['read'] != true)
          .toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (unread.isNotEmpty)
            _outlinedButton(
              'Mark all as read',
              () => _write(
                () => _repository.markNotificationsRead(
                  unread.map((entry) => entry.id),
                ),
              ),
            ),
          for (final entry in entries)
            _listItem(
              entry.data['read'] == true ? '✓' : '•',
              entry.text('title', 'Update'),
              '${entry.text('body')}\n${_dateText(entry.data['createdAt'])}',
              tint: entry.data['read'] == true ? _surface : _successTint,
              onTap: () => _openNotification(entry),
            ),
        ],
      );
    },
  );

  void _openNotification(BusinessRecord entry) {
    if (entry.data['read'] != true) {
      unawaited(
        _repository.markNotificationsRead([entry.id]).catchError((Object _) {}),
      );
    }
    switch (entry.text('type')) {
      case 'proposal_ready':
        _openProposals();
      case 'low_stock':
        _go(_WorkspaceScreen.reorderAdvice);
      default:
        for (final order in _ordersStream.latest) {
          if (order.id == entry.text('orderId')) _selectedOrder = order;
        }
        _orderFilter = 'All';
        _go(_WorkspaceScreen.purchaseOrder);
    }
  }

  void _openProposals() {
    _go(_WorkspaceScreen.reviewDraft);
    unawaited(_loadPendingProposal());
  }

  Future<void> _loadWholesaler(
    String wholesalerUid, {
    bool refresh = false,
  }) async {
    if (wholesalerUid.isEmpty) return;
    if (!refresh && _wholesaler?.id == wholesalerUid) return;
    setState(() {
      _wholesaler = null;
      _wholesalerError = null;
    });
    try {
      final details = await _repository.loadWholesaler(wholesalerUid);
      if (mounted) setState(() => _wholesaler = details);
    } catch (error) {
      if (mounted) setState(() => _wholesalerError = error.toString());
    }
  }

  double get _deliveryCharge => _wholesaler?.amount('deliveryCharge') ?? 0;

  double get _cartTotal => _purchaseItems.fold<double>(
    0,
    (total, item) =>
        total + (item['quantity'] as num) * (item['unitPrice'] as num),
  );

  String _addressText(Object? address) => address is Map
      ? [
          address['street'],
          address['area'],
          address['city'],
          address['province'],
        ].whereType<String>().where((part) => part.isNotEmpty).join(', ')
      : '';

  Widget _wholesalerDetails() {
    final details = _wholesaler;
    if (details == null) {
      return _info(_wholesalerError ?? 'Loading wholesaler details…');
    }
    final address = _addressText(details.data['address']);
    return _panel(
      child: Column(
        children: [
          _keyValue('Business', details.text('businessName'), strong: true),
          _keyValue('Owner', details.text('ownerName', 'Not provided')),
          _keyValue('Type', details.text('businessType', 'Not provided')),
          _keyValue('Phone', details.text('phoneNumber', 'Not provided')),
          _keyValue('Location', address.isEmpty ? 'Not provided' : address),
          _keyValue(
            'Delivery charge',
            _deliveryCharge > 0 ? _price(_deliveryCharge) : 'Free',
          ),
        ],
      ),
    );
  }

  Widget _marketplace() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _searchBox(
        'Search wholesalers or products',
        initial: _searchQuery,
        onChanged: (value) =>
            setState(() => _searchQuery = value.trim().toLowerCase()),
      ),
      const SizedBox(height: 10),
      _records(
        _marketProducts,
        emptyMessage: 'No supplier products are available right now.',
        builder: (products) {
          final categories = {
            for (final product in products) product.text('category').trim(),
          }.where((category) => category.isNotEmpty).toList()..sort();
          final category = categories.contains(_category) ? _category : 'All';
          final filtered = products.where((product) {
            final query = _searchQuery;
            final matchesQuery =
                query.isEmpty ||
                '${_recordName(product)} ${product.text('brand')} ${product.text('ownerName')}'
                    .toLowerCase()
                    .contains(query);
            return matchesQuery &&
                (category == 'All' ||
                    product.text('category').trim() == category);
          }).toList();
          final seenSuppliers = <String>{};
          final suppliers = filtered.where((product) {
            final supplierId = product.text('ownerUid');
            return seenSuppliers.add(
              supplierId.isEmpty ? product.text('ownerName') : supplierId,
            );
          }).toList();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _choiceRow(
                ['All', ...categories],
                selected: category,
                onSelect: (item) => setState(() => _category = item),
              ),
              const SizedBox(height: 14),
              _sectionTitle('Suppliers'),
              if (suppliers.isEmpty)
                _messagePanel('No suppliers match the current filters.')
              else
                for (final supplier in suppliers)
                  _tapPanel(
                    onTap: () {
                      _selectedProduct = supplier;
                      _go(_WorkspaceScreen.supplier);
                      unawaited(_loadWholesaler(supplier.text('ownerUid')));
                    },
                    child: _listRow(
                      _initials(supplier.text('ownerName', 'Supplier')),
                      supplier.text('ownerName', 'Supplier'),
                      'Browse available products',
                    ),
                  ),
              const SizedBox(height: 8),
              _sectionTitle('Available products'),
              for (final product in filtered)
                _listItem(
                  _initials(_recordName(product)),
                  _recordName(product),
                  '${product.text('brand')} · ${_price(product.amount('price'))}/${product.text('unit', 'unit')} · Min ${product.number('minimumOrder')} · Lead ${product.number('leadTimeDays', 2)} days',
                  badge: product.text('ownerName', 'Supplier'),
                  onTap: () {
                    _selectedProduct = product;
                    _cartQuantity = product
                        .number('minimumOrder', 1)
                        .clamp(1, 1000000);
                    _go(_WorkspaceScreen.product);
                  },
                ),
              if (filtered.isEmpty)
                _messagePanel(
                  'No products match the selected search and category.',
                ),
            ],
          );
        },
      ),
    ],
  );

  Widget _supplier() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _sectionTitle(
        _selectedProduct?.text('ownerName', 'Supplier catalog') ??
            'Supplier catalog',
      ),
      const SizedBox(height: 8),
      _wholesalerDetails(),
      const SizedBox(height: 8),
      _records(
        _marketProducts,
        emptyMessage: 'This supplier has no available products.',
        builder: (products) {
          final supplierUid = _selectedProduct?.text('ownerUid');
          final supplierProducts = products
              .where(
                (product) =>
                    supplierUid == null ||
                    product.text('ownerUid') == supplierUid,
              )
              .toList();
          if (supplierProducts.isEmpty) {
            return _messagePanel(
              'No products are available from this supplier.',
            );
          }
          return Column(
            children: supplierProducts
                .map(
                  (product) => _listItem(
                    _initials(_recordName(product)),
                    _recordName(product),
                    '${_price(product.amount('price'))}/${product.text('unit', 'unit')} · Min ${product.number('minimumOrder')} · Lead ${product.number('leadTimeDays', 2)} days',
                    badge: 'View',
                    onTap: () {
                      _selectedProduct = product;
                      _cartQuantity = product
                          .number('minimumOrder', 1)
                          .clamp(1, 1000000);
                      _go(_WorkspaceScreen.product);
                    },
                  ),
                )
                .toList(),
          );
        },
      ),
      const SizedBox(height: 12),
      _primaryButton(
        'Browse all products',
        () => _go(_WorkspaceScreen.marketplace),
      ),
    ],
  );

  Widget _productDetails() {
    final product = _selectedProduct;
    if (product == null) {
      return _messagePanel('Select a product from the catalog first.');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _panel(
          color: const Color(0xFFEAF3F0),
          child: const Center(
            child: Icon(Icons.inventory_2_outlined, size: 78, color: _primary),
          ),
        ),
        const SizedBox(height: 12),
        _panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionTitle(_recordName(product)),
              const SizedBox(height: 4),
              Text(
                'Brand: ${product.text('brand', 'Not provided')}',
                style: const TextStyle(color: _muted),
              ),
              const SizedBox(height: 12),
              _keyValue('Wholesale price', _price(product.amount('price'))),
              _keyValue('Package', product.text('unit', 'unit')),
              _keyValue(
                'Available',
                '${product.number('stock')} ${product.text('unit', 'units')}',
              ),
              _keyValue(
                'Minimum order',
                '${product.number('minimumOrder')} ${product.text('unit', 'units')}',
              ),
              _keyValue(
                'Supplier lead time',
                '${product.number('leadTimeDays', 2)} days',
              ),
              _keyValue('Supplier', product.text('ownerName', 'Supplier')),
              if (product.text('description').isNotEmpty)
                _keyValue('Description', product.text('description')),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _quantityControl(product.text('unit', 'units')),
        const SizedBox(height: 12),
        _primaryButton('Add to Cart', () {
          final sameSupplier =
              _purchaseItems.isEmpty ||
              _purchaseItems.every(
                (item) => item['supplierUid'] == product.text('ownerUid'),
              );
          if (!sameSupplier) {
            setState(
              () => _writeError =
                  'A purchase cart can contain products from one supplier.',
            );
            return;
          }
          final stock = product.number('stock');
          final index = _purchaseItems.indexWhere(
            (item) => item['productId'] == product.id,
          );
          final inCart = index < 0
              ? 0
              : (_purchaseItems[index]['quantity'] as num).toInt();
          if (inCart + _cartQuantity > stock) {
            setState(
              () => _writeError = inCart == 0
                  ? 'Only $stock available.'
                  : 'Only $stock available and $inCart already in your cart.',
            );
            return;
          }
          final line = <String, Object?>{
            'productId': product.id,
            'productName': _recordName(product),
            'unit': product.text('unit', 'unit'),
            'quantity': inCart + _cartQuantity,
            'unitPrice': product.amount('price'),
            'minimumOrder': product.number('minimumOrder', 1),
            'stock': stock,
            'supplierUid': product.text('ownerUid'),
            'supplierName': product.text('ownerName', 'Supplier'),
          };
          if (index < 0) {
            _purchaseItems.add(line);
          } else {
            _purchaseItems[index] = line;
          }
          _pendingOrderId = null;
          _go(_WorkspaceScreen.purchaseCart);
          unawaited(_loadWholesaler(product.text('ownerUid')));
        }),
      ],
    );
  }

  void _changeCartQuantity(int index, int change) {
    final item = _purchaseItems[index];
    final minimum = (item['minimumOrder'] as num).toInt();
    final quantity = (item['quantity'] as num).toInt() + change;
    if (quantity < 1 || quantity < minimum) return;
    if (quantity > (item['stock'] as num)) return;
    setState(() {
      _purchaseItems[index] = {...item, 'quantity': quantity};
      _pendingOrderId = null;
    });
  }

  Widget _purchaseCart() => _purchaseItems.isEmpty
      ? _messagePanel(
          'Your cart is empty. Choose products from the marketplace.',
        )
      : Column(
          children: [
            for (var index = 0; index < _purchaseItems.length; index++) ...[
              _panel(
                child: Column(
                  children: [
                    _keyValue(
                      _purchaseItems[index]['productName'] as String,
                      _price(
                        (_purchaseItems[index]['quantity'] as num) *
                            (_purchaseItems[index]['unitPrice'] as num),
                      ),
                      strong: true,
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${_price(_purchaseItems[index]['unitPrice'] as num)}/${_purchaseItems[index]['unit']} · Min ${_purchaseItems[index]['minimumOrder']}',
                            style: const TextStyle(color: _muted, fontSize: 12),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Decrease quantity',
                          onPressed: () => _changeCartQuantity(index, -1),
                          icon: const Icon(
                            Icons.remove_circle_outline,
                            color: _primary,
                          ),
                        ),
                        Text('${_purchaseItems[index]['quantity']}'),
                        IconButton(
                          tooltip: 'Increase quantity',
                          onPressed: () => _changeCartQuantity(index, 1),
                          icon: const Icon(
                            Icons.add_circle_outline,
                            color: _primary,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Remove product',
                          onPressed: () => setState(() {
                            _purchaseItems.removeAt(index);
                            _pendingOrderId = null;
                          }),
                          icon: const Icon(Icons.delete_outline),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
            const SizedBox(height: 4),
            _panel(child: _orderTotals()),
            const SizedBox(height: 12),
            _primaryButton('Continue to checkout', _openCheckout),
          ],
        );

  Widget _orderTotals() => Column(
    children: [
      _keyValue('Products', _price(_cartTotal)),
      _keyValue(
        'Delivery charge',
        _wholesaler == null
            ? 'Loading…'
            : _deliveryCharge > 0
            ? _price(_deliveryCharge)
            : 'Free',
      ),
      _keyValue('Total', _price(_cartTotal + _deliveryCharge), strong: true),
    ],
  );

  Future<void> _openCheckout() async {
    unawaited(
      _loadWholesaler(
        _purchaseItems.first['supplierUid'] as String,
        refresh: true,
      ),
    );
    try {
      final profile = await _repository
          .watchCurrentProfile()
          .first
          .timeout(const Duration(seconds: 5));
      if (profile != null) {
        if (_deliveryAddress.isEmpty) {
          _deliveryAddress = _addressText(profile.data['address']);
        }
        if (_buyerBusinessName.isEmpty) {
          _buyerBusinessName = profile.text('businessName');
        }
        if (_buyerPhoneNumber.isEmpty) {
          _buyerPhoneNumber = profile.text('phoneNumber');
        }
      }
    } catch (_) {
      // The owner can still type these details.
    }
    if (mounted) _go(_WorkspaceScreen.checkout);
  }

  Widget _checkout() {
    if (_purchaseItems.isEmpty) return _messagePanel('Your cart is empty.');
    final supplierUid = _purchaseItems.first['supplierUid'] as String;
    return Column(
      children: [
        _panel(
          child: Column(
            children: [
              _keyValue(
                'Wholesaler',
                _wholesaler?.text('businessName') ??
                    _purchaseItems.first['supplierName'] as String,
              ),
              const Divider(color: _border),
              for (final item in _purchaseItems)
                _keyValue(
                  '${item['productName']} · ${item['quantity']} ${item['unit']} × ${_price(item['unitPrice'] as num)}',
                  _price(
                    (item['quantity'] as num) * (item['unitPrice'] as num),
                  ),
                ),
              const Divider(color: _border),
              _orderTotals(),
              _keyValue('Payment status', 'Unpaid'),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _editableField(
          'Delivery address',
          initial: _deliveryAddress,
          onChanged: (value) => _deliveryAddress = value,
        ),
        _editableField(
          'Order notes',
          initial: _orderNotes,
          onChanged: (value) => _orderNotes = value,
        ),
        _editableField(
          'Shop / business name',
          initial: _buyerBusinessName,
          onChanged: (value) => _buyerBusinessName = value,
        ),
        _editableField(
          'Contact phone',
          initial: _buyerPhoneNumber,
          onChanged: (value) => _buyerPhoneNumber = value,
        ),
        _info('No online payment. Payment is tracked separately.'),
        if (_wholesalerError != null) ...[
          _messagePanel(_wholesalerError!, error: true),
          _outlinedButton(
            'Load delivery charge again',
            () => unawaited(_loadWholesaler(supplierUid)),
          ),
        ],
        const SizedBox(height: 12),
        _primaryButton(_isWriting ? 'Placing order…' : 'Confirm Order', () {
          if (_deliveryAddress.trim().isEmpty ||
              _buyerBusinessName.trim().isEmpty) {
            setState(
              () => _writeError =
                  'Enter a delivery address and shop name before placing the order.',
            );
            return;
          }
          if (_wholesaler?.id != supplierUid) {
            setState(
              () => _writeError =
                  'Wait until the delivery charge has loaded, then confirm.',
            );
            return;
          }
          // The same ID is sent again after a lost reply, so one order cannot
          // be saved twice.
          final orderId = _pendingOrderId ??= _repository.newSaleId();
          _write(
            () => _repository.placeOrder(
              orderId: orderId,
              supplierUid: supplierUid,
              buyerBusinessName: _buyerBusinessName,
              phoneNumber: _buyerPhoneNumber,
              deliveryAddress: _deliveryAddress,
              notes: _orderNotes,
              expectedTotal: _cartTotal + _deliveryCharge,
              items: [
                for (final item in _purchaseItems)
                  {
                    'productId': item['productId'],
                    'quantity': item['quantity'],
                    'unitPrice': item['unitPrice'],
                  },
              ],
            ),
            onSuccess: () {
              _purchaseItems.clear();
              _pendingOrderId = null;
              _orderNotes = '';
              _selectedOrder = null;
              _orderFilter = 'All';
              _go(_WorkspaceScreen.purchaseOrder);
              _showMessage('Order sent to the wholesaler.');
            },
          );
        }),
      ],
    );
  }

  static const _receivableStatuses = {
    'Dispatched',
    'Delivered',
    'Partially Received',
  };

  Widget _purchaseOrder() => _records(
    _orders,
    emptyMessage: 'You have not placed any purchase orders.',
    builder: (orders) {
      final selected = _selectedOrder == null
          ? null
          : _latest(orders, _selectedOrder!);
      final visible = orders.where((order) {
        final completed = completedOrderStatuses.contains(order.text('status'));
        return switch (_orderFilter) {
          'Pending' => !completed,
          'Completed' => completed,
          'AI orders' => order.text('proposalId').isNotEmpty,
          _ => true,
        };
      }).toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (selected != null) ...[
            _orderDetails(selected),
            const SizedBox(height: 14),
          ],
          _sectionTitle('Purchase orders'),
          const SizedBox(height: 8),
          _choiceRow(
            ['All', 'Pending', 'Completed', 'AI orders'],
            selected: _orderFilter,
            onSelect: (value) => setState(() => _orderFilter = value),
          ),
          if (visible.isEmpty) ...[
            const SizedBox(height: 8),
            _messagePanel('No orders in this list.'),
          ],
          for (final order in visible)
            _listItem(
              'Or',
              order.text('supplierName', 'Supplier'),
              '${_dateText(order.data['createdAt'])} · ${countOf(order.items.length, 'item')} · ${_price(order.amount('total'))}',
              badge: order.text('status', 'Unknown'),
              onTap: () => setState(() => _selectedOrder = order),
            ),
        ],
      );
    },
  );

  Widget _orderDetails(BusinessRecord order) {
    final status = order.text('status', 'Unknown');
    final received = order.items.any(
      (item) => ((item['receivedQuantity'] as num?) ?? 0) > 0,
    );
    return Column(
      children: [
        _statusCard('Order status', status, tint: _successTint),
        const SizedBox(height: 10),
        _panel(
          child: Column(
            children: [
              _keyValue('Wholesaler', order.text('supplierName', 'Supplier')),
              const Divider(color: _border),
              for (final item in order.items)
                _keyValue(
                  item['productName'] as String? ?? 'Product',
                  '${received ? '${item['receivedQuantity'] ?? 0} received of ' : ''}${item['quantity'] ?? 0} ${item['unit'] ?? ''} × ${_price((item['unitPrice'] as num?) ?? 0)}',
                ),
              const Divider(color: _border),
              if (order.amount('deliveryCharge') > 0)
                _keyValue(
                  'Delivery charge',
                  _price(order.amount('deliveryCharge')),
                ),
              if (order.amount('shortfallAmount') > 0) ...[
                _keyValue(
                  'Ordered total',
                  _price(order.amount('orderedTotal')),
                ),
                _keyValue(
                  'Not received',
                  '- ${_price(order.amount('shortfallAmount'))}',
                ),
              ],
              _keyValue('Total', _price(order.amount('total')), strong: true),
              _keyValue(
                'Delivery address',
                order.text('deliveryAddress', 'Not provided'),
              ),
              if (order.text('notes').isNotEmpty)
                _keyValue('Notes', order.text('notes')),
              if (order.data['closedShort'] == true)
                _keyValue('Note', 'Closed with items not received'),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (_receivableStatuses.contains(status))
          _primaryButton('Confirm Received Stock', () {
            _receivedQuantities.clear();
            _pendingReceiptId = null;
            for (final item in order.items) {
              final productId = item['productId'] as String?;
              if (productId == null) continue;
              final ordered = (item['quantity'] as num?)?.toInt() ?? 0;
              final already = (item['receivedQuantity'] as num?)?.toInt() ?? 0;
              _receivedQuantities[productId] =
                  (_receivedQuantities[productId] ?? 0) + ordered - already;
            }
            _go(_WorkspaceScreen.confirmReceived);
          }),
        if (status == 'New' || status == 'Confirmed')
          _outlinedButton(
            _isWriting ? 'Cancelling…' : 'Cancel Order',
            () => _cancelOrder(order),
          ),
      ],
    );
  }

  Future<bool> _confirmDialog(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Go back'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _cancelOrder(BusinessRecord order) async {
    final confirmed = await _confirmDialog(
      'Cancel this order?',
      order.text('status') == 'New'
          ? 'The wholesaler has not accepted it yet.'
          : 'The wholesaler has accepted it but has not prepared it yet.',
      'Cancel order',
    );
    if (!confirmed || !mounted) return;
    await _write(() => _repository.updateOrderStatus(order.id, 'Cancelled'));
  }

  Widget _confirmReceived() {
    final order = _selectedOrder;
    if (order == null) {
      return _messagePanel(
        'Select a delivered or dispatched order to receive its items.',
      );
    }
    final names = <String, BusinessRecord>{};
    final ordered = <String, int>{};
    for (final item in order.items) {
      final productId = item['productId'] as String?;
      if (productId == null) continue;
      names[productId] = BusinessRecord(id: productId, data: item);
      ordered[productId] =
          (ordered[productId] ?? 0) + ((item['quantity'] as num?)?.toInt() ?? 0);
    }
    return Column(
      children: [
        for (final productId in names.keys) ...[
          _panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _keyValue(
                  names[productId]!.text('productName', 'Product'),
                  'Ordered ${ordered[productId]} ${names[productId]!.text('unit')}',
                  strong: true,
                ),
                const SizedBox(height: 8),
                _editableField(
                  'Quantity received now',
                  key: ValueKey('received-$productId'),
                  initial: '${_receivedQuantities[productId] ?? 0}',
                  numeric: true,
                  onChanged: (value) => _receivedQuantities[productId] =
                      int.tryParse(value.trim()) ?? -1,
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        _info(
          'Only the quantities you enter are added to your inventory. Do not count missing or damaged items.',
        ),
        const SizedBox(height: 12),
        _primaryButton(
          _isWriting ? 'Saving…' : 'Confirm Received Stock',
          () => _receiveStock(order, closeOrder: false),
        ),
        _outlinedButton(
          'Confirm and close, the rest is not coming',
          () => _receiveStock(order, closeOrder: true),
        ),
      ],
    );
  }

  Future<void> _receiveStock(
    BusinessRecord order, {
    required bool closeOrder,
  }) async {
    if (_receivedQuantities.values.any((quantity) => quantity < 0)) {
      setState(
        () => _writeError = 'Enter a whole number of 0 or more for each item.',
      );
      return;
    }
    if (closeOrder) {
      final confirmed = await _confirmDialog(
        'Close this order?',
        'You will not be able to receive more items from it. Items you did not receive are taken off the bill.',
        'Close order',
      );
      if (!confirmed || !mounted) return;
    }
    await _write(
      () => _repository.receiveOrder(
        order.id,
        Map.of(_receivedQuantities),
        closeOrder: closeOrder,
        // Sent again unchanged after a lost reply, so stock is added once.
        requestId: _pendingReceiptId ??= _repository.newSaleId(),
      ),
      onSuccess: () => _go(_WorkspaceScreen.inventoryUpdated),
    );
  }

  static const _itemSettingFields = <(String, String, String)>[
    ('retailPrice', 'Retail price per unit (Rs.)', ''),
    ('minStock', 'Minimum stock', 'Restock when stock falls to this number.'),
    ('safetyStock', 'Safety stock', 'Extra units kept for busy days.'),
    (
      'fallbackDailyDemand',
      'Estimated sales per day',
      'Used until the app has enough sales history.',
    ),
    ('orderMultiple', 'Order in multiples of', '0 means any quantity.'),
    ('maxStorageCapacity', 'Storage limit', '0 means no limit.'),
  ];

  void _openItemSettings(BusinessRecord item) {
    _itemForm.clear();
    for (final field in _itemSettingFields) {
      final value = item.data[field.$1];
      if (value is num) _itemForm[field.$1] = _plainNumber(value);
    }
    _selectedInventory = item;
    _go(_WorkspaceScreen.setPrices);
  }

  String _plainNumber(num value) =>
      value == value.roundToDouble() ? '${value.round()}' : '$value';

  /// The numbers typed in the form, or null when one of them is not valid.
  Map<String, num>? _readItemSettings() {
    final settings = <String, num>{};
    for (final field in _itemSettingFields) {
      final text = (_itemForm[field.$1] ?? '').trim();
      if (text.isEmpty) continue;
      final value = num.tryParse(text);
      if (value == null || value < 0) {
        setState(() => _writeError = 'Enter a valid number for ${field.$2}.');
        return null;
      }
      settings[field.$1] = value;
    }
    return settings;
  }

  List<Widget> _itemSettingInputs() => [
    for (final field in _itemSettingFields) ...[
      _editableField(
        field.$2,
        key: ValueKey('item-${field.$1}'),
        initial: _itemForm[field.$1],
        numeric: true,
        helper: field.$3,
        onChanged: (value) => _itemForm[field.$1] = value,
      ),
    ],
  ];

  Widget _setPrices() {
    final item = _selectedInventory;
    if (item == null) return _messagePanel('Select an inventory item first.');
    return Column(
      children: [
        _panel(
          child: Column(
            children: [
              _keyValue('Item', _recordName(item), strong: true),
              _keyValue('Purchase cost', _price(item.amount('costPrice'))),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ..._itemSettingInputs(),
        _primaryButton(_isWriting ? 'Saving…' : 'Save', () {
          final settings = _readItemSettings();
          if (settings == null) return;
          if (settings['retailPrice'] == 0) {
            setState(() => _writeError = 'Enter a retail price above 0.');
            return;
          }
          _write(
            () => _repository.updateInventorySettings(item.id, settings),
            onSuccess: () => _go(
              _pricingReceivedStock
                  ? _WorkspaceScreen.inventoryUpdated
                  : _WorkspaceScreen.sugar,
            ),
          );
        }),
      ],
    );
  }

  Widget _addInventory() => Column(
    children: [
      _info(
        'Use this for stock you already have. Stock bought in the app is added when you confirm it was received.',
      ),
      _editableField(
        'Product name',
        initial: _itemForm['name'],
        onChanged: (value) => _itemForm['name'] = value,
      ),
      _editableField(
        'Unit, for example kg, bag or bottle',
        initial: _itemForm['unit'],
        onChanged: (value) => _itemForm['unit'] = value,
      ),
      _editableField(
        'Opening stock',
        initial: _itemForm['quantity'],
        numeric: true,
        onChanged: (value) => _itemForm['quantity'] = value,
      ),
      _editableField(
        'Purchase cost per unit (Rs.)',
        initial: _itemForm['costPrice'],
        numeric: true,
        onChanged: (value) => _itemForm['costPrice'] = value,
      ),
      ..._itemSettingInputs(),
      _primaryButton(_isWriting ? 'Saving…' : 'Add to Inventory', () {
        final settings = _readItemSettings();
        if (settings == null) return;
        final quantity = int.tryParse((_itemForm['quantity'] ?? '').trim());
        final costText = (_itemForm['costPrice'] ?? '').trim();
        final cost = double.tryParse(costText);
        if ((_itemForm['name'] ?? '').trim().isEmpty ||
            (_itemForm['unit'] ?? '').trim().isEmpty ||
            quantity == null ||
            quantity < 0 ||
            (costText.isNotEmpty && (cost == null || cost < 0)) ||
            (settings['retailPrice'] ?? 0) <= 0) {
          setState(
            () => _writeError =
                'Enter a name, unit, opening stock and retail price above 0.',
          );
          return;
        }
        final id = _itemForm['id'] ??= _repository.newSaleId();
        _write(
          () => _repository.addInventoryProduct(
            id: id,
            name: _itemForm['name']!,
            unit: _itemForm['unit']!,
            quantity: quantity,
            costPrice: cost,
            settings: settings,
          ),
          onSuccess: () {
            final name = _itemForm['name']!.trim();
            _itemForm.clear();
            _go(_WorkspaceScreen.inventory);
            _showMessage('$name added to inventory.');
          },
        );
      }),
    ],
  );

  Widget _inventoryUpdated() => Column(
    children: [
      _messagePanel('Received stock is saved to inventory.'),
      const SizedBox(height: 12),
      _records(
        _inventoryStream,
        emptyMessage: 'Inventory is empty.',
        builder: (items) {
          final unpriced = items
              .where((item) => item.amount('retailPrice') <= 0)
              .toList();
          if (unpriced.isEmpty) {
            return _info('Every item has a retail price.');
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionTitle('Set a retail price before selling'),
              for (final item in unpriced)
                _listItem(
                  _initials(_recordName(item)),
                  _recordName(item),
                  'Cost ${_price(item.amount('costPrice'))} per ${item.text('unit', 'unit')}',
                  badge: 'Set price',
                  tint: _warningTint,
                  onTap: () {
                    _pricingReceivedStock = true;
                    _openItemSettings(item);
                  },
                ),
            ],
          );
        },
      ),
      const SizedBox(height: 12),
      _primaryButton('View Inventory', () => _go(_WorkspaceScreen.inventory)),
    ],
  );

  Widget _inventory() => Column(
    children: [
      _primaryButton('Add Product', () {
        _itemForm.clear();
        _go(_WorkspaceScreen.addInventory);
      }),
      const SizedBox(height: 12),
      _records(
        _inventoryStream,
        emptyMessage:
            'Your inventory is empty. Add the stock on your shelves or receive a purchase order.',
        builder: (items) {
          final visible = items
              .where(
                (item) =>
                    _recordName(item).toLowerCase().contains(_inventorySearch),
              )
              .toList();
          return Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: _metric('Inventory items', '${items.length}'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _metric(
                      'Stock units',
                      '${items.fold<int>(0, (sum, item) => sum + item.number('quantity'))}',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _searchBox(
                'Search inventory',
                initial: _inventorySearch,
                onChanged: (value) => setState(
                  () => _inventorySearch = value.trim().toLowerCase(),
                ),
              ),
              if (visible.isEmpty) ...[
                const SizedBox(height: 8),
                _messagePanel('No product matches this search.'),
              ],
              for (final item in visible)
                _listItem(
                  _initials(_recordName(item)),
                  _recordName(item),
                  '${item.number('quantity')} ${item.text('unit', 'units')} · ${item.number('leadTimeDays', 2)} day lead time · Cost ${_price(item.amount('costPrice'))}',
                  badge: item.number('quantity') == 0
                      ? 'Out of stock'
                      : _isLowStock(item)
                      ? 'Low stock'
                      : 'In stock',
                  tint: item.number('quantity') == 0
                      ? const Color(0xFFFDEBE9)
                      : _isLowStock(item)
                      ? _warningTint
                      : _surface,
                  onTap: () {
                    _selectedInventory = item;
                    _go(_WorkspaceScreen.sugar);
                  },
                ),
            ],
          );
        },
      ),
    ],
  );

  Widget _sugar() {
    final selected = _selectedInventory;
    if (selected == null) {
      return _messagePanel('Select an inventory item first.');
    }
    return _records(
      _inventoryStream,
      emptyMessage: 'This item is no longer in your inventory.',
      builder: (items) {
        final item = _latest(items, selected);
        final retailPrice = item.amount('retailPrice');
        return Column(
          children: [
            _panel(
              child: Column(
                children: [
                  _keyValue('Item', _recordName(item), strong: true),
                  _keyValue(
                    'Current stock',
                    '${item.number('quantity')} ${item.text('unit', 'units')}',
                  ),
                  _keyValue('Purchase cost', _price(item.amount('costPrice'))),
                  _keyValue(
                    'Stock value (cost)',
                    _price(item.number('quantity') * item.amount('costPrice')),
                  ),
                  _keyValue(
                    'Retail price',
                    retailPrice > 0 ? _price(retailPrice) : 'Not set',
                  ),
                  _keyValue('Reorder point', '${_computedRop(item)}'),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _primaryButton(
              'Movement History',
              () => _go(_WorkspaceScreen.ledger),
            ),
            _outlinedButton('Adjust Stock', _openAdjustStock),
            _outlinedButton('Price & Restock Settings', () {
              _pricingReceivedStock = false;
              _openItemSettings(item);
            }),
          ],
        );
      },
    );
  }

  Widget _ledger() {
    final item = _selectedInventory;
    if (item == null) {
      return _messagePanel('Select an inventory item to view its ledger.');
    }
    return Column(
      children: [
        _records(
          _safeStream(() => _repository.watchLedger(item.id)),
          emptyMessage: 'No stock movements recorded for this item.',
          builder: (entries) => Column(
            children: entries
                .map(
                  (entry) => _listItem(
                    _initials(entry.text('type', 'Movement')),
                    entry.text('reason').isEmpty
                        ? entry.text('type', 'Stock movement')
                        : '${entry.text('type', 'Stock movement')}: ${entry.text('reason')}',
                    '${_dateText(entry.data['createdAt'])} · ${entry.number('quantity') >= 0 ? '+' : ''}${entry.number('quantity')} ${item.text('unit', 'units')}',
                    badge: entry.data['stockAfter'] is num
                        ? 'Stock ${entry.number('stockAfter')}'
                        : null,
                  ),
                )
                .toList(),
          ),
        ),
        const SizedBox(height: 8),
        _primaryButton('Adjust Stock', _openAdjustStock),
      ],
    );
  }

  /// Starts a new adjustment. Its request ID must never be used for another one.
  void _openAdjustStock() {
    _adjustReason = '';
    _adjustQuantity = 1;
    _adjustDirection = 'Damaged';
    _pendingAdjustId = null;
    _go(_WorkspaceScreen.adjustStock);
  }

  Widget _adjustStock() {
    final selected = _selectedInventory;
    if (selected == null) {
      return _messagePanel('Select an inventory item to adjust stock.');
    }
    final item = _latest(_inventoryCachedStream.latest, selected);
    final change = _adjustQuantity * (_adjustDirection == 'Add' ? 1 : -1);
    return Column(
      children: [
        _panel(
          child: _keyValue(
            _recordName(item),
            '${item.number('quantity')} ${item.text('unit', 'units')}',
          ),
        ),
        const SizedBox(height: 12),
        _choiceRow(
          ['Damaged', 'Remove', 'Add'],
          selected: _adjustDirection,
          onSelect: (value) => setState(() => _adjustDirection = value),
        ),
        const SizedBox(height: 12),
        _editableField(
          'Adjustment quantity',
          initial: '$_adjustQuantity',
          numeric: true,
          onChanged: (value) =>
              setState(() => _adjustQuantity = int.tryParse(value) ?? 0),
        ),
        _editableField(
          _adjustDirection == 'Damaged' ? 'Note (optional)' : 'Reason',
          initial: _adjustReason,
          onChanged: (value) => _adjustReason = value,
        ),
        _panel(
          color: _warningTint,
          child: _keyValue(
            'New stock',
            '${item.number('quantity') + change} ${item.text('unit', 'units')}',
            strong: true,
          ),
        ),
        const SizedBox(height: 12),
        _primaryButton(_isWriting ? 'Saving…' : 'Save Adjustment', () {
          final damaged = _adjustDirection == 'Damaged';
          if (_adjustQuantity <= 0 ||
              (!damaged && _adjustReason.trim().isEmpty)) {
            setState(
              () => _writeError =
                  'Enter a positive quantity and adjustment reason.',
            );
            return;
          }
          // The same request is recognised if it has to be sent again.
          final id = '${_pendingAdjustId ??= _repository.newSaleId()}_$change';
          _write(
            () => _repository.adjustStock(
              id: id,
              inventoryId: item.id,
              change: change,
              damaged: damaged,
              reason: _adjustReason,
            ),
            onSuccess: () {
              _pendingAdjustId = null;
              _go(_WorkspaceScreen.ledger);
            },
          );
        }),
      ],
    );
  }

  Widget _sales() => Column(
    children: [
      _primaryButton('New Sale', () => _go(_WorkspaceScreen.newSale)),
      const SizedBox(height: 8),
      _outlinedButton(
        'Voice Sales Entry',
        () => _go(_WorkspaceScreen.voiceSales),
      ),
      const SizedBox(height: 14),
      _sectionTitle('Recent sales'),
      _records(
        _salesStream,
        emptyMessage: 'No completed sales yet.',
        builder: (sales) => Column(
          children: sales
              .take(5)
              .map(_saleTile)
              .toList(),
        ),
      ),
      _outlinedButton(
        'Sales History',
        () => _go(_WorkspaceScreen.salesHistory),
      ),
    ],
  );

  Widget _newSale() => Column(
    children: [
      _searchBox(
        'Search inventory',
        initial: _saleSearch,
        onChanged: (value) =>
            setState(() => _saleSearch = value.trim().toLowerCase()),
      ),
      const SizedBox(height: 10),
      _sectionTitle('Available stock · select sale price'),
      _records(
        _inventoryStream,
        emptyMessage: 'Add inventory before starting a sale.',
        builder: (items) => Column(
          children: items
              .where(
                (item) =>
                    item.number('quantity') > 0 &&
                    _recordName(item).toLowerCase().contains(_saleSearch),
              )
              .map(
                (item) => _listItem(
                  _initials(_recordName(item)),
                  _recordName(item),
                  '${item.number('quantity')} ${item.text('unit', 'units')} available · ${item.amount('retailPrice') > 0 ? _price(item.amount('retailPrice')) : 'No retail price'}',
                  badge: 'Add',
                  onTap: () => _promptSaleItem(item),
                ),
              )
              .toList(),
        ),
      ),
      const SizedBox(height: 8),
      _primaryButton(
        'View Cart · ${countOf(_saleItems.length, 'line')} · ${_price(_saleCartTotal)}',
        () => _go(_WorkspaceScreen.salesCart),
      ),
    ],
  );

  Widget _voiceSales() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _info(
        'Speak the items and quantities, preview the matches, then confirm to reduce stock.',
      ),
      const SizedBox(height: 10),
      _choiceRow(
        ['Phone language', 'Urdu'],
        selected: _voiceInUrdu ? 'Urdu' : 'Phone language',
        onSelect: (value) => setState(() => _voiceInUrdu = value == 'Urdu'),
      ),
      const SizedBox(height: 10),
      TextField(
        key: const ValueKey('voice-sales-transcript'),
        controller: _voiceTranscript,
        maxLines: 3,
        onChanged: (_) {
          if (_voiceSalesItems.isNotEmpty) {
            setState(() {
              _voiceSalesItems.clear();
              _voiceMessage = null;
            });
          }
        },
        decoration: const InputDecoration(
          labelText: 'Transcript',
          hintText: 'For example: 2 bags of rice and 1 bottle of oil',
          border: OutlineInputBorder(),
        ),
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: FilledButton.icon(
              key: const ValueKey('voice-sales-microphone'),
              onPressed: _voiceBusy ? null : _toggleVoiceListening,
              icon: Icon(
                _voiceListening ? Icons.stop_circle_outlined : Icons.mic_none,
              ),
              label: Text(_voiceListening ? 'Stop Recording' : 'Speak'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: FilledButton.icon(
              key: const ValueKey('voice-sales-preview'),
              onPressed: _voiceBusy ? null : _previewVoiceSales,
              icon: const Icon(Icons.checklist),
              label: Text(_voiceBusy ? 'Please wait…' : 'Preview Items'),
            ),
          ),
        ],
      ),
      if (_voiceError != null) ...[
        const SizedBox(height: 8),
        _messagePanel(_voiceError!, error: true),
      ],
      if (_voiceMessage != null) ...[
        const SizedBox(height: 8),
        _messagePanel(_voiceMessage!),
        if (_voiceReceiptReady)
          _outlinedButton(
            'View Receipt',
            () => _go(_WorkspaceScreen.saleComplete),
          ),
      ],
      const SizedBox(height: 14),
      _sectionTitle('Preview items'),
      _records(_inventoryStream, emptyMessage: '', builder: _voiceSalesPreview),
    ],
  );

  Future<void> _toggleVoiceListening() async {
    if (_voiceListening) {
      await _voiceSpeech.stop();
      if (mounted) setState(() => _voiceListening = false);
      return;
    }
    try {
      if (!_voiceSpeechInitialized) {
        _voiceSpeechAvailable = await _voiceSpeech.initialize(
          onStatus: (status) {
            if (mounted) {
              setState(
                () => _voiceListening = status == SpeechToText.listeningStatus,
              );
            }
          },
          onError: (error) {
            if (mounted) {
              setState(() {
                _voiceError = 'Speech recognition error: ${error.errorMsg}';
                _voiceListening = false;
              });
            }
          },
        );
        _voiceSpeechInitialized = true;
      }
      if (!_voiceSpeechAvailable) {
        throw const VoiceSalesApiException(
          'Speech recognition is unavailable. Check microphone permission and device support.',
        );
      }
      setState(() {
        _voiceError = null;
        _voiceMessage = null;
        _voiceSalesItems.clear();
        _voiceListening = true;
      });
      await _voiceSpeech.listen(
        onResult: _updateVoiceTranscript,
        listenOptions: SpeechListenOptions(
          localeId: _voiceInUrdu ? 'ur_PK' : null,
        ),
      );
    } catch (error) {
      if (mounted) {
        setState(() {
          _voiceError = _voiceErrorText(error);
          _voiceListening = false;
        });
      }
    }
  }

  void _updateVoiceTranscript(SpeechRecognitionResult result) {
    final text = result.recognizedWords;
    _voiceTranscript.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    if (mounted) setState(() {});
  }

  Future<void> _previewVoiceSales() async {
    setState(() {
      _voiceBusy = true;
      _voiceError = null;
      _voiceMessage = null;
      _voiceReceiptReady = false;
      _voiceSalesItems.clear();
    });
    try {
      final items = await _voiceSalesApi.preview(_voiceTranscript.text);
      if (mounted) {
        setState(() {
          _voiceSalesItems
            ..clear()
            ..addAll(items);
          if (items.isEmpty) {
            _voiceMessage = 'No sale items were found in that transcript.';
          }
        });
      }
    } catch (error) {
      if (mounted) setState(() => _voiceError = _voiceErrorText(error));
    } finally {
      if (mounted) setState(() => _voiceBusy = false);
    }
  }

  Future<void> _confirmVoiceSales() async {
    final signature = _voiceSalesItems
        .map((item) => '${item.inventoryId}:${item.quantity}:${item.unitPrice}')
        .join('|');
    if (_pendingVoiceSaleId != null && _pendingVoiceSignature != signature) {
      final wasSaved = _saleWasSaved(_pendingVoiceSaleId!);
      _pendingVoiceSaleId = null;
      if (wasSaved) {
        setState(() => _voiceError = _alreadySavedMessage);
        return;
      }
    }
    _pendingVoiceSignature = signature;
    final saleId = _pendingVoiceSaleId ??= _repository.newSaleId();
    setState(() {
      _voiceReceiptReady = false;
      _voiceBusy = true;
      _voiceError = null;
      _voiceMessage = null;
    });
    try {
      final confirmedSaleId = await _voiceSalesApi.confirm(
        _voiceSalesItems,
        saleId: saleId,
      );
      if (mounted) {
        setState(() {
          _lastSaleItems = [
            for (final item in _voiceSalesItems)
              {
                'productName': item.productName ?? item.spokenName,
                'quantity': item.quantity,
                'unitPrice': item.unitPrice ?? 0,
              },
          ];
          _lastSaleTotal = _voiceBillTotal;
          _lastSaleDate = DateTime.now();
          _voiceReceiptReady = true;
          _voiceSalesItems.clear();
          _voiceTranscript.clear();
          _pendingVoiceSaleId = null;
          _lastSaleId = confirmedSaleId;
          _voiceMessage = 'Sale confirmed. Stock has been reduced.';
        });
      }
    } catch (error) {
      if (mounted) setState(() => _voiceError = _voiceErrorText(error));
    } finally {
      if (mounted) setState(() => _voiceBusy = false);
    }
  }

  static const _alreadySavedMessage =
      'The previous sale was saved after all. Check Sales History, then '
      'confirm this sale again.';

  /// True when a sale reached the server although its reply was lost.
  bool _saleWasSaved(String saleId) =>
      _salesCachedStream.latest.any((sale) => sale.id == saleId);

  double get _voiceBillTotal => _voiceSalesItems.fold<double>(
    0,
    (total, item) => total + item.quantity * (item.unitPrice ?? 0),
  );

  String _voiceErrorText(Object error) => error is VoiceSalesApiException
      ? error.message
      : error is MissingPluginException
      ? 'Speech recognition plugin is not loaded. Fully stop the app, run '
            'flutter pub get, then launch it again (hot reload is not enough). '
            'On web, allow microphone access in your browser.'
      : error.toString();

  BusinessRecord? _inventoryProduct(
    List<BusinessRecord> inventory,
    String? productId,
  ) {
    if (productId == null) return null;
    for (final item in inventory) {
      if (item.text('productId') == productId || item.id == productId) {
        return item;
      }
    }
    return null;
  }

  bool _voiceHasEnoughStock(
    VoiceSalesPreviewItem item,
    List<BusinessRecord> inventory,
  ) {
    final product = _inventoryProduct(inventory, item.productId);
    return product == null
        ? item.enoughStock
        : item.enoughStock && product.number('quantity') >= item.quantity;
  }

  Widget _voiceSalesPreview(List<BusinessRecord> inventory) {
    final canConfirm =
        _voiceSalesItems.isNotEmpty &&
        _voiceSalesItems.every((item) {
          final product = _inventoryProduct(inventory, item.productId);
          return product != null &&
              item.quantity > 0 &&
              item.quantityNote == null &&
              item.unitPrice != null &&
              item.unitPrice! > 0 &&
              _voiceHasEnoughStock(item, inventory);
        });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_voiceSalesItems.isEmpty)
          _messagePanel('Speak or enter a transcript to preview sale items.'),
        for (var index = 0; index < _voiceSalesItems.length; index++)
          _voiceSaleItemCard(index, inventory),
        if (_voiceSalesItems.isNotEmpty) ...[
          const SizedBox(height: 10),
          _panel(
            child: _keyValue(
              'Bill total',
              _price(_voiceBillTotal),
              strong: true,
            ),
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            key: const ValueKey('voice-sales-confirm'),
            onPressed: _voiceBusy || !canConfirm ? null : _confirmVoiceSales,
            icon: const Icon(Icons.check),
            label: Text(_voiceBusy ? 'Confirming…' : 'Confirm Sale'),
          ),
        ],
      ],
    );
  }

  Widget _voiceSaleItemCard(int index, List<BusinessRecord> inventory) {
    final item = _voiceSalesItems[index];
    final matchedProduct = _inventoryProduct(inventory, item.productId);
    final enoughStock = _voiceHasEnoughStock(item, inventory);
    final choices = inventory;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: _panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    item.spokenName,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  tooltip: 'Delete item',
                  onPressed: () =>
                      setState(() => _voiceSalesItems.removeAt(index)),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
            Text('Quantity: ${item.quantity}'),
            if ((item.unitPrice ?? 0) > 0)
              Text(
                '${_price(item.unitPrice!)} each · ${_price(item.unitPrice! * item.quantity)}',
              ),
            if (item.quantityNote != null) ...[
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '${item.quantityNote} Check the quantity.',
                  style: const TextStyle(color: _warning),
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(
                    () => _voiceSalesItems[index] = item.withCheckedQuantity(
                      item.quantity,
                      matchedProduct == null || enoughStock,
                    ),
                  ),
                  child: Text('${item.quantity} is correct'),
                ),
              ),
            ],
            if (matchedProduct == null && item.candidateNames.length > 1)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'This could be ${item.candidateNames.join(' or ')}.',
                  style: const TextStyle(color: _warning),
                ),
              ),
            if (matchedProduct == null && choices.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: DropdownButtonFormField<String>(
                  key: ValueKey('voice-product-$index'),
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Choose product',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final product in choices)
                      DropdownMenuItem(
                        value: product.id,
                        child: Text(
                          '${_recordName(product)} · ${product.number('quantity')} in stock',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (inventoryId) {
                    if (inventoryId == null) return;
                    final product = _inventoryProduct(inventory, inventoryId);
                    if (product == null) return;
                    setState(() {
                      _voiceSalesItems[index] = item.copyWith(
                        productId: product.text('productId', product.id),
                        inventoryId: product.id,
                        productName: _recordName(product),
                        unitPrice: product.amount('retailPrice') > 0
                            ? product.amount('retailPrice')
                            : null,
                        enoughStock:
                            product.number('quantity') >= item.quantity,
                      );
                    });
                  },
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  matchedProduct == null
                      ? item.productName ??
                            'Matched product unavailable in inventory'
                      : _recordName(matchedProduct),
                  style: const TextStyle(color: _muted),
                ),
              ),
            if (item.productId == null || matchedProduct == null)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  'Choose a product in shop inventory before confirming.',
                  style: TextStyle(color: _warning),
                ),
              )
            else if (item.unitPrice == null || item.unitPrice! <= 0)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  'Set a retail price for this inventory item before confirming.',
                  style: TextStyle(color: _warning),
                ),
              )
            else if (!enoughStock)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Not enough stock · ${matchedProduct.number('quantity')} available.',
                  style: const TextStyle(color: _warning),
                ),
              ),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: () => _editVoiceSaleQuantity(index, inventory),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edit quantity'),
                ),
                if (matchedProduct != null)
                  TextButton(
                    onPressed: () => setState(
                      () => _voiceSalesItems[index] = item.withoutProduct(),
                    ),
                    child: const Text('Change product'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editVoiceSaleQuantity(
    int index,
    List<BusinessRecord> inventory,
  ) async {
    var quantityText = _voiceSalesItems[index].quantity.toString();
    final quantity = await showDialog<int>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Edit quantity'),
        content: TextFormField(
          key: const ValueKey('voice-sales-edit-quantity'),
          initialValue: quantityText,
          onChanged: (value) => quantityText = value,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Quantity'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final value = int.tryParse(quantityText.trim());
              if (value == null || value <= 0) {
                ScaffoldMessenger.of(dialogContext).showSnackBar(
                  const SnackBar(content: Text('Enter a positive quantity.')),
                );
                return;
              }
              Navigator.pop(dialogContext, value);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (quantity == null || !mounted) return;
    final item = _voiceSalesItems[index];
    final product = _inventoryProduct(inventory, item.productId);
    setState(() {
      _voiceSalesItems[index] = item.withCheckedQuantity(
        quantity,
        product == null || product.number('quantity') >= quantity,
      );
    });
  }

  double get _saleCartTotal => _saleItems.fold<double>(
    0,
    (total, item) =>
        total + (item['quantity'] as num) * (item['unitPrice'] as num),
  );

  Widget _salesCart() => _saleItems.isEmpty
      ? _messagePanel(
          'Your sale cart is empty. Add items from available inventory.',
        )
      : Column(
          children: [
            for (var index = 0; index < _saleItems.length; index++)
              _listItem(
                _initials(_saleItems[index]['productName'] as String),
                _saleItems[index]['productName'] as String,
                '${_saleItems[index]['quantity']} × ${_price((_saleItems[index]['unitPrice'] as num).toDouble())} per ${_saleItems[index]['unit']}',
                badge: _price(
                  (_saleItems[index]['quantity'] as num) *
                      (_saleItems[index]['unitPrice'] as num),
                ),
                onTap: () => setState(() => _saleItems.removeAt(index)),
              ),
            _info('Tap an item to remove it. Sale completion deducts stock.'),
            const SizedBox(height: 10),
            _panel(
              child: _keyValue(
                'Bill total',
                _price(_saleCartTotal),
                strong: true,
              ),
            ),
            _primaryButton(_isWriting ? 'Completing…' : 'Complete Sale', () {
              final saleItems = _saleItems
                  .map(
                    (item) => <String, Object?>{
                      'inventoryId': item['inventoryId']!,
                      'productName': item['productName']!,
                      'unit': item['unit']!,
                      'quantity': item['quantity']!,
                      'unitPrice': item['unitPrice']!,
                    },
                  )
                  .toList();
              final signature = saleItems
                  .map(
                    (item) =>
                        '${item['inventoryId']}:${item['quantity']}:${item['unitPrice']}',
                  )
                  .join('|');
              if (_pendingManualSaleId != null &&
                  _pendingManualSignature != signature) {
                final wasSaved = _saleWasSaved(_pendingManualSaleId!);
                _pendingManualSaleId = null;
                if (wasSaved) {
                  setState(() => _writeError = _alreadySavedMessage);
                  return;
                }
              }
              _pendingManualSignature = signature;
              final total = _saleCartTotal;
              final saleId = _pendingManualSaleId ??= _repository.newSaleId();
              _write(
                () async {
                  _lastSaleId = await _voiceSalesApi.confirmSale(
                    saleId: saleId,
                    source: 'manual',
                    items: saleItems,
                  );
                  return _lastSaleId;
                },
                onSuccess: () {
                  _lastSaleItems = saleItems;
                  _lastSaleTotal = total;
                  _lastSaleDate = DateTime.now();
                  _saleItems.clear();
                  _pendingManualSaleId = null;
                  _go(_WorkspaceScreen.saleComplete);
                },
              );
            }),
            _outlinedButton(
              'Clear Cart',
              () => setState(_saleItems.clear),
            ),
          ],
        );

  Widget _saleComplete() => Column(
    children: [
      _panel(
        color: _successTint,
        child: const Column(
          children: [
            Icon(Icons.check_circle, color: _success, size: 58),
            SizedBox(height: 6),
            Text(
              'Sale complete',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      _panel(
        child: Column(
          children: [
            // Waits for the saved sale to arrive, then shows its number.
            StreamBuilder<List<BusinessRecord>>(
              stream: _salesStream,
              builder: (context, _) =>
                  _keyValue('Sale', _saleName(_lastSaleId), strong: true),
            ),
            _keyValue('Date', _dateText(_lastSaleDate)),
            _keyValue('Payment', 'Cash'),
            _keyValue('Status', 'Saved'),
          ],
        ),
      ),
      const SizedBox(height: 12),
      _sectionTitle('Receipt'),
      _panel(
        child: Column(
          children: [
            for (final item in _lastSaleItems)
              _keyValue(
                '${item['productName']} · ${item['quantity']} × ${item['unitPrice']}',
                _price((item['quantity'] as num) * (item['unitPrice'] as num)),
              ),
            const Divider(color: _border),
            _keyValue('Grand total', _price(_lastSaleTotal), strong: true),
          ],
        ),
      ),
      const SizedBox(height: 12),
      _outlinedButton('Copy Receipt to Share', _copyReceipt),
      _primaryButton('New Sale', () => _go(_WorkspaceScreen.newSale)),
    ],
  );

  Future<void> _copyReceipt() async {
    final lines = [
      if (_buyerBusinessName.isNotEmpty) _buyerBusinessName,
      '${_saleName(_lastSaleId)} · ${_dateText(_lastSaleDate)}',
      for (final item in _lastSaleItems)
        '${item['productName']}: ${item['quantity']} x ${_price((item['unitPrice'] as num?) ?? 0)}',
      'Total: ${_price(_lastSaleTotal)}',
    ];
    await Clipboard.setData(ClipboardData(text: lines.join('\n')));
    _showMessage('Receipt copied. Paste it in WhatsApp or SMS.');
  }

  void _openReceipt(BusinessRecord sale) {
    _lastSaleId = sale.id;
    _lastSaleItems = List<Map<String, Object?>>.from(sale.items);
    _lastSaleTotal = sale.amount('total');
    _lastSaleDate = sale.data['createdAt'];
    _go(_WorkspaceScreen.saleComplete);
  }

  Widget _salesHistory() => _records(
    _salesStream,
    emptyMessage: 'No sales to show yet.',
    builder: (sales) => Column(
      children: [
        ...sales.take(_historyLimit).map(_saleTile),
        // Building hundreds of rows at once would make old phones slow.
        if (sales.length > _historyLimit)
          _outlinedButton(
            'Show more (${sales.length - _historyLimit} older)',
            () => setState(() => _historyLimit += 50),
          ),
      ],
    ),
  );

  Widget _saleDetail() {
    final sale = _selectedSale;
    if (sale == null) {
      return _messagePanel('Select a sale from sales history first.');
    }
    return Column(
      children: [
        _panel(
          child: Column(
            children: [
              _keyValue('Sale', _saleName(sale.id), strong: true),
              for (final item in sale.items)
                _keyValue(
                  '${item['productName'] ?? 'Item'} · ${item['quantity'] ?? 0} × ${item['unitPrice'] ?? 0}',
                  _price(
                    ((item['quantity'] as num?) ?? 0) *
                        ((item['unitPrice'] as num?) ?? 0),
                  ),
                ),
              const Divider(color: _border),
              _keyValue(
                'Total bill',
                _price(sale.amount('total')),
                strong: true,
              ),
              _keyValue('Payment', 'Cash'),
              _keyValue('Date', _dateText(sale.data['createdAt'])),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _primaryButton(
          'Open Receipt',
          () => _openReceipt(sale),
        ),
        _info(
          'Returns and sale cancellations are not available yet.',
        ),
      ],
    );
  }

  Future<void> _loadPendingProposal() async {
    setState(() {
      _proposalBusy = true;
      _proposalError = null;
      _proposalMessage = null;
    });
    try {
      final proposals = await _replenishmentApi.getProposals();
      ReplenishmentProposal? pending;
      for (final p in proposals) {
        if (p.status == 'pending_approval') {
          pending = p;
          break;
        }
      }
      if (mounted) {
        setState(() {
          _proposals = proposals;
          _activeProposal = pending;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _proposalError = error.toString());
    } finally {
      if (mounted) setState(() => _proposalBusy = false);
    }
  }

  Future<void> _runReplenishmentAnalysis() async {
    setState(() {
      _proposalBusy = true;
      _proposalError = null;
      _proposalMessage = null;
    });
    try {
      final result = await _replenishmentApi.runReplenishment();
      final proposal = result.proposal;
      if (mounted) {
        setState(() {
          _activeProposal = proposal;
          _diagnostics = result.diagnostics;
          _proposalMessage = proposal == null
              ? result.diagnostics.isEmpty
                    ? 'No product needs restocking right now.'
                    : 'Some products are low, but no proposal could be made. See the reasons below.'
              : 'Consolidated proposal v${proposal.version} ready for review.';
        });
        if (proposal != null) {
          _go(_WorkspaceScreen.reviewDraft);
        }
      }
    } catch (error) {
      if (mounted) setState(() => _proposalError = error.toString());
    } finally {
      if (mounted) setState(() => _proposalBusy = false);
    }
  }

  String _diagnosticText(String reason) => switch (reason) {
    'no_demand_data' =>
      'No sales history yet. Set a minimum stock or estimated daily sales.',
    'no_eligible_supplier' =>
      'No wholesaler offers this product with the same name and unit.',
    'insufficient_budget' => 'Your restocking budget is too low.',
    'storage_limit_below_minimum_order' =>
      'The minimum order is more than your storage limit.',
    'no_storage_capacity' => 'Your storage limit is reached.',
    _ => 'No wholesaler can supply the needed quantity.',
  };

  List<Widget> _diagnosticPanels() => [
    for (final entry in _diagnostics)
      _listItem(
        '!',
        entry.productName,
        _diagnosticText(entry.reason),
        tint: _warningTint,
      ),
  ];

  String _proposalStatus(String status) => switch (status) {
    'pending_approval' => 'Waiting for approval',
    'executed' => 'Approved',
    'rejected' => 'Rejected',
    'superseded' => 'No longer needed',
    _ => status,
  };

  int _computedRop(BusinessRecord item) {
    final demand = item.amount('forecastDailyDemand', item.amount('averageDailyDemand', 0));
    final leadTime = item.number('leadTimeDays', 2);
    final safety = item.number('safetyStock', 0);
    final minStock = item.number('minStock', 0);
    final formulaRop = (demand * leadTime + safety).ceil();
    return formulaRop > minStock ? formulaRop : minStock;
  }

  Widget _assistant() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _panel(
        color: const Color(0xFFEAF3F0),
        child: const Text(
          'Live inventory intelligence with demand forecasts, days of stock remaining, and reorder-point alerts.',
          style: TextStyle(height: 1.4),
        ),
      ),
      if (_proposalError != null) ...[
        const SizedBox(height: 8),
        _messagePanel(_proposalError!, error: true),
      ],
      if (_proposalMessage != null) ...[
        const SizedBox(height: 8),
        _panel(color: _successTint, child: Text(_proposalMessage!)),
      ],
      ..._diagnosticPanels(),
      const SizedBox(height: 10),
      _records(
        _inventoryStream,
        emptyMessage: 'Inventory data is needed for intelligence.',
        builder: (items) => Column(
          children: items.map((item) {
            final qty = item.number('quantity');
            final dailyDemand = item.amount(
              'forecastDailyDemand',
              item.amount('averageDailyDemand', 0),
            );
            final rop = _computedRop(item);
            final isLow = qty <= rop || qty == 0;
            final daysRemaining = dailyDemand > 0
                ? (qty / dailyDemand).toStringAsFixed(1)
                : '—';
            final confidence = item.text('forecastConfidence', 'low');
            return _listItem(
              _initials(_recordName(item)),
              _recordName(item),
              '$qty ${item.text('unit', 'units')} · Avg ${dailyDemand.toStringAsFixed(1)}/day · $daysRemaining days left · ROP $rop ($confidence conf.)',
              badge: qty == 0 ? 'Out of stock' : isLow ? 'Low stock' : 'Healthy',
              tint: isLow ? _warningTint : _surface,
            );
          }).toList(),
        ),
      ),
      const SizedBox(height: 8),
      _primaryButton(
        _proposalBusy ? 'Analyzing…' : 'Run AI Replenishment',
        _proposalBusy ? () {} : _runReplenishmentAnalysis,
      ),
      _outlinedButton('Proposals and History', _openProposals),
      _outlinedButton('View Inventory', () => _go(_WorkspaceScreen.inventory)),
    ],
  );

  Widget _reorderAdvice() => Column(
    children: [
      _records(
        _inventoryStream,
        emptyMessage: 'No inventory items to consider for restocking.',
        builder: (items) {
          final lowItems = items
              .where(_isLowStock)
              .toList();
          if (lowItems.isEmpty) {
            return _messagePanel(
              'No items are currently below their reorder point.',
            );
          }
          return Column(
            children: lowItems
                .map(
                  (item) => _listItem(
                    _initials(_recordName(item)),
                    _recordName(item),
                    'Stock: ${item.number('quantity')} ${item.text('unit', 'units')} · ROP: ${_computedRop(item)} · Lead time: ${item.number('leadTimeDays', 2)}d',
                    badge: 'Reorder',
                    tint: _warningTint,
                    onTap: () {
                      _selectedInventory = item;
                      _go(_WorkspaceScreen.sugar);
                    },
                  ),
                )
                .toList(),
          );
        },
      ),
      if (_proposalError != null) ...[
        const SizedBox(height: 8),
        _messagePanel(_proposalError!, error: true),
      ],
      ..._diagnosticPanels(),
      const SizedBox(height: 12),
      _primaryButton(
        _proposalBusy ? 'Generating Proposal…' : 'Generate AI Proposal',
        _proposalBusy ? () {} : _runReplenishmentAnalysis,
      ),
      _outlinedButton(
        'Browse Supplier Marketplace',
        () => _go(_WorkspaceScreen.marketplace),
      ),
    ],
  );

  Future<void> _editProposalQuantity(ReplenishmentProposalItem item) async {
    var qtyText = item.recommendedQuantity.toString();
    final updatedQty = await showDialog<int>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Edit ${item.productName} quantity'),
        content: TextFormField(
          initialValue: qtyText,
          keyboardType: TextInputType.number,
          onChanged: (v) => qtyText = v,
          decoration: InputDecoration(labelText: 'Quantity (${item.unit})'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final val = int.tryParse(qtyText.trim());
              if (val != null && val > 0) Navigator.pop(dialogContext, val);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (updatedQty == null || _activeProposal == null) return;
    setState(() {
      _proposalBusy = true;
      _proposalError = null;
    });
    try {
      final updated = await _replenishmentApi.updateProposalItems(
        _activeProposal!.id,
        [
          {
            'inventoryId': item.inventoryId,
            'recommendedQuantity': updatedQty,
          },
        ],
      );
      if (mounted) {
        setState(() {
          _activeProposal = updated;
          _proposalMessage = 'Updated to proposal v${updated.version}.';
        });
      }
    } catch (error) {
      if (mounted) setState(() => _proposalError = error.toString());
    } finally {
      if (mounted) setState(() => _proposalBusy = false);
    }
  }

  Future<void> _showSupplierComparison(ReplenishmentProposalItem item) async {
    if (item.supplierComparisons.isEmpty || _activeProposal == null) return;
    final selected = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Compare Suppliers — ${item.productName}'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(
            shrinkWrap: true,
            children: item.supplierComparisons.map((alt) {
              final isCurrent = alt.supplierUid == item.selectedSupplierUid;
              return ListTile(
                title: Text(alt.supplierName),
                subtitle: Text(
                  '${_price(alt.unitPrice)}/${item.unit} · ${alt.leadTimeDays}d · Stock ${alt.availableStock} · Score ${alt.totalScore.toStringAsFixed(1)}',
                ),
                trailing: isCurrent
                    ? const Icon(Icons.check_circle, color: _primary)
                    : null,
                onTap: () => Navigator.pop(dialogContext, alt.supplierUid),
              );
            }).toList(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    if (selected == null || selected == item.selectedSupplierUid) return;
    setState(() {
      _proposalBusy = true;
      _proposalError = null;
    });
    try {
      final updated = await _replenishmentApi.updateProposalItems(
        _activeProposal!.id,
        [
          {
            'inventoryId': item.inventoryId,
            'selectedSupplierUid': selected,
          },
        ],
      );
      if (mounted) {
        setState(() {
          _activeProposal = updated;
          _proposalMessage = 'Supplier updated (proposal v${updated.version}).';
        });
      }
    } catch (error) {
      if (mounted) setState(() => _proposalError = error.toString());
    } finally {
      if (mounted) setState(() => _proposalBusy = false);
    }
  }

  Future<void> _askAboutProposal(ReplenishmentProposal proposal) async {
    var question = '';
    String? answer;
    var asking = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Ask AI about this proposal'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  key: const ValueKey('proposal-question'),
                  maxLength: 300,
                  onChanged: (value) => question = value,
                  decoration: const InputDecoration(
                    hintText: 'For example: why this wholesaler?',
                  ),
                ),
                if (asking) const LinearProgressIndicator(),
                if (answer != null) Text(answer!),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
            FilledButton(
              onPressed: asking
                  ? null
                  : () async {
                      if (question.trim().isEmpty) return;
                      setDialogState(() {
                        asking = true;
                        answer = null;
                      });
                      String reply;
                      try {
                        reply = await _replenishmentApi.askProposal(
                          proposal.id,
                          question.trim(),
                        );
                      } catch (error) {
                        reply = error.toString();
                      }
                      if (!dialogContext.mounted) return;
                      setDialogState(() {
                        asking = false;
                        answer = reply;
                      });
                    },
              child: const Text('Ask'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _reviewDraft() {
    final proposal = _activeProposal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_proposalError != null) ...[
          _messagePanel(_proposalError!, error: true),
          const SizedBox(height: 8),
        ],
        if (_proposalMessage != null) ...[
          _panel(color: _successTint, child: Text(_proposalMessage!)),
          const SizedBox(height: 8),
        ],
        if (_proposalBusy && proposal == null)
          const Center(child: CircularProgressIndicator())
        else if (proposal == null) ...[
          _messagePanel('No proposal is waiting for your approval.'),
          ..._diagnosticPanels(),
          const SizedBox(height: 10),
          _primaryButton('Run AI Replenishment', _runReplenishmentAnalysis),
          _outlinedButton('Refresh Proposals', _loadPendingProposal),
        ] else ...[
          _statusCard(
            'Consolidated Proposal v${proposal.version}',
            '${_proposalStatus(proposal.status)} · Total ${_price(proposal.totalCost)}',
            tint: proposal.status == 'pending_approval' ? _warningTint : _successTint,
          ),
          if (proposal.deliveryTotal > 0)
            _info(
              'The total includes ${_price(proposal.deliveryTotal)} for delivery.',
            ),
          const SizedBox(height: 10),
          for (final item in proposal.items) ...[
            _panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _keyValue(
                    item.productName,
                    '${item.recommendedQuantity} ${item.unit} · ${_price(item.lineTotal)}',
                    strong: true,
                  ),
                  _keyValue('Wholesaler', item.selectedSupplierName),
                  _keyValue(
                    'Unit price & delivery',
                    '${_price(item.unitPrice)} · ${item.estimatedDeliveryDays}d',
                  ),
                  _keyValue(
                    'Stock & forecast',
                    'Stock ${item.currentStock} · ROP ${item.reorderPoint} · ${item.forecastDailyDemand.toStringAsFixed(1)}/day (${item.forecastConfidence})',
                  ),
                  if (item.explanation.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      item.explanation,
                      style: const TextStyle(fontSize: 12, color: _muted),
                    ),
                  ],
                  if (proposal.status == 'pending_approval') ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _proposalBusy
                                ? null
                                : () => _editProposalQuantity(item),
                            child: const Text('Edit Qty'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _proposalBusy || item.supplierComparisons.isEmpty
                                ? null
                                : () => _showSupplierComparison(item),
                            child: const Text('Compare'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
          if (proposal.status == 'pending_approval') ...[
            _primaryButton(
              _proposalBusy ? 'Approving…' : 'Approve All (${_price(proposal.totalCost)})',
              _proposalBusy
                  ? () {}
                  : () async {
                      setState(() {
                        _proposalBusy = true;
                        _proposalError = null;
                      });
                      try {
                        final poIds = await _replenishmentApi.approveProposal(
                          proposal.id,
                          version: proposal.version,
                        );
                        if (mounted) {
                          setState(() {
                            _proposalMessage =
                                'Approved. Created ${poIds.length} purchase order(s).';
                            _orderFilter = 'All';
                            _selectedOrder = null;
                            _activeProposal = null;
                          });
                          _go(_WorkspaceScreen.purchaseOrder);
                        }
                      } catch (error) {
                        if (mounted) {
                          setState(() => _proposalError = error.toString());
                        }
                      } finally {
                        if (mounted) setState(() => _proposalBusy = false);
                      }
                    },
            ),
            _outlinedButton(
              'Reject Proposal',
              _proposalBusy
                  ? () {}
                  : () async {
                      setState(() {
                        _proposalBusy = true;
                        _proposalError = null;
                      });
                      try {
                        await _replenishmentApi.rejectProposal(proposal.id);
                        if (mounted) {
                          await _loadPendingProposal();
                          if (mounted) {
                            setState(
                              () => _proposalMessage = 'Proposal rejected.',
                            );
                          }
                        }
                      } catch (error) {
                        if (mounted) {
                          setState(() => _proposalError = error.toString());
                        }
                      } finally {
                        if (mounted) setState(() => _proposalBusy = false);
                      }
                    },
            ),
          ],
          _outlinedButton(
            'Ask AI About This Proposal',
            () => _askAboutProposal(proposal),
          ),
          if (proposal.status == 'pending_approval')
            _outlinedButton(
              _proposalBusy ? 'Please wait…' : 'Update with Latest Prices and Stock',
              _proposalBusy ? () {} : _runReplenishmentAnalysis,
            ),
          _outlinedButton('Refresh', _loadPendingProposal),
        ],
        if (_proposals.any((entry) => entry.id != proposal?.id)) ...[
          const SizedBox(height: 16),
          _sectionTitle('Proposal history'),
          for (final entry in _proposals.where(
            (entry) => entry.id != proposal?.id,
          ))
            _listItem(
              '${entry.items.length}',
              _proposalStatus(entry.status),
              '${_dateText(entry.createdAt)} · ${_price(entry.totalCost)}',
              onTap: () => setState(() => _activeProposal = entry),
            ),
        ],
      ],
    );
  }

  Widget _profile() => StreamBuilder<BusinessRecord?>(
    stream: _repository.watchCurrentProfile(),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return _messagePanel(
          'Could not load profile: ${snapshot.error}',
          error: true,
        );
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final profile = snapshot.data;
      if (profile == null) return _messagePanel('Business profile not found.');
      final address = profile.data['address'];
      final addressData = address is Map<String, dynamic> ? address : null;
      return Column(
        children: [
          _panel(
            child: Row(
              children: [
                const CircleAvatar(
                  radius: 25,
                  backgroundColor: Color(0xFFE6F4EF),
                  child: Icon(Icons.person_outline, color: _primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        profile.text('businessName', 'Shop owner'),
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        profile.text('name'),
                        style: const TextStyle(color: _muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _panel(
            child: Column(
              children: [
                _keyValue('Phone', profile.text('phoneNumber', 'Not provided')),
                _keyValue(
                  'Email',
                  profile.text('email', _repository.currentEmail ?? ''),
                ),
                _keyValue(
                  'Address',
                  [
                        addressData?['street'],
                        addressData?['area'],
                        addressData?['city'],
                        addressData?['province'],
                      ]
                      .whereType<String>()
                      .where((part) => part.isNotEmpty)
                      .join(', '),
                ),
                _keyValue(
                  'Restocking budget',
                  profile.data['replenishmentBudget'] is num
                      ? _price(profile.amount('replenishmentBudget'))
                      : 'No limit',
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          _secondaryButton('Reports', () => _go(_WorkspaceScreen.reports)),
          _outlinedButton('Edit Profile', () => _openEditProfile(profile)),
          _outlinedButton('Settings', () => _go(_WorkspaceScreen.settings)),
        ],
      );
    },
  );

  void _openEditProfile(BusinessRecord profile) {
    final address = profile.data['address'];
    _editedProfile = profile;
    _profileForm
      ..clear()
      ..addAll({
        'name': profile.text('name'),
        'businessName': profile.text('businessName'),
        'phoneNumber': profile.text('phoneNumber'),
        for (final part in ['street', 'area', 'city', 'province'])
          part: address is Map ? '${address[part] ?? ''}' : '',
        'budget': profile.data['replenishmentBudget'] is num
            ? _plainNumber(profile.data['replenishmentBudget'] as num)
            : '',
      });
    _go(_WorkspaceScreen.editProfile);
  }

  Widget _editProfile() {
    if (_editedProfile == null) return _messagePanel('Open your profile first.');
    Widget field(String label, String name, {String helper = ''}) =>
        _editableField(
          label,
          key: ValueKey('profile-$name'),
          initial: _profileForm[name],
          helper: helper,
          numeric: name == 'budget',
          onChanged: (value) => _profileForm[name] = value,
        );
    return Column(
      children: [
        field('Owner name', 'name'),
        field('Shop name', 'businessName'),
        field('Phone number', 'phoneNumber'),
        field('Street address', 'street'),
        field('Area', 'area'),
        field('City', 'city'),
        field('Province', 'province'),
        field(
          'Budget for each AI proposal (Rs.)',
          'budget',
          helper: 'Leave empty for no limit.',
        ),
        _primaryButton(_isWriting ? 'Saving…' : 'Save Profile', () {
          final budgetText = _profileForm['budget']!.trim();
          final budget = double.tryParse(budgetText);
          if (_profileForm['name']!.trim().isEmpty ||
              _profileForm['businessName']!.trim().isEmpty ||
              (budgetText.isNotEmpty && (budget == null || budget < 0))) {
            setState(
              () => _writeError =
                  'Enter your name, shop name and a valid budget.',
            );
            return;
          }
          _write(
            () => _repository.updateProfile(
              name: _profileForm['name']!,
              businessName: _profileForm['businessName']!,
              phoneNumber: _profileForm['phoneNumber']!,
              address: {
                for (final part in ['street', 'area', 'city', 'province'])
                  part: _profileForm[part]!.trim(),
              },
              extra: {'replenishmentBudget': budget},
            ),
            onSuccess: () {
              _deliveryAddress = '';
              _buyerBusinessName = '';
              _buyerPhoneNumber = '';
              _go(_WorkspaceScreen.profile);
              _showMessage('Profile saved.');
            },
          );
        }),
      ],
    );
  }

  Widget _settings() => Column(
    children: [
      _settingsItem(
        'Ac',
        'Account details',
        'Name, shop, address and budget',
        () => _go(_WorkspaceScreen.profile),
      ),
      _settingsItem(
        'No',
        'Notifications',
        'Orders, low stock and proposals',
        () => _go(_WorkspaceScreen.notifications),
      ),
      const SizedBox(height: 10),
      _outlinedButton('Logout', _signOut),
    ],
  );

  /// Sale lines added up by product, highest quantity first.
  List<(String, int, double)> _bestSellers(List<BusinessRecord> sales) {
    final totals = <String, (int, double)>{};
    for (final sale in sales) {
      for (final item in sale.items) {
        final name = item['productName'] as String? ?? 'Product';
        final quantity = (item['quantity'] as num?)?.toInt() ?? 0;
        final amount = quantity * ((item['unitPrice'] as num?) ?? 0).toDouble();
        final previous = totals[name] ?? (0, 0.0);
        totals[name] = (previous.$1 + quantity, previous.$2 + amount);
      }
    }
    return [
      for (final entry in totals.entries)
        (entry.key, entry.value.$1, entry.value.$2),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
  }

  /// Gross profit, or null when a purchase cost was not saved with a sale.
  double? _grossProfit(List<BusinessRecord> sales) {
    var profit = 0.0;
    for (final sale in sales) {
      for (final item in sale.items) {
        final cost = item['unitCost'];
        final price = item['unitPrice'];
        final quantity = item['quantity'];
        if (cost is! num || price is! num || quantity is! num) return null;
        profit += quantity * (price - cost);
      }
    }
    return profit;
  }

  Widget _reports() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _sectionTitle('Sales'),
      const SizedBox(height: 8),
      _records(
        _salesStream,
        emptyMessage: 'No sales data is available for reporting.',
        builder: (sales) {
          final month = _salesSince(sales, 30);
          final profit = _grossProfit(month);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _panel(
                child: Column(
                  children: [
                    for (final (label, days) in const [
                      ('Today', 1),
                      ('Last 7 days', 7),
                      ('Last 30 days', 30),
                    ])
                      _keyValue(
                        '$label · ${countOf(_salesSince(sales, days).length, 'sale')}',
                        _price(_salesTotal(_salesSince(sales, days))),
                        strong: true,
                      ),
                    _keyValue(
                      'All time · ${countOf(sales.length, 'sale')}',
                      _price(_salesTotal(sales)),
                    ),
                    _keyValue(
                      'Gross profit, last 30 days',
                      profit == null
                          ? 'Some items have no purchase cost'
                          : _price(profit),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _sectionTitle('Best sellers, last 30 days'),
              if (month.isEmpty)
                _messagePanel('No sales in the last 30 days.')
              else
                _panel(
                  child: Column(
                    children: [
                      for (final product in _bestSellers(month).take(5))
                        _keyValue(
                          product.$1,
                          '${product.$2} sold · ${_price(product.$3)}',
                        ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
      const SizedBox(height: 12),
      _sectionTitle('Inventory'),
      _records(
        _inventoryStream,
        emptyMessage: 'Inventory is empty.',
        builder: (items) {
          final low = items.where(_isLowStock).toList();
          final value = items.fold<double>(
            0,
            (sum, item) =>
                sum + item.number('quantity') * item.amount('costPrice'),
          );
          return _panel(
            child: Column(
              children: [
                _keyValue('Products', '${items.length}'),
                _keyValue('Stock value at cost', _price(value)),
                _keyValue('Low or out of stock', '${low.length}', strong: true),
                for (final item in low)
                  _keyValue(
                    _recordName(item),
                    '${item.number('quantity')} ${item.text('unit', 'units')} left',
                  ),
              ],
            ),
          );
        },
      ),
      const SizedBox(height: 12),
      _sectionTitle('Purchases'),
      _records(
        _orders,
        emptyMessage: 'No purchase orders recorded.',
        builder: (orders) {
          final accepted = orders.where(
            (order) => acceptedOrderStatuses.contains(order.text('status')),
          );
          final fromAi = accepted.where(
            (order) => order.text('proposalId').isNotEmpty,
          );
          String summary(Iterable<BusinessRecord> group) =>
              '${group.length} · ${_price(_salesTotal(group.toList()))}';
          return Column(
            children: [
              _panel(
                child: Column(
                  children: [
                    _keyValue('Accepted orders', summary(accepted)),
                    _keyValue('From AI proposals', summary(fromAi)),
                  ],
                ),
              ),
              for (final order in orders.take(10))
                _listItem(
                  'Or',
                  order.text('supplierName', 'Supplier'),
                  '${_dateText(order.data['createdAt'])} · ${order.text('status', 'Unknown')}',
                  badge: _price(order.amount('total')),
                  onTap: () {
                    _selectedOrder = order;
                    _go(_WorkspaceScreen.purchaseOrder);
                  },
                ),
            ],
          );
        },
      ),
    ],
  );

  Widget _metric(String label, String value, {IconData? icon, Color? tint}) {
    return _panel(
      color: tint ?? _surface,
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, color: _primary, size: 22),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(color: _muted, fontSize: 12),
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _text,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _panel({required Widget child, Color color = _surface}) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: _border),
      boxShadow: const [
        BoxShadow(
          color: Color(0x0D172B3A),
          blurRadius: 2,
          offset: Offset(0, 1),
        ),
      ],
    ),
    child: child,
  );

  Widget _tapPanel({required Widget child, required VoidCallback onTap}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: _surface,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _border),
              ),
              child: child,
            ),
          ),
        ),
      );

  Widget _sectionTitle(String title) => Text(
    title,
    style: const TextStyle(
      color: _text,
      fontSize: 16,
      fontWeight: FontWeight.w600,
    ),
  );

  Widget _keyValue(String label, String value, {bool strong = false}) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(label, style: const TextStyle(color: _muted)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.right,
                style: TextStyle(
                  color: _text,
                  fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      );

  Widget _titleLine(String title, String amount, String badge) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 3),
            Text(amount, style: const TextStyle(color: _muted, fontSize: 12)),
          ],
        ),
      ),
      _badge(badge),
    ],
  );

  Widget _listRow(
    String initials,
    String title,
    String subtitle, {
    String? trailing,
  }) => Row(
    children: [
      _avatar(initials),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: _text,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              subtitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: _muted, fontSize: 12),
            ),
          ],
        ),
      ),
      if (trailing != null) ...[
        const SizedBox(width: 8),
        Text(
          trailing,
          textAlign: TextAlign.right,
          style: const TextStyle(
            color: _primary,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ],
  );

  Widget _listItem(
    String initials,
    String title,
    String subtitle, {
    String? badge,
    Color tint = _surface,
    VoidCallback? onTap,
  }) {
    final content = Row(
      children: [
        _avatar(initials),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: _text,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: _muted, fontSize: 12),
              ),
            ],
          ),
        ),
        if (badge != null) ...[
          const SizedBox(width: 6),
          _badge(badge, tint: tint),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: tint,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _border),
            ),
            child: content,
          ),
        ),
      ),
    );
  }

  Widget _avatar(String initials) => Container(
    width: 42,
    height: 42,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: const Color(0xFFE6F4EF),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(
      initials,
      style: const TextStyle(
        color: _primary,
        fontWeight: FontWeight.w700,
        fontSize: 13,
      ),
    ),
  );

  Widget _badge(String label, {Color tint = _successTint}) => Container(
    constraints: const BoxConstraints(maxWidth: 105),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: tint,
      borderRadius: BorderRadius.circular(50),
    ),
    child: Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: tint == _warningTint ? _warning : _success,
        fontSize: 11,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  Widget _smallButton(String title, VoidCallback onTap) => FilledButton(
    onPressed: onTap,
    style: FilledButton.styleFrom(
      backgroundColor: _primary,
      foregroundColor: Colors.white,
      minimumSize: const Size(0, 42),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    child: Text(title, style: const TextStyle(fontSize: 13)),
  );

  Widget _primaryButton(String title, VoidCallback onTap) => SizedBox(
    width: double.infinity,
    height: 48,
    child: FilledButton(
      onPressed: onTap,
      style: FilledButton.styleFrom(
        backgroundColor: _primary,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: const TextStyle(fontFamily: 'Roboto', fontWeight: FontWeight.w600),
      ),
      child: Text(title, textAlign: TextAlign.center),
    ),
  );

  Widget _secondaryButton(String title, VoidCallback onTap) => SizedBox(
    width: double.infinity,
    height: 46,
    child: FilledButton(
      onPressed: onTap,
      style: FilledButton.styleFrom(
        backgroundColor: const Color(0xFFE6F4EF),
        foregroundColor: _primary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      child: Text(title),
    ),
  );

  Widget _outlinedButton(String title, VoidCallback onTap) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: SizedBox(
      width: double.infinity,
      height: 44,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          foregroundColor: _primary,
          side: const BorderSide(color: _border),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        child: Text(title),
      ),
    ),
  );

  Widget _searchBox(
    String label, {
    String? initial,
    ValueChanged<String>? onChanged,
  }) =>
      TextFormField(
        initialValue: initial,
        onChanged: onChanged,
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search, color: _muted),
          hintText: label,
          filled: true,
          fillColor: _surface,
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: _border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: _primary),
          ),
        ),
      );

  Widget _choiceRow(
    List<String> choices, {
    required String selected,
    ValueChanged<String>? onSelect,
  }) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (var i = 0; i < choices.length; i++) ...[
          if (i > 0) const SizedBox(width: 7),
          ChoiceChip(
            label: Text(choices[i]),
            selected: choices[i] == selected,
            onSelected: onSelect == null ? null : (_) => onSelect(choices[i]),
            selectedColor: _primary,
            checkmarkColor: Colors.white,
            backgroundColor: _surface,
            labelStyle: TextStyle(
              color: choices[i] == selected ? Colors.white : _text,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
            side: BorderSide(
              color: choices[i] == selected ? _primary : _border,
            ),
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 7),
          ),
        ],
      ],
    ),
  );

  Widget _quantityControl(String unit) => _panel(
    child: Row(
      children: [
        const Expanded(
          child: Text('Quantity', style: TextStyle(color: _muted)),
        ),
        IconButton(
          onPressed: () => setState(() {
            final minimum = _selectedProduct?.number('minimumOrder', 1) ?? 1;
            if (_cartQuantity > minimum) _cartQuantity--;
          }),
          icon: const Icon(Icons.remove_circle_outline, color: _primary),
        ),
        Text(
          '$_cartQuantity $unit',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        IconButton(
          onPressed: () => setState(() {
            final stock = _selectedProduct?.number('stock') ?? 0;
            if (stock <= 0 || _cartQuantity < stock) _cartQuantity++;
          }),
          icon: const Icon(Icons.add_circle_outline, color: _primary),
        ),
      ],
    ),
  );

  Widget _editableField(
    String label, {
    Key? key,
    String? initial,
    String helper = '',
    bool numeric = false,
    ValueChanged<String>? onChanged,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      key: key,
      initialValue: initial,
      onChanged: onChanged,
      keyboardType: numeric
          ? const TextInputType.numberWithOptions(decimal: true)
          : TextInputType.text,
      decoration: InputDecoration(
        labelText: label,
        helperText: helper.isEmpty ? null : helper,
        filled: true,
        fillColor: _surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: _border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: _border),
        ),
      ),
    ),
  );

  Widget _statusCard(
    String label,
    String status, {
    Color tint = _successTint,
  }) => _panel(color: tint, child: _keyValue(label, status, strong: true));

  Widget _info(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.info_outline, size: 18, color: _muted),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(color: _muted, fontSize: 12),
          ),
        ),
      ],
    ),
  );

  Widget _settingsItem(
    String initials,
    String title,
    String subtitle,
    VoidCallback onTap,
  ) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: _tapPanel(
          onTap: onTap,
          child: _listRow(initials, title, subtitle, trailing: '›'),
        ),
      );

  String _money(int value) => value.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (match) => ',',
  );
}

class _CachedRecordStream {
  _CachedRecordStream(this._factory);

  final Stream<List<BusinessRecord>> Function() _factory;
  StreamSubscription<List<BusinessRecord>>? _subscription;
  final Set<StreamController<List<BusinessRecord>>> _listeners = {};
  List<BusinessRecord>? _latestData;
  Object? _latestError;
  bool _hasData = false;

  List<BusinessRecord> get latest => _latestData ?? const [];
  bool _hasError = false;
  bool _disposed = false;

  void _ensureSubscribed() {
    if (_disposed || _subscription != null) return;
    try {
      final source = _factory();
      _subscription = source.listen(
        (data) {
          _latestData = data;
          _hasData = true;
          _hasError = false;
          _latestError = null;
          for (final controller in _listeners.toList()) {
            if (!controller.isClosed) controller.add(data);
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          // Firestore stops a stream after an error, so the next listener has
          // to start a new one.
          unawaited(_subscription?.cancel());
          _subscription = null;
          _latestError = error;
          _hasError = true;
          for (final controller in _listeners.toList()) {
            if (!controller.isClosed) controller.addError(error, stackTrace);
          }
        },
      );
    } catch (error, stackTrace) {
      _latestError = error;
      _hasError = true;
      for (final controller in _listeners.toList()) {
        if (!controller.isClosed) controller.addError(error, stackTrace);
      }
    }
  }

  late final Stream<List<BusinessRecord>> stream = Stream<List<BusinessRecord>>.multi((controller) {
    _listeners.add(controller);
    if (_hasData && _latestData != null) {
      controller.add(_latestData!);
    } else if (_hasError && _latestError != null && _subscription != null) {
      controller.addError(_latestError!);
    }
    _ensureSubscribed();
    controller.onCancel = () {
      _listeners.remove(controller);
    };
  });

  void dispose() {
    _disposed = true;
    unawaited(_subscription?.cancel());
    _subscription = null;
    for (final controller in _listeners.toList()) {
      unawaited(controller.close());
    }
    _listeners.clear();
  }
}

class _RecordStreamView extends StatefulWidget {
  const _RecordStreamView({
    required this.stream,
    required this.builder,
    required this.emptyBuilder,
    required this.errorBuilder,
  });

  final Stream<List<BusinessRecord>> stream;
  final Widget Function(List<BusinessRecord>) builder;
  final Widget Function() emptyBuilder;
  final Widget Function(Object error) errorBuilder;

  @override
  State<_RecordStreamView> createState() => _RecordStreamViewState();
}

class _RecordStreamViewState extends State<_RecordStreamView> {
  static const _firstSnapshotTimeout = Duration(seconds: 15);
  Timer? _timeoutTimer;
  bool _timedOut = false;
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    _startTimeout();
  }

  @override
  void didUpdateWidget(covariant _RecordStreamView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.stream, oldWidget.stream)) {
      _timeoutTimer?.cancel();
      _timedOut = false;
      _startTimeout();
    }
  }

  void _startTimeout() {
    _timeoutTimer = Timer(_firstSnapshotTimeout, () {
      if (mounted) setState(() => _timedOut = true);
    });
  }

  void _retry() {
    _timeoutTimer?.cancel();
    setState(() {
      _timedOut = false;
      _attempt++;
    });
    _startTimeout();
  }

  @override
  void dispose() {
    _timeoutTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<BusinessRecord>>(
    key: ValueKey(_attempt),
    stream: widget.stream,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        _timeoutTimer?.cancel();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            widget.errorBuilder(snapshot.error!),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _retry,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Retry'),
              ),
            ),
          ],
        );
      }
      if (snapshot.hasData) _timeoutTimer?.cancel();
      if (!snapshot.hasData && _timedOut) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            widget.errorBuilder(
              'Firestore has not responded after 15 seconds. Check your internet '
              'connection and Firebase access, then reopen this screen.',
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _retry,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Retry'),
              ),
            ),
          ],
        );
      }
      if (snapshot.connectionState == ConnectionState.waiting &&
          !snapshot.hasData) {
        return const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: CircularProgressIndicator(color: _primary),
          ),
        );
      }
      final records = snapshot.data ?? const <BusinessRecord>[];
      if (records.isEmpty) return widget.emptyBuilder();
      return widget.builder(records);
    },
  );
}
