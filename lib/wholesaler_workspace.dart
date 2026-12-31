import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:material_ui/material_ui.dart';

import 'business_data_repository.dart';

const _primary = Color(0xFF087F5B);
const _navy = Color(0xFF172B3A);
const _background = Color(0xFFF7F9F8);
const _surface = Colors.white;
const _text = Color(0xFF202B33);
const _muted = Color(0xFF5F6B73);
const _border = Color(0xFFE3E8E6);
const _successTint = Color(0xFFE6F4EA);
const _warning = Color(0xFF805300);
const _warningTint = Color(0xFFFFF3D6);

bool _isDeliveredOrder(BusinessRecord order) =>
    ['Delivered', 'Partially Received', 'Received'].contains(
      order.text('status'),
    );

enum _WholesaleScreen {
  dashboard,
  catalog,
  addProduct,
  editProduct,
  incomingOrders,
  orderDetail,
  deliveries,
  customers,
  customerDetail,
  reports,
  profile,
  editProfile,
  notifications,
  settings,
}

class WholesalerWorkspace extends StatefulWidget {
  const WholesalerWorkspace({super.key, this.repository, this.onSignOut});

  final BusinessDataRepository? repository;
  final Future<void> Function()? onSignOut;

  @override
  State<WholesalerWorkspace> createState() => _WholesalerWorkspaceState();
}

class _WholesalerWorkspaceState extends State<WholesalerWorkspace> {
  late final BusinessDataRepository _repository =
      widget.repository ?? BusinessDataRepository();
  _WholesaleScreen _screen = _WholesaleScreen.dashboard;
  String _orderStatus = 'All';
  String _category = 'All';
  bool _available = true;
  bool _busy = false;
  String? _writeError;
  BusinessRecord? _selectedProduct;
  BusinessRecord? _selectedOrder;
  BusinessRecord? _selectedCustomer;
  List<BusinessRecord> _notifications = const [];
  String? _notificationsError;
  StreamSubscription<List<BusinessRecord>>? _notificationsSubscription;
  String _paymentMethod = 'Cash';
  DateTime _paymentDate = DateTime.now();
  final Map<String, TextEditingController> _profileFields = {
    for (final name in [
      'name',
      'businessName',
      'phoneNumber',
      'street',
      'area',
      'city',
      'province',
      'deliveryCharge',
    ])
      name: TextEditingController(),
  };
  final _productName = TextEditingController();
  final _productBrand = TextEditingController();
  final _productCategory = TextEditingController();
  final _productDescription = TextEditingController();
  final _productUnit = TextEditingController();
  final _productPrice = TextEditingController();
  final _productStock = TextEditingController();
  final _productMinimumOrder = TextEditingController(text: '1');
  final _productLeadTime = TextEditingController(text: '2');
  final _paymentAmount = TextEditingController();
  final _paymentReference = TextEditingController();
  final _searchProducts = TextEditingController();
  final _searchCustomers = TextEditingController();

  static const _headers = <_WholesaleScreen, (String, String)>{
    _WholesaleScreen.dashboard: ('Dashboard', 'Wholesaler workspace'),
    _WholesaleScreen.catalog: ('Product Catalog', 'Your business products'),
    _WholesaleScreen.addProduct: ('Add Product', 'New catalog item'),
    _WholesaleScreen.editProduct: ('Edit Product', 'Update catalog item'),
    _WholesaleScreen.incomingOrders: ('Incoming Orders', 'Manage shop orders'),
    _WholesaleScreen.orderDetail: ('Order details', 'Incoming order'),
    _WholesaleScreen.deliveries: ('Delivery Management', 'Confirmed orders'),
    _WholesaleScreen.customers: ('Customer Accounts', 'Your shop customers'),
    _WholesaleScreen.customerDetail: (
      'Customer details',
      'Account information',
    ),
    _WholesaleScreen.reports: ('Business Reports', 'Business performance'),
    _WholesaleScreen.profile: ('Profile', 'Business account'),
    _WholesaleScreen.editProfile: ('Edit Profile', 'Business and delivery'),
    _WholesaleScreen.notifications: ('Notifications', 'Order updates'),
    _WholesaleScreen.settings: ('Settings', 'Account'),
  };

  @override
  void initState() {
    super.initState();
    _listenToNotifications();
  }

  void _listenToNotifications() {
    unawaited(_notificationsSubscription?.cancel());
    _notificationsError = null;
    try {
      _notificationsSubscription = _repository.watchNotifications().listen(
        (entries) {
          if (mounted) {
            setState(() {
              _notifications = entries;
              _notificationsError = null;
            });
          }
        },
        onError: (Object error) {
          if (mounted) setState(() => _notificationsError = '$error');
        },
      );
    } catch (error) {
      _notificationsError = '$error';
    }
  }

  @override
  void dispose() {
    _productName.dispose();
    _productBrand.dispose();
    _productCategory.dispose();
    _productDescription.dispose();
    _productUnit.dispose();
    _productPrice.dispose();
    _productStock.dispose();
    _productMinimumOrder.dispose();
    _productLeadTime.dispose();
    unawaited(_notificationsSubscription?.cancel());
    for (final controller in _profileFields.values) {
      controller.dispose();
    }
    _paymentAmount.dispose();
    _paymentReference.dispose();
    _searchProducts.dispose();
    _searchCustomers.dispose();
    super.dispose();
  }

  Widget _loadRecords(
    Stream<List<BusinessRecord>> Function() load,
    String emptyMessage,
    Widget Function(List<BusinessRecord>) builder,
  ) {
    late final Stream<List<BusinessRecord>> stream;
    try {
      if (_repository.currentUid == null) {
        throw StateError('Sign in to access wholesaler business data.');
      }
      stream = load();
    } catch (error) {
      return _messagePanel('Could not load data: $error');
    }
    return StreamBuilder<List<BusinessRecord>>(
      stream: stream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _messagePanel('Could not load data: ${snapshot.error}');
        }
        if (!snapshot.hasData) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.data!.isEmpty && emptyMessage.isNotEmpty) {
          return _messagePanel(emptyMessage);
        }
        return builder(snapshot.data!);
      },
    );
  }

  Widget _messagePanel(String message) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: _panel(
      child: Text(message, style: const TextStyle(color: _muted, height: 1.4)),
    ),
  );

  Widget _writeErrorBanner() => _writeError == null
      ? const SizedBox.shrink()
      : _messagePanel('Could not save changes: $_writeError');

  Future<void> _write(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _writeError = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _writeError = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
    final parts = value
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty);
    return parts
        .take(2)
        .map((part) => part.substring(0, 1).toUpperCase())
        .join();
  }

  String _money(num value) {
    final text = value.toStringAsFixed(value == value.roundToDouble() ? 0 : 2);
    // 12345.50 becomes 12,345.50, as on the shop's screens.
    final grouped = text.replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+(\.|$))'),
      (match) => '${match[1]},',
    );
    return 'Rs. $grouped';
  }

  /// Orders are numbered 1, 2, 3… from the oldest one this wholesaler received.
  String _orderName(List<BusinessRecord> orders, BusinessRecord order) {
    final sorted = [...orders]
      ..sort((a, b) => _createdAt(a).compareTo(_createdAt(b)));
    return 'Order ${sorted.indexWhere((entry) => entry.id == order.id) + 1}';
  }

  String _plainNumber(num value) =>
      value == value.roundToDouble() ? '${value.round()}' : '$value';

  BusinessRecord _latest(
    List<BusinessRecord> records,
    BusinessRecord selected,
  ) => records.firstWhere(
    (record) => record.id == selected.id,
    orElse: () => selected,
  );

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  DateTime _createdAt(BusinessRecord record) {
    final value = record.data['createdAt'];
    if (value is Timestamp) return value.toDate();
    return value is DateTime ? value : DateTime.fromMillisecondsSinceEpoch(0);
  }

  String _shortDate(dynamic value) {
    final date = value is Timestamp
        ? value.toDate()
        : value is DateTime
        ? value
        : null;
    if (date == null) return 'Date unavailable';
    return '${date.day} ${_month(date.month)}';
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

  void _editProduct(BusinessRecord product) {
    _selectedProduct = product;
    _productName.text = product.text('name');
    _productBrand.text = product.text('brand');
    _productCategory.text = product.text('category');
    _productDescription.text = product.text('description');
    _productUnit.text = product.text('unit');
    _productPrice.text = _plainNumber(product.amount('price'));
    _productStock.text = product.number('stock').toString();
    _productMinimumOrder.text = product.number('minimumOrder', 1).toString();
    _productLeadTime.text = product.number('leadTimeDays', 2).toString();
    _available = product.data['available'] != false;
    _go(_WholesaleScreen.editProduct);
  }

  void _newProduct() {
    _selectedProduct = null;
    _productName.clear();
    _productBrand.clear();
    _productCategory.clear();
    _productDescription.clear();
    _productUnit.clear();
    _productPrice.clear();
    _productStock.clear();
    _productMinimumOrder.text = '1';
    _productLeadTime.text = '2';
    _available = true;
    _go(_WholesaleScreen.addProduct);
  }

  Future<void> _saveProduct() async {
    final price = double.tryParse(_productPrice.text.trim());
    final stock = int.tryParse(_productStock.text.trim());
    final minimumOrder = int.tryParse(_productMinimumOrder.text.trim());
    final leadTimeDays = int.tryParse(_productLeadTime.text.trim());
    if (_productName.text.trim().isEmpty ||
        _productCategory.text.trim().isEmpty ||
        _productUnit.text.trim().isEmpty ||
        price == null ||
        price <= 0 ||
        stock == null ||
        stock < 0 ||
        minimumOrder == null ||
        minimumOrder < 1 ||
        leadTimeDays == null ||
        leadTimeDays < 0) {
      setState(
        () => _writeError = 'Enter a name, category, unit, a price above 0, stock of 0 or more, a minimum order of at least 1, and lead time of 0 or more days.',
      );
      return;
    }
    await _write(() async {
      final profile = await _repository.watchCurrentProfile().first;
      final businessName = profile?.text('businessName') ?? '';
      await _repository.saveProduct(
        productId: _selectedProduct?.id,
        name: _productName.text,
        brand: _productBrand.text,
        category: _productCategory.text,
        description: _productDescription.text,
        unit: _productUnit.text,
        price: price,
        stock: stock,
        minimumOrder: minimumOrder,
        leadTimeDays: leadTimeDays,
        available: _available,
        ownerName: businessName.isNotEmpty
            ? businessName
            : _repository.currentDisplayName ?? _repository.currentEmail ?? '',
      );
      if (mounted) _go(_WholesaleScreen.catalog);
    });
  }

  Future<void> _deleteProduct(BusinessRecord product) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete product?'),
        content: Text(
          'Delete ${product.text('name', 'this product')} from your catalog?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _write(() => _repository.deleteProduct(product.id));
    }
  }

  Future<void> _changeOrderStatus(BusinessRecord order, String status) async {
    await _write(() async {
      await _repository.updateOrderStatus(order.id, status);
      _showMessage('Order changed to $status.');
    });
  }

  Future<void> _cancelOrder(BusinessRecord order) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Cancel this order?'),
        content: const Text(
          'The items go back to your stock and the shop will not owe for them.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Go back'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Cancel order'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _changeOrderStatus(order, 'Cancelled');
    }
  }

  void _go(_WholesaleScreen screen) => setState(() {
    _screen = screen;
    _writeError = null;
  });

  void _back() {
    const parents = <_WholesaleScreen, _WholesaleScreen>{
      _WholesaleScreen.catalog: _WholesaleScreen.dashboard,
      _WholesaleScreen.addProduct: _WholesaleScreen.catalog,
      _WholesaleScreen.editProduct: _WholesaleScreen.catalog,
      _WholesaleScreen.incomingOrders: _WholesaleScreen.dashboard,
      _WholesaleScreen.orderDetail: _WholesaleScreen.incomingOrders,
      _WholesaleScreen.deliveries: _WholesaleScreen.dashboard,
      _WholesaleScreen.customers: _WholesaleScreen.dashboard,
      _WholesaleScreen.customerDetail: _WholesaleScreen.customers,
      _WholesaleScreen.reports: _WholesaleScreen.profile,
      _WholesaleScreen.profile: _WholesaleScreen.dashboard,
      _WholesaleScreen.editProfile: _WholesaleScreen.profile,
      _WholesaleScreen.notifications: _WholesaleScreen.dashboard,
      _WholesaleScreen.settings: _WholesaleScreen.profile,
    };
    _go(parents[_screen] ?? _WholesaleScreen.dashboard);
  }

  int get _navIndex {
    switch (_screen) {
      case _WholesaleScreen.catalog:
      case _WholesaleScreen.addProduct:
      case _WholesaleScreen.editProduct:
        return 1;
      case _WholesaleScreen.incomingOrders:
      case _WholesaleScreen.orderDetail:
      case _WholesaleScreen.deliveries:
        return 2;
      case _WholesaleScreen.customers:
      case _WholesaleScreen.customerDetail:
        return 3;
      case _WholesaleScreen.profile:
      case _WholesaleScreen.reports:
      case _WholesaleScreen.editProfile:
      case _WholesaleScreen.settings:
        return 4;
      default:
        return 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final header = _headers[_screen]!;
    return PopScope(
      canPop: _screen == _WholesaleScreen.dashboard,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _screen != _WholesaleScreen.dashboard) _back();
      },
      child: ColoredBox(
      color: _background,
      child: Column(
        children: [
          _header(header.$1, header.$2),
          Expanded(
            child: SingleChildScrollView(
              key: ValueKey(_screen),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              child: Column(children: [_writeErrorBanner(), _body()]),
            ),
          ),
          _navigation(),
        ],
      ),
      ),
    );
  }

  Widget _header(String title, String subtitle) => Container(
    width: double.infinity,
    color: _navy,
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
    child: Row(
      children: [
        if (_screen != _WholesaleScreen.dashboard)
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
                style: const TextStyle(color: Color(0xFFDCE5E8), fontSize: 13),
              ),
            ],
          ),
        ),
        if (_screen == _WholesaleScreen.dashboard)
          IconButton(
            onPressed: () => _go(_WholesaleScreen.notifications),
            icon: Badge(
              isLabelVisible: _unread.isNotEmpty,
              label: Text('${_unread.length}'),
              child: const Icon(
                Icons.notifications_none,
                color: Colors.white,
              ),
            ),
          ),
      ],
    ),
  );

  Widget _navigation() {
    const items = [
      (Icons.home_outlined, 'Home', _WholesaleScreen.dashboard),
      (Icons.inventory_2_outlined, 'Products', _WholesaleScreen.catalog),
      (Icons.receipt_long_outlined, 'Orders', _WholesaleScreen.incomingOrders),
      (Icons.storefront_outlined, 'Customers', _WholesaleScreen.customers),
      (Icons.person_outline, 'Profile', _WholesaleScreen.profile),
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
        onDestinationSelected: (index) => _go(items[index].$3),
        destinations: [
          for (final item in items)
            NavigationDestination(icon: Icon(item.$1), label: item.$2),
        ],
      ),
    );
  }

  Widget _body() {
    switch (_screen) {
      case _WholesaleScreen.dashboard:
        return _dashboard();
      case _WholesaleScreen.catalog:
        return _catalog();
      case _WholesaleScreen.addProduct:
        return _productForm(isNew: true);
      case _WholesaleScreen.editProduct:
        return _productForm(isNew: false);
      case _WholesaleScreen.incomingOrders:
        return _incomingOrders();
      case _WholesaleScreen.orderDetail:
        return _orderDetail();
      case _WholesaleScreen.deliveries:
        return _deliveries();
      case _WholesaleScreen.customers:
        return _customers();
      case _WholesaleScreen.customerDetail:
        return _customerDetail();
      case _WholesaleScreen.reports:
        return _reports();
      case _WholesaleScreen.profile:
        return _profile();
      case _WholesaleScreen.editProfile:
        return _editProfile();
      case _WholesaleScreen.notifications:
        return _notificationList();
      case _WholesaleScreen.settings:
        return _settings();
    }
  }

  Widget _dashboard() => _loadRecords(
    () => _repository.watchOrders(asSupplier: true),
    '',
    (orders) {
      final pending = orders
          .where((o) => o.text('status') == 'New')
          .length;
      final confirmed = orders
          .where((o) => o.text('status') == 'Confirmed')
          .length;
      final delivered = orders.where(_isDeliveredOrder).length;
      final totalSales = orders
          .where(_isDeliveredOrder)
          .fold<double>(
            0,
            (runningTotal, order) => runningTotal + order.amount('total'),
          );
      final recent = [...orders]
        ..sort((a, b) => _createdAt(b).compareTo(_createdAt(a)));
      return Column(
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
                Text(
                  'Your wholesaler business',
                  style: TextStyle(
                    color: _text,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _metric('Incoming orders', '${orders.length}')),
              const SizedBox(width: 8),
              Expanded(
                child: _metric('Pending', '$pending', tint: _warningTint),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _metric('Confirmed', '$confirmed', tint: _successTint),
              ),
              const SizedBox(width: 8),
              Expanded(child: _metric('Delivered', '$delivered')),
            ],
          ),
          const SizedBox(height: 10),
          _metric('Recorded sales', _money(totalSales)),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: _primaryButton('Add Product', _newProduct)),
              const SizedBox(width: 8),
              Expanded(
                child: _outlineButton(
                  'Manage Products',
                  () => _go(_WholesaleScreen.catalog),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _outlineButton(
                  'View Orders',
                  () => _go(_WholesaleScreen.incomingOrders),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _outlineButton(
                  'View Customers',
                  () => _go(_WholesaleScreen.customers),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _section('Recent incoming orders'),
          if (recent.isEmpty) _messagePanel('No incoming orders yet.'),
          for (final order in recent.take(3))
            _listItem(
              _initials(order.text('buyerBusinessName', 'Customer')),
              order.text('buyerBusinessName', 'Customer'),
              '${_orderName(orders, order)} · ${_money(order.amount('total'))}',
              badge: order.text('status', 'New'),
              onTap: () {
                _selectedOrder = order;
                _go(_WholesaleScreen.orderDetail);
              },
            ),
          const SizedBox(height: 8),
          _outlineButton(
            'Delivery Management',
            () => _go(_WholesaleScreen.deliveries),
          ),
        ],
      );
    },
  );

  Widget _catalog() => _loadRecords(
    () => _repository.watchProducts(ownerUid: _repository.currentUid),
    'No products in your catalog. Add your first product to get started.',
    (products) {
      final filtered = products.where((product) {
        final matchesCategory =
            _category == 'All' ||
            product.text('category').toLowerCase() == _category.toLowerCase();
        final query = _searchProducts.text.trim().toLowerCase();
        final matchesQuery =
            query.isEmpty ||
            '${product.text('name')} ${product.text('brand')} ${product.text('category')}'
                .toLowerCase()
                .contains(query);
        return matchesCategory && matchesQuery;
      }).toList();
      return Column(
        children: [
          _search(
            'Search products',
            controller: _searchProducts,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          _chips(
            [
              'All',
              ...products
                  .map((p) => p.text('category'))
                  .where((c) => c.isNotEmpty)
                  .toSet()
                  .toList()
                ..sort(),
            ],
            selected: _category,
            onChanged: (value) => setState(() => _category = value),
          ),
          const SizedBox(height: 8),
          _primaryButton('Add Product', _newProduct),
          if (filtered.isEmpty)
            _messagePanel('No products match this search or category.'),
          for (final product in filtered)
            _listItem(
              _initials(product.text('name', 'Product')),
              product.text('name', 'Unnamed product'),
              '${_money(product.amount('price'))} · ${product.number('stock')} ${product.text('unit')}',
              badge: product.data['available'] == false
                  ? 'Unavailable'
                  : (product.number('stock') == 0
                        ? 'Out of stock'
                        : 'Available'),
              tint: product.number('stock') == 0 ? _warningTint : _surface,
              actions: [
                ('Edit', () => _editProduct(product)),
                ('Delete', () => _deleteProduct(product)),
              ],
            ),
        ],
      );
    },
  );

  Widget _productForm({required bool isNew}) => Column(
    children: [
      _field('Product name', controller: _productName),
      _field('Brand', controller: _productBrand),
      _field('Category', controller: _productCategory),
      _chips(
        const ['Grocery', 'Dairy', 'Beverages', 'Snacks', 'Household'],
        selected: _productCategory.text,
        onChanged: (value) => setState(() => _productCategory.text = value),
      ),
      const SizedBox(height: 10),
      _field('Description', controller: _productDescription, maxLines: 2),
      _field('Package size / unit', controller: _productUnit),
      _field('Wholesale price (Rs.)', controller: _productPrice, numeric: true),
      _field('Available stock', controller: _productStock, numeric: true),
      _field(
        'Minimum order quantity',
        controller: _productMinimumOrder,
        numeric: true,
      ),
      _field(
        'Supplier lead time (days)',
        controller: _productLeadTime,
        numeric: true,
      ),
      if (!isNew) ...[
        _section('Availability'),
        const SizedBox(height: 8),
        _chips(
          ['Available', 'Unavailable'],
          selected: _available ? 'Available' : 'Unavailable',
          onChanged: (value) =>
              setState(() => _available = value == 'Available'),
        ),
        const SizedBox(height: 12),
      ],
      _primaryButton(
        isNew ? 'Save Product' : 'Save Changes',
        _busy ? () {} : _saveProduct,
      ),
    ],
  );

  Widget _incomingOrders() => _loadRecords(
    () => _repository.watchOrders(asSupplier: true),
    'No incoming orders yet.',
    (orders) {
      final statuses = [
        'All',
        ...orders.map((order) => order.text('status', 'New')).toSet().toList()
          ..sort(),
      ];
      final filtered =
          orders
              .where(
                (order) =>
                    _orderStatus == 'All' ||
                    order.text('status') == _orderStatus,
              )
              .toList()
            ..sort((a, b) => _createdAt(b).compareTo(_createdAt(a)));
      return Column(
        children: [
          _chips(
            statuses,
            selected: _orderStatus,
            onChanged: (value) => setState(() => _orderStatus = value),
          ),
          if (filtered.isEmpty)
            _messagePanel('No orders have status “$_orderStatus”.'),
          for (final order in filtered)
            _listItem(
              _initials(order.text('buyerBusinessName', 'Customer')),
              order.text('buyerBusinessName', 'Customer'),
              '${_orderName(orders, order)} · ${_shortDate(order.data['createdAt'])} · ${_money(order.amount('total'))}',
              badge: order.text('status', 'New'),
              tint:
                  order.text('status') == 'New'
                  ? _warningTint
                  : _surface,
              onTap: () {
                _selectedOrder = order;
                _go(_WholesaleScreen.orderDetail);
              },
            ),
        ],
      );
    },
  );

  /// The next delivery step for an accepted order.
  static const _nextStatus = {
    'Confirmed': 'Dispatched',
    'Preparing': 'Dispatched',
    'Dispatched': 'Delivered',
  };

  Widget _orderDetail() {
    final selected = _selectedOrder;
    if (selected == null) {
      return _messagePanel('Select an incoming order to view its details.');
    }
    return _loadRecords(
      () => _repository.watchOrders(asSupplier: true),
      'This order is no longer available.',
      (orders) {
        final order = _latest(orders, selected);
        return _orderDetailBody(order, _orderName(orders, order));
      },
    );
  }

  Widget _orderDetailBody(BusinessRecord order, String orderName) {
    final status = order.text('status', 'New');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _panel(
          child: Column(
            children: [
              _keyValue('Shop', order.text('buyerBusinessName', 'Customer')),
              _keyValue('Owner', order.text('buyerName', 'Not provided')),
              _keyValue(
                'Phone',
                order.text('buyerPhoneNumber', 'Not provided'),
              ),
              _keyValue('Order number', orderName, strong: true),
              _keyValue('Placed', _shortDate(order.data['createdAt'])),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _panel(
          child: Column(
            children: [
              for (final item in order.items) ...[
                _keyValue(
                  '${item['productName'] ?? 'Product'} · ${item['quantity'] ?? 0} × ${_money((item['unitPrice'] as num?) ?? 0)}',
                  _money(
                    ((item['quantity'] as num?) ?? 0) *
                        ((item['unitPrice'] as num?) ?? 0),
                  ),
                ),
                if (status == 'Partially Received' ||
                    order.data['closedShort'] == true)
                  _keyValue(
                    'Received by shop',
                    '${item['receivedQuantity'] ?? 0} of ${item['quantity'] ?? 0}',
                  ),
              ],
              const Divider(color: _border),
              if (order.amount('deliveryCharge') > 0)
                _keyValue(
                  'Delivery charge',
                  _money(order.amount('deliveryCharge')),
                ),
              if (order.amount('shortfallAmount') > 0) ...[
                _keyValue(
                  'Ordered total',
                  _money(order.amount('orderedTotal')),
                ),
                _keyValue(
                  'Not received by shop',
                  '- ${_money(order.amount('shortfallAmount'))}',
                ),
              ],
              _keyValue('Total', _money(order.amount('total')), strong: true),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _panel(
          child: Column(
            children: [
              _keyValue(
                'Address',
                order.text('deliveryAddress', 'Not provided'),
              ),
              _keyValue('Notes', order.text('notes', 'None')),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _status(
          'Order status',
          status,
          tint: status == 'New' ? _warningTint : _successTint,
        ),
        const SizedBox(height: 8),
        if (status == 'New') ...[
          _primaryButton(
            _busy ? 'Saving…' : 'Accept Order',
            _busy ? () {} : () => _changeOrderStatus(order, 'Confirmed'),
          ),
          _outlineButton(
            'Reject Order',
            _busy ? () {} : () => _changeOrderStatus(order, 'Rejected'),
          ),
        ],
        if (_nextStatus.containsKey(status))
          _primaryButton(
            _busy ? 'Saving…' : 'Mark as ${_nextStatus[status]}',
            _busy
                ? () {}
                : () => _changeOrderStatus(order, _nextStatus[status]!),
          ),
        if (status == 'Confirmed')
          _outlineButton(
            'Mark as Preparing',
            _busy ? () {} : () => _changeOrderStatus(order, 'Preparing'),
          ),
        if (status == 'Confirmed' || status == 'Preparing')
          _outlineButton(
            'Cancel Order',
            _busy ? () {} : () => _cancelOrder(order),
          ),
        _outlineButton(
          'Delivery Management',
          () => _go(_WholesaleScreen.deliveries),
        ),
      ],
    );
  }

  Widget _deliveries() => _loadRecords(
    () => _repository.watchOrders(asSupplier: true),
    'No confirmed orders to deliver.',
    (orders) {
      final deliveryOrders = orders
          .where(
            (order) =>
                _nextStatus.containsKey(order.text('status')),
          )
          .toList();
      if (deliveryOrders.isEmpty) {
        return _messagePanel('No confirmed orders to deliver.');
      }
      return Column(
        children: [
          for (final order in deliveryOrders)
            _deliveryCard(
              initials: _initials(order.text('buyerBusinessName', 'Customer')),
              shop: order.text('buyerBusinessName', 'Customer'),
              order: '${_orderName(orders, order)} · ${_money(order.amount('total'))}',
              date: _shortDate(order.data['createdAt']),
              notes: order.text('notes', 'No delivery notes'),
              status: order.text('status'),
              button: 'Mark as ${_nextStatus[order.text('status')]}',
              onPressed: () => _changeOrderStatus(
                order,
                _nextStatus[order.text('status')]!,
              ),
            ),
        ],
      );
    },
  );

  Widget _deliveryCard({
    required String initials,
    required String shop,
    required String order,
    required String date,
    required String notes,
    required String button,
    required VoidCallback onPressed,
    String? status,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _row(initials, shop, order, trailing: status),
          const SizedBox(height: 10),
          _keyValue('Order date', date),
          _keyValue('Notes', notes),
          _primaryButton(_busy ? 'Saving…' : button, _busy ? () {} : onPressed),
        ],
      ),
    ),
  );

  Widget _customers() => _loadRecords(
    _repository.watchCustomers,
    'No customer accounts yet. Customers are added when you accept an order.',
    (customers) {
      final query = _searchCustomers.text.trim().toLowerCase();
      final filtered = customers
          .where(
            (customer) =>
                '${customer.text('businessName')} ${customer.text('contactName')} ${customer.text('phoneNumber')}'
                    .toLowerCase()
                    .contains(query),
          )
          .toList();
      return Column(
        children: [
          _search(
            'Search shops',
            controller: _searchCustomers,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          if (filtered.isEmpty)
            _messagePanel('No customers match this search.'),
          for (final customer in filtered)
            _customerCard(
              customer: customer,
              initials: _initials(customer.text('businessName', 'Customer')),
              name: customer.text('businessName', 'Customer'),
              details:
                  '${customer.text('phoneNumber', 'No phone number')} · Last order ${_shortDate(customer.data['lastOrderAt'])}',
              purchases: _money(customer.amount('totalPurchases')),
              outstanding: _balanceText(customer),
            ),
        ],
      );
    },
  );

  Widget _customerCard({
    required BusinessRecord customer,
    required String initials,
    required String name,
    required String details,
    required String purchases,
    required String outstanding,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: _tapPanel(
      onTap: () {
        _selectedCustomer = customer;
        _go(_WholesaleScreen.customerDetail);
      },
      child: Column(
        children: [
          _row(initials, name, details, trailing: 'Details ›'),
          const Divider(color: _border, height: 20),
          _keyValue('Total purchases', purchases),
          _keyValue('Outstanding', outstanding, strong: true),
        ],
      ),
    ),
  );

  /// Accepted orders minus recorded payments. Both screens use this value.
  double _balance(BusinessRecord customer) =>
      customer.amount('totalPurchases') - customer.amount('totalPaid');

  String _balanceText(BusinessRecord customer) {
    final balance = _balance(customer);
    return balance < 0
        ? '${_money(-balance)} paid in advance'
        : _money(balance);
  }

  Widget _customerDetail() {
    final selected = _selectedCustomer;
    if (selected == null) {
      return _messagePanel('Select a customer to view account details.');
    }
    return _loadRecords(
      _repository.watchCustomers,
      'This customer is no longer available.',
      (customers) => _customerDetailBody(_latest(customers, selected)),
    );
  }

  Widget _customerDetailBody(BusinessRecord customer) => Column(
    children: [
      _panel(
        child: Column(
          children: [
            _keyValue(
              'Business name',
              customer.text('businessName', 'Customer'),
            ),
            _keyValue('Contact', customer.text('contactName', 'Not provided')),
            _keyValue('Phone', customer.text('phoneNumber', 'Not provided')),
            _keyValue(
              'Accepted purchases',
              _money(customer.amount('totalPurchases')),
            ),
            _keyValue('Total paid', _money(customer.amount('totalPaid'))),
            _keyValue(
              'Outstanding balance',
              _balanceText(customer),
              strong: true,
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      _loadRecords(
        () => _repository.watchOrders(asSupplier: true),
        'No orders have been placed by this customer.',
        (orders) {
          final customerOrders = orders
              .where(
                (order) => order.text('buyerUid') == customer.text('buyerUid'),
              )
              .toList();
          return Column(
            children: [
              _section('Order history'),
              if (customerOrders.isEmpty)
                _messagePanel('No orders have been placed by this customer.'),
              for (final order in customerOrders)
                _listItem(
                  'PO',
                  '${countOf(order.items.length, 'product')} · ${_money(order.amount('total'))}',
                  _shortDate(order.data['createdAt']),
                  badge: order.text('status', 'New'),
                  onTap: () {
                    _selectedOrder = order;
                    _go(_WholesaleScreen.orderDetail);
                  },
                ),
            ],
          );
        },
      ),
      const SizedBox(height: 12),
      _loadRecords(
        () => _repository.watchCustomerPayments(
          customerId: customer.id,
          buyerUid: customer.text('buyerUid'),
        ),
        'No payments have been recorded for this customer.',
        (payments) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _section('Payment history'),
            for (final payment in payments)
              _listItem(
                'Rs',
                _money(payment.amount('amount')),
                [
                  _shortDate(
                    payment.data['paidAt'] ?? payment.data['createdAt'],
                  ),
                  payment.text('method'),
                  payment.text('reference'),
                ].where((part) => part.isNotEmpty).join(' · '),
                badge: 'Recorded',
              ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      _section('Record a payment'),
      const SizedBox(height: 8),
      _field(
        'Amount received (Rs.)',
        controller: _paymentAmount,
        numeric: true,
      ),
      _chips(
        const ['Cash', 'Bank transfer', 'JazzCash', 'Easypaisa', 'Cheque'],
        selected: _paymentMethod,
        onChanged: (value) => setState(() => _paymentMethod = value),
      ),
      const SizedBox(height: 10),
      _field('Reference number (optional)', controller: _paymentReference),
      _outlineButton(
        'Payment date: ${_shortDate(_paymentDate)}',
        _pickPaymentDate,
      ),
      const SizedBox(height: 8),
      _primaryButton(
        _busy ? 'Saving…' : 'Record Payment',
        _busy ? () {} : () => _recordPayment(customer),
      ),
      const SizedBox(height: 6),
      const Text(
        'Manual record only. It does not process or verify a payment.',
        style: TextStyle(color: _muted, fontSize: 12),
      ),
    ],
  );

  Future<void> _pickPaymentDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _paymentDate,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
    );
    if (picked != null && mounted) setState(() => _paymentDate = picked);
  }

  Future<void> _recordPayment(BusinessRecord customer) async {
    final amount = double.tryParse(_paymentAmount.text.trim());
    if (amount == null || amount <= 0) {
      setState(
        () => _writeError = 'Enter a payment amount greater than zero.',
      );
      return;
    }
    await _write(
      () => _repository.recordPayment(
        customerId: customer.id,
        buyerUid: customer.text('buyerUid'),
        amount: amount,
        method: _paymentMethod,
        reference: _paymentReference.text,
        paidAt: _paymentDate,
      ),
    );
    if (_writeError == null && mounted) {
      _paymentAmount.clear();
      _paymentReference.clear();
      setState(() => _paymentDate = DateTime.now());
      _showMessage('Payment recorded.');
    }
  }

  Widget _reports() => _loadRecords(
    () => _repository.watchOrders(asSupplier: true),
    '',
    (orders) => _loadRecords(
      _repository.watchCustomers,
      '',
      (customers) {
        final delivered = orders.where(_isDeliveredOrder).toList();
        final salesTotal = delivered.fold<double>(
          0,
          (total, order) => total + order.amount('total'),
        );
        final outstanding = customers.fold<double>(
          0,
          (total, customer) => total + _balance(customer).clamp(0, double.infinity),
        );
        final sold = <String, int>{};
        for (final order in delivered) {
          for (final item in order.items) {
            final name = item['productName'] as String? ?? 'Product';
            final quantity = order.data['closedShort'] == true
                ? item['receivedQuantity']
                : item['quantity'];
            sold[name] =
                (sold[name] ?? 0) + ((quantity as num?)?.toInt() ?? 0);
          }
        }
        final topProducts = sold.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        final topCustomers = [...customers]
          ..sort(
            (a, b) => b
                .amount('totalPurchases')
                .compareTo(a.amount('totalPurchases')),
          );
        final statuses =
            orders.map((order) => order.text('status', 'New')).toSet().toList()
              ..sort();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: _metric('Total orders', '${orders.length}')),
                const SizedBox(width: 8),
                Expanded(
                  child: _metric('Delivered sales', _money(salesTotal)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: _metric('Customers', '${customers.length}')),
                const SizedBox(width: 8),
                Expanded(
                  child: _metric(
                    'Outstanding',
                    _money(outstanding),
                    tint: _warningTint,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _section('Top products'),
            if (topProducts.isEmpty)
              _messagePanel('No delivered orders yet.')
            else
              _panel(
                child: Column(
                  children: [
                    for (final entry in topProducts.take(5))
                      _keyValue(entry.key, '${entry.value} sold'),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            _section('Customers by purchases'),
            if (topCustomers.isEmpty)
              _messagePanel('No customers yet.')
            else
              _panel(
                child: Column(
                  children: [
                    for (final customer in topCustomers.take(5))
                      _keyValue(
                        customer.text('businessName', 'Customer'),
                        '${_money(customer.amount('totalPurchases'))} · owes ${_balanceText(customer)}',
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            _section('Order status overview'),
            _panel(
              child: Column(
                children: [
                  for (final status in statuses)
                    _keyValue(
                      status,
                      '${orders.where((order) => order.text('status', 'New') == status).length} orders',
                    ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );

  Widget _profile() => StreamBuilder<BusinessRecord?>(
    stream: _repository.watchCurrentProfile(),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return _messagePanel('Could not load profile: ${snapshot.error}');
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final profile = snapshot.data;
      if (profile == null) return _messagePanel('Business profile not found.');
      return Column(
        children: [
          _panel(
            child: Column(
              children: [
                _keyValue('Business name', profile.text('businessName')),
                _keyValue('Owner name', profile.text('name')),
                _keyValue('Business type', profile.text('businessType')),
                _keyValue('Phone', profile.text('phoneNumber', 'Not provided')),
                _keyValue(
                  'Email',
                  profile.text('email', _repository.currentEmail ?? ''),
                ),
                _keyValue('Address', _addressText(profile.data['address'])),
                _keyValue(
                  'Delivery charge',
                  profile.amount('deliveryCharge') > 0
                      ? _money(profile.amount('deliveryCharge'))
                      : 'Free',
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _primaryButton(
            'Business Reports',
            () => _go(_WholesaleScreen.reports),
          ),
          _outlineButton('Edit Profile', () => _openEditProfile(profile)),
          _outlineButton('Settings', () => _go(_WholesaleScreen.settings)),
        ],
      );
    },
  );

  List<BusinessRecord> get _unread =>
      _notifications.where((entry) => entry.data['read'] != true).toList();

  Widget _notificationList() {
    if (_notificationsError != null) {
      return Column(
        children: [
          _messagePanel('Could not load notifications: $_notificationsError'),
          const SizedBox(height: 8),
          _outlineButton('Retry', () => setState(_listenToNotifications)),
        ],
      );
    }
    if (_notifications.isEmpty) return _messagePanel('No notifications yet.');
    final unread = _unread;
    return Column(
      children: [
        if (unread.isNotEmpty)
          _outlineButton(
            'Mark all as read',
            () => _write(
              () => _repository.markNotificationsRead(
                unread.map((entry) => entry.id),
              ),
            ),
          ),
        for (final entry in _notifications)
          _listItem(
            entry.data['read'] == true ? '✓' : '•',
            entry.text('title', 'Update'),
            '${entry.text('body')} · ${_shortDate(entry.data['createdAt'])}',
            tint: entry.data['read'] == true ? _surface : _warningTint,
            onTap: () => _openNotification(entry),
          ),
      ],
    );
  }

  Future<void> _openNotification(BusinessRecord entry) async {
    if (entry.data['read'] != true) {
      unawaited(
        _repository.markNotificationsRead([entry.id]).catchError((Object _) {}),
      );
    }
    try {
      final orders = await _repository.watchOrders(asSupplier: true).first;
      for (final order in orders) {
        if (order.id != entry.text('orderId') || !mounted) continue;
        _selectedOrder = order;
        _go(_WholesaleScreen.orderDetail);
        return;
      }
    } catch (error) {
      if (mounted) setState(() => _writeError = error.toString());
    }
  }

  String _addressText(Object? address) {
    if (address is! Map) return 'Not provided';
    final text = [
      address['street'],
      address['area'],
      address['city'],
      address['province'],
    ].whereType<String>().where((part) => part.isNotEmpty).join(', ');
    return text.isEmpty ? 'Not provided' : text;
  }

  void _openEditProfile(BusinessRecord profile) {
    final address = profile.data['address'];
    for (final name in ['name', 'businessName', 'phoneNumber']) {
      _profileFields[name]!.text = profile.text(name);
    }
    for (final part in ['street', 'area', 'city', 'province']) {
      _profileFields[part]!.text = address is Map
          ? '${address[part] ?? ''}'
          : '';
    }
    _profileFields['deliveryCharge']!.text = _plainNumber(
      profile.amount('deliveryCharge'),
    );
    _go(_WholesaleScreen.editProfile);
  }

  Widget _editProfile() => Column(
    children: [
      _field('Owner name', controller: _profileFields['name']),
      _field('Business name', controller: _profileFields['businessName']),
      _field('Phone number', controller: _profileFields['phoneNumber']),
      _field('Street address', controller: _profileFields['street']),
      _field('Area', controller: _profileFields['area']),
      _field('City', controller: _profileFields['city']),
      _field('Province', controller: _profileFields['province']),
      _field(
        'Delivery charge per order (Rs.)',
        controller: _profileFields['deliveryCharge'],
        numeric: true,
      ),
      _primaryButton(
        _busy ? 'Saving…' : 'Save Profile',
        _busy ? () {} : _saveProfile,
      ),
    ],
  );

  Future<void> _saveProfile() async {
    String value(String name) => _profileFields[name]!.text.trim();
    final chargeText = value('deliveryCharge');
    final charge = chargeText.isEmpty ? 0.0 : double.tryParse(chargeText);
    if (value('name').isEmpty ||
        value('businessName').isEmpty ||
        charge == null ||
        charge < 0) {
      setState(
        () => _writeError =
            'Enter your name, business name and a valid delivery charge.',
      );
      return;
    }
    await _write(() async {
      await _repository.updateProfile(
        name: value('name'),
        businessName: value('businessName'),
        phoneNumber: value('phoneNumber'),
        address: {
          for (final part in ['street', 'area', 'city', 'province'])
            part: value(part),
        },
        extra: {'deliveryCharge': charge},
      );
      if (!mounted) return;
      _go(_WholesaleScreen.profile);
      _showMessage('Profile saved.');
    });
  }

  Widget _settings() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _settingsItem(
        'Ac',
        'Account details',
        'Business, address and delivery charge',
        () => _go(_WholesaleScreen.profile),
      ),
      _settingsItem(
        'No',
        'Notifications',
        'New orders and order updates',
        () => _go(_WholesaleScreen.notifications),
      ),
      const SizedBox(height: 8),
      _outlineButton('Sign out', _signOut),
    ],
  );

  Widget _metric(String label, String value, {Color tint = _surface}) => _panel(
    color: tint,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: _muted, fontSize: 12)),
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
  );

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
      Material(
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
      );

  Widget _section(String text) => Align(
    alignment: Alignment.centerLeft,
    child: Text(
      text,
      style: const TextStyle(
        color: _text,
        fontSize: 16,
        fontWeight: FontWeight.w600,
      ),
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
            const SizedBox(width: 8),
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

  Widget _row(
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
        const SizedBox(width: 6),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 110),
          child: Text(
            trailing,
            textAlign: TextAlign.right,
            style: const TextStyle(
              color: _primary,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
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
    List<(String, VoidCallback)> actions = const [],
  }) => Padding(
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
          child: Column(
            children: [
              _row(initials, title, subtitle, trailing: badge),
              if (actions.isNotEmpty) ...[
                const Divider(color: _border, height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    for (var i = 0; i < actions.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      TextButton(
                        onPressed: actions[i].$2,
                        style: TextButton.styleFrom(
                          foregroundColor: i == 1 ? _warning : _primary,
                          visualDensity: VisualDensity.compact,
                        ),
                        child: Text(actions[i].$1),
                      ),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );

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

  Widget _status(String label, String value, {Color tint = _successTint}) =>
      _panel(color: tint, child: _keyValue(label, value, strong: true));

  Widget _search(
    String hint, {
    TextEditingController? controller,
    ValueChanged<String>? onChanged,
  }) => TextField(
    controller: controller,
    onChanged: onChanged,
    decoration: InputDecoration(
      prefixIcon: const Icon(Icons.search, color: _muted),
      hintText: hint,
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

  Widget _chips(
    List<String> options, {
    required String selected,
    ValueChanged<String>? onChanged,
  }) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (var i = 0; i < options.length; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          ChoiceChip(
            label: Text(options[i]),
            selected: options[i] == selected,
            onSelected: onChanged == null ? null : (_) => onChanged(options[i]),
            selectedColor: _primary,
            checkmarkColor: Colors.white,
            backgroundColor: _surface,
            side: BorderSide(
              color: options[i] == selected ? _primary : _border,
            ),
            labelStyle: TextStyle(
              color: options[i] == selected ? Colors.white : _text,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 6),
          ),
        ],
      ],
    ),
  );

  Widget _field(
    String label, {
    String? initial,
    TextEditingController? controller,
    bool numeric = false,
    int maxLines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextFormField(
      controller: controller,
      initialValue: initial,
      key: label == 'Supplier lead time (days)'
          ? const ValueKey('product-lead-time-days')
          : null,
      keyboardType: numeric
          ? const TextInputType.numberWithOptions(decimal: true)
          : TextInputType.text,
      maxLines: maxLines,
      decoration: InputDecoration(
        labelText: label,
        filled: true,
        fillColor: _surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 12,
        ),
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

  Widget _primaryButton(
    String label,
    VoidCallback onPressed, {
    IconData? icon,
  }) => SizedBox(
    width: double.infinity,
    height: 46,
    child: FilledButton.icon(
      onPressed: onPressed,
      icon: icon == null ? const SizedBox.shrink() : Icon(icon, size: 18),
      label: Text(label, textAlign: TextAlign.center),
      style: FilledButton.styleFrom(
        backgroundColor: _primary,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: const TextStyle(fontFamily: 'Roboto', fontWeight: FontWeight.w600, fontSize: 13),
      ),
    ),
  );

  Widget _outlineButton(
    String label,
    VoidCallback onPressed, {
    IconData? icon,
  }) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: SizedBox(
      width: double.infinity,
      height: 44,
      child: OutlinedButton.icon(
        onPressed: onPressed,
        icon: icon == null ? const SizedBox.shrink() : Icon(icon, size: 18),
        label: Text(label, textAlign: TextAlign.center),
        style: OutlinedButton.styleFrom(
          foregroundColor: _primary,
          side: const BorderSide(color: _border),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: const TextStyle(fontFamily: 'Roboto', fontWeight: FontWeight.w600, fontSize: 13),
        ),
      ),
    ),
  );

  Widget _settingsItem(
    String initials,
    String title,
    String subtitle,
    VoidCallback onTap,
  ) => _listItem(initials, title, subtitle, badge: '›', onTap: onTap);
}
