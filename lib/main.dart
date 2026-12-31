import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supplier_connect/business_data_repository.dart';
import 'package:supplier_connect/firebase_backend.dart';
import 'package:supplier_connect/firebase_options.dart';
import 'package:supplier_connect/workspace.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    if (const bool.fromEnvironment('USE_FIREBASE_EMULATORS')) {
      const host = String.fromEnvironment(
        'FIREBASE_EMULATOR_HOST',
        defaultValue: '127.0.0.1',
      );
      await FirebaseAuth.instance.useAuthEmulator(host, 9099);
      FirebaseFirestore.instance.useFirestoreEmulator(host, 8080);
    }
  } on FirebaseException catch (error) {
    runApp(
      FirebaseStartupError(
        message:
            '${error.plugin}/${error.code}: ${error.message ?? 'No details returned'}',
      ),
    );
    return;
  } on UnsupportedError catch (error) {
    runApp(
      FirebaseStartupError(message: error.message ?? 'Unsupported platform'),
    );
    return;
  }
  runApp(const SupplierConnectApp());
}

const _green = Color(0xFF07845F);
const _dark = Color(0xFF1C2D39);
const _muted = Color(0xFF65727A);
const _page = Color(0xFFF5F8F7);
const _line = Color(0xFFDCE5E2);
const _mint = Color(0xFFE4F3EE);

const citiesByProvince = <String, List<String>>{
  'Punjab': [
    'Lahore',
    'Faisalabad',
    'Rawalpindi',
    'Multan',
    'Gujranwala',
    'Sialkot',
    'Bahawalpur',
    'Sargodha',
  ],
  'Sindh': ['Karachi', 'Hyderabad', 'Sukkur', 'Larkana'],
  'Khyber Pakhtunkhwa': ['Peshawar', 'Abbottabad', 'Mardan', 'Swat'],
  'Balochistan': ['Quetta', 'Gwadar', 'Khuzdar'],
  'Islamabad Capital Territory': ['Islamabad'],
  'Azad Kashmir': ['Muzaffarabad', 'Mirpur'],
  'Gilgit-Baltistan': ['Gilgit', 'Skardu'],
};

enum _AppPage {
  splash,
  welcome,
  role,
  registration,
  login,
  forgotPassword,
  businessProfile,
  address,
  success,
  workspace,
}

ThemeData buildAppTheme() => ThemeData(
  useMaterial3: true,
  scaffoldBackgroundColor: _page,
  colorScheme: ColorScheme.fromSeed(
    seedColor: _green,
    primary: _green,
    surface: _page,
  ),
  fontFamily: 'Roboto',
);

class SupplierConnectApp extends StatelessWidget {
  const SupplierConnectApp({super.key, this.backend, this.repository});

  final FirebaseBackend? backend;
  final BusinessDataRepository? repository;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Supplier Connect',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      home: OnboardingFlow(
        backend: backend ?? FirebaseBackend(),
        repository: repository,
      ),
    );
  }
}

class FirebaseStartupError extends StatelessWidget {
  const FirebaseStartupError({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text('Firebase initialization failed: $message'),
        ),
      ),
    ),
  );
}

class OnboardingFlow extends StatefulWidget {
  const OnboardingFlow({super.key, required this.backend, this.repository});

  final FirebaseBackend backend;
  final BusinessDataRepository? repository;

  @override
  State<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends State<OnboardingFlow> {
  _AppPage _currentPage = _AppPage.splash;
  String _role = 'Shop Owner';
  String _businessType = 'Kiryana store';
  String _province = 'Punjab';
  String _city = 'Lahore';
  bool _termsAccepted = false;
  bool _isWorking = false;
  bool _restoring = false;
  String? _createdRole;
  Timer? _splashTimer;
  late final FirebaseBackend _backend = widget.backend;

  final _nameController = TextEditingController();
  final _mobileController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _businessNameController = TextEditingController();
  final _ownerNameController = TextEditingController();
  final _businessPhoneController = TextEditingController();
  final _areaController = TextEditingController();
  final _streetController = TextEditingController();
  final _loginController = TextEditingController();
  final _loginPasswordController = TextEditingController();
  final _resetController = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (_backend.currentUid != null) {
      _restoring = true;
      unawaited(_restoreSession());
    }
    _splashTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted && !_restoring && _currentPage == _AppPage.splash) {
        setState(() => _currentPage = _AppPage.welcome);
      }
    });
  }

  @override
  void dispose() {
    _splashTimer?.cancel();
    _nameController.dispose();
    _mobileController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    _businessNameController.dispose();
    _ownerNameController.dispose();
    _businessPhoneController.dispose();
    _areaController.dispose();
    _streetController.dispose();
    _loginController.dispose();
    _loginPasswordController.dispose();
    _resetController.dispose();
    super.dispose();
  }

  Future<void> _restoreSession() async {
    try {
      final role = await _backend.loadCurrentUserRole().timeout(
        const Duration(seconds: 15),
      );
      if (!mounted) return;
      _restoring = false;
      if (role != 'Wholesaler' && role != 'Shop Owner') {
        _show(_AppPage.welcome);
        _showError(
          'Your account setup is incomplete. Create the account again with the same credentials to finish saving it.',
        );
        return;
      }
      _role = role!;
      _show(_AppPage.workspace);
    } on FirebaseAuthException catch (error) {
      _restoreFailed(_firebaseError('Restoring sign-in', error));
    } on FirebaseException catch (error) {
      _restoreFailed(_firebaseError('Loading account profile', error));
    } on TimeoutException {
      _restoreFailed(
        'Your account could not be loaded. Check your internet connection, '
        'then log in again.',
      );
    }
  }

  void _restoreFailed(String message) {
    if (!mounted) return;
    _restoring = false;
    _show(_AppPage.welcome);
    _showError(message);
  }

  void _showError(String message) {
    if (!mounted) return;
    setState(() {
      _isWorking = false;
    });
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  String _firebaseError(String operation, FirebaseException error) {
    final detail = error.message?.trim();
    final code = '${error.plugin}/${error.code}';
    return detail == null || detail.isEmpty
        ? '$operation failed ($code).'
        : '$operation failed ($code): $detail';
  }

  String _fullPhoneNumber(String value) {
    final digits = value.replaceAll(RegExp(r'\D'), '');
    if (value.trim().startsWith('+')) return '+$digits';
    return '+92${digits.startsWith('0') ? digits.substring(1) : digits}';
  }

  Future<void> _createAccount() async {
    if (!_termsAccepted) {
      _showError('Accept the Terms and Privacy Policy to continue.');
      return;
    }
    if (_nameController.text.trim().isEmpty ||
        _mobileController.text.trim().isEmpty) {
      _showError('Enter your name and mobile number to continue.');
      return;
    }
    if (!_emailController.text.trim().contains('@')) {
      _showError('Enter a valid email address.');
      return;
    }
    if (_passwordController.text.length < 8 ||
        !RegExp(r'\d').hasMatch(_passwordController.text)) {
      _showError('Use a password of at least 8 characters with one number.');
      return;
    }
    if (_passwordController.text != _confirmPasswordController.text) {
      _showError('Passwords do not match.');
      return;
    }
    if (_createdRole != null &&
        _createdRole != _role &&
        _backend.currentUid != null) {
      _showError(
        'This account was already created as a $_createdRole. Choose '
        '$_createdRole to continue.',
      );
      return;
    }
    setState(() {
      _isWorking = true;
    });
    try {
      await _backend.createAccount(
        name: _nameController.text,
        email: _emailController.text,
        password: _passwordController.text,
        phoneNumber: _fullPhoneNumber(_mobileController.text),
        role: _role,
      );
      _createdRole = _role;
      _businessType = _role == 'Wholesaler'
          ? 'Grocery wholesaler'
          : 'Kiryana store';
      if (_ownerNameController.text.trim().isEmpty) {
        _ownerNameController.text = _nameController.text.trim();
      }
      if (_businessPhoneController.text.trim().isEmpty) {
        _businessPhoneController.text = _mobileController.text.trim();
      }
      _show(_AppPage.businessProfile);
    } on FirebaseAuthException catch (error) {
      _showError(_firebaseError('Account creation', error));
    } on FirebaseException catch (error) {
      _showError(_firebaseError('Saving account profile', error));
    } on StateError catch (error) {
      _showError(error.message);
    }
  }

  Future<void> _login() async {
    setState(() {
      _isWorking = true;
    });
    try {
      await _backend.signInWithEmail(
        email: _loginController.text.trim(),
        password: _loginPasswordController.text,
      );
      final role = await _backend.loadCurrentUserRole();
      if (role != 'Wholesaler' && role != 'Shop Owner') {
        throw StateError('Your account role could not be found.');
      }
      _role = role!;
      _show(_AppPage.workspace);
    } on FirebaseAuthException catch (error) {
      _showError(_firebaseError('Sign-in', error));
    } on FirebaseException catch (error) {
      _showError(_firebaseError('Loading account profile', error));
    } on StateError catch (error) {
      _showError(error.message);
    }
  }

  Future<void> _sendPasswordReset() async {
    final email = _resetController.text.trim();
    if (!email.contains('@')) {
      _showError('Enter the email address linked to your account.');
      return;
    }
    setState(() {
      _isWorking = true;
    });
    try {
      await _backend.sendPasswordResetEmail(email);
      if (!mounted) return;
      setState(() => _isWorking = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Password reset email sent.')),
      );
    } on FirebaseAuthException catch (error) {
      _showError(_firebaseError('Sending password reset', error));
    }
  }

  Future<void> _saveBusinessProfile() async {
    setState(() {
      _isWorking = true;
    });
    try {
      await _backend.saveBusinessProfile(
        name: _ownerNameController.text.trim().isEmpty
            ? _nameController.text
            : _ownerNameController.text,
        phoneNumber: _fullPhoneNumber(
          _businessPhoneController.text.trim().isEmpty
              ? _mobileController.text
              : _businessPhoneController.text,
        ),
        role: _role,
        businessName: _businessNameController.text,
        businessType: _businessType,
        province: _province,
        city: _city,
        area: _areaController.text,
        streetAddress: _streetController.text,
      );
      _show(_AppPage.success);
    } on FirebaseAuthException catch (error) {
      _showError(_firebaseError('Authenticating profile save', error));
    } on FirebaseException catch (error) {
      _showError(_firebaseError('Saving business profile', error));
    } on StateError catch (error) {
      _showError(error.message);
    }
  }

  void _show(_AppPage page) {
    _splashTimer?.cancel();
    setState(() {
      _isWorking = false;
      _currentPage = page;
    });
  }

  void _back() {
    switch (_currentPage) {
      case _AppPage.role:
        _show(_AppPage.welcome);
      case _AppPage.registration:
        _show(_AppPage.role);
      case _AppPage.login:
      case _AppPage.forgotPassword:
        _show(_AppPage.welcome);
      case _AppPage.businessProfile:
        _show(_AppPage.registration);
      case _AppPage.address:
        _show(_AppPage.businessProfile);
      case _AppPage.success:
        _show(_AppPage.welcome);
      case _AppPage.workspace:
        _show(_AppPage.welcome);
      case _AppPage.splash:
      case _AppPage.welcome:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    // The workspace handles its own back button.
    const exitPages = {_AppPage.splash, _AppPage.welcome, _AppPage.workspace};
    return PopScope(
      canPop: exitPages.contains(_currentPage),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !exitPages.contains(_currentPage)) _back();
      },
      child: Scaffold(
        body: SafeArea(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: _buildPage(),
          ),
        ),
      ),
    );
  }

  Widget _buildPage() {
    switch (_currentPage) {
      case _AppPage.splash:
        return _splashScreen();
      case _AppPage.welcome:
        return _welcomeScreen();
      case _AppPage.role:
        return _roleScreen();
      case _AppPage.registration:
        return _registrationScreen();
      case _AppPage.login:
        return _loginScreen();
      case _AppPage.forgotPassword:
        return _forgotPasswordScreen();
      case _AppPage.businessProfile:
        return _businessProfileScreen();
      case _AppPage.address:
        return _addressScreen();
      case _AppPage.success:
        return _successScreen();
      case _AppPage.workspace:
        return SupplierWorkspace(
          isWholesaler: _role == 'Wholesaler',
          repository: widget.repository,
          onSignOut: () async {
            await _backend.signOut();
            _createdRole = null;
            if (mounted) _show(_AppPage.welcome);
          },
        );
    }
  }

  Widget _splashScreen() {
    return Container(
      key: const ValueKey('splash'),
      width: double.infinity,
      color: _green,
      child: Stack(
        children: [
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(26),
                  ),
                  padding: const EdgeInsets.all(6),
                  child: Image.asset('assets/logo.png'),
                ),
                const SizedBox(height: 18),
                const Text(
                  'Supplier Connect',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 30,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Smarter Stock. Easier Business.',
                  style: TextStyle(color: Colors.white, fontSize: 16),
                ),
              ],
            ),
          ),
          const Positioned(
            bottom: 42,
            left: 0,
            right: 0,
            child: Center(
              child: SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(
                  color: Colors.white,
                  strokeWidth: 3,
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () {
                  if (!_restoring) _show(_AppPage.welcome);
                },
                splashColor: Colors.transparent,
                highlightColor: Colors.transparent,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _welcomeScreen() {
    return Container(
      key: const ValueKey('welcome'),
      color: _page,
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
      child: Column(
        children: [
          Expanded(
            flex: 5,
            child: Center(
              child: AspectRatio(
                aspectRatio: 1.4,
                child: _SupplyIllustration(),
              ),
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'Your shop and suppliers, in one place',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: _dark,
              fontSize: 25,
              height: 1.25,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Order wholesale stock, track deliveries, bill customers and know what to restock.',
            textAlign: TextAlign.center,
            style: TextStyle(color: _muted, fontSize: 16, height: 1.45),
          ),
          const Spacer(flex: 3),
          _primaryButton(
            label: 'Get Started',
            onPressed: () => _show(_AppPage.role),
          ),
          const SizedBox(height: 12),
          _outlineButton(
            label: 'Login',
            onPressed: () => _show(_AppPage.login),
          ),
        ],
      ),
    );
  }

  Widget _roleScreen() {
    return _standardPage(
      keyName: 'role',
      header: _header('Create account', onBack: _back),
      content: [
        _pageTitle('How will you use the app?'),
        const SizedBox(height: 8),
        const Text(
          'Choose one. This sets up your account.',
          style: TextStyle(color: _muted, fontSize: 16),
        ),
        const SizedBox(height: 22),
        _roleCard(
          role: 'Shop Owner',
          description: 'Purchase products, manage inventory and record sales.',
          icon: Icons.storefront_outlined,
        ),
        const SizedBox(height: 16),
        _roleCard(
          role: 'Wholesaler',
          description: 'Manage products, receive orders and serve shops.',
          icon: Icons.warehouse_outlined,
        ),
      ],
      footer: _primaryButton(
        label: 'Continue',
        onPressed: () => _show(_AppPage.registration),
      ),
    );
  }

  Widget _roleCard({
    required String role,
    required String description,
    required IconData icon,
  }) {
    final selected = _role == role;
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => setState(() => _role = role),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: selected ? _mint : Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected ? _green : _line,
            width: selected ? 2 : 1.5,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 112,
              width: double.infinity,
              child: Icon(icon, size: 96, color: _dark),
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    role,
                    style: const TextStyle(
                      color: _dark,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (selected)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: _green,
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: const Text(
                      '✓ Selected',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  )
                else
                  const Icon(
                    Icons.radio_button_unchecked,
                    color: _muted,
                    size: 26,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              description,
              style: const TextStyle(color: _muted, fontSize: 15, height: 1.4),
            ),
          ],
        ),
      ),
    );
  }

  Widget _registrationScreen() {
    return _standardPage(
      keyName: 'registration',
      header: _header('Your details', onBack: _back),
      content: [
        _fieldLabel('Business role'),
        Row(
          children: [
            Expanded(
              child: _choicePill(
                'Shop Owner',
                selected: _role == 'Shop Owner',
                onTap: () => setState(() => _role = 'Shop Owner'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _choicePill(
                'Wholesaler',
                selected: _role == 'Wholesaler',
                onTap: () => setState(() => _role = 'Wholesaler'),
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 18),
          child: Text(
            _role == 'Shop Owner'
                ? 'You will buy stock and bill customers.'
                : 'You will list products and receive shop orders.',
            style: const TextStyle(
              color: _muted,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        _inputField('Full name', controller: _nameController),
        _phoneField('Mobile number', controller: _mobileController),
        _inputField(
          'Email address',
          controller: _emailController,
          hint: 'name@example.com',
          keyboardType: TextInputType.emailAddress,
        ),
        _inputField(
          'Password',
          controller: _passwordController,
          hint: 'At least 8 characters',
          obscureText: true,
          helper: 'At least 8 characters with one number',
        ),
        _inputField(
          'Confirm password',
          controller: _confirmPasswordController,
          hint: 'Re-enter your password',
          obscureText: true,
        ),
        const SizedBox(height: 2),
        Row(
          children: [
            Checkbox(
              value: _termsAccepted,
              activeColor: _green,
              onChanged: (value) =>
                  setState(() => _termsAccepted = value ?? false),
            ),
            const Expanded(
              child: Text(
                'I accept the Terms and Privacy Policy',
                style: TextStyle(color: _dark, fontSize: 15),
              ),
            ),
          ],
        ),
      ],
      footer: _primaryButton(
        label: 'Create Account',
        onPressed: _isWorking ? null : _createAccount,
      ),
    );
  }

  Widget _loginScreen() {
    return _standardPage(
      keyName: 'login',
      header: Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 30),
        child: const Center(
          child: Text(
            'Supplier Connect',
            style: TextStyle(
              color: _dark,
              fontSize: 20,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
      content: [
        _pageTitle('Welcome back'),
        const SizedBox(height: 8),
        const Text(
          'Log in with your email address and password.',
          style: TextStyle(color: _muted, fontSize: 16),
        ),
        const SizedBox(height: 28),
        _inputField(
          'Email address',
          controller: _loginController,
          hint: 'name@example.com',
        ),
        _inputField(
          'Password',
          controller: _loginPasswordController,
          hint: 'Your password',
          obscureText: true,
        ),
        Row(
          children: [
            const Spacer(),
            TextButton(
              onPressed: () => _show(_AppPage.forgotPassword),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('Forgot password?'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _primaryButton(label: 'Login', onPressed: _isWorking ? null : _login),
      ],
      footer: Center(
        child: Wrap(
          alignment: WrapAlignment.center,
          children: [
            const Text(
              'New to Supplier Connect? ',
              style: TextStyle(color: _muted),
            ),
            GestureDetector(
              onTap: () => _show(_AppPage.role),
              child: const Text(
                'Create new account',
                style: TextStyle(color: _green, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _forgotPasswordScreen() {
    return _standardPage(
      keyName: 'forgot',
      header: _header('Reset password', onBack: _back),
      content: [
        _pageTitle('Forgot your password?'),
        const SizedBox(height: 8),
        const Text(
          'Enter the email address linked to your account. We will send a reset link.',
          style: TextStyle(color: _muted, fontSize: 16, height: 1.4),
        ),
        const SizedBox(height: 24),
        _inputField(
          'Email address',
          controller: _resetController,
          hint: 'name@example.com',
        ),
        const SizedBox(height: 4),
        _primaryButton(
          label: 'Send password reset link',
          onPressed: _isWorking ? null : _sendPasswordReset,
        ),
        const SizedBox(height: 14),
        _outlineButton(
          label: 'Back to login',
          onPressed: () => _show(_AppPage.login),
        ),
      ],
    );
  }

  Widget _businessProfileScreen() {
    final wholesaler = _role == 'Wholesaler';
    return _standardPage(
      keyName: 'business-profile',
      header: _progressHeader(
        title: wholesaler ? 'Wholesale business' : 'Shop profile',
        subtitle: 'Step 1 of 2',
        badge: _role,
        progress: 0.5,
        onBack: _back,
      ),
      content: [
        _inputField(
          wholesaler ? 'Business name' : 'Shop name',
          controller: _businessNameController,
        ),
        _inputField('Owner name', controller: _ownerNameController),
        _dropdownField(
          'Business type',
          value: _businessType,
          options: wholesaler
              ? const ['Grocery wholesaler', 'General wholesaler']
              : const ['Kiryana store', 'Convenience store', 'Other'],
          onChanged: (value) {
            if (value != null) setState(() => _businessType = value);
          },
        ),
        _phoneField(
          'Business contact number',
          controller: _businessPhoneController,
        ),
      ],
      footer: _primaryButton(
        label: 'Continue',
        onPressed: () {
          if (_businessNameController.text.trim().isEmpty) {
            _showError('Enter your business name to continue.');
            return;
          }
          _show(_AppPage.address);
        },
      ),
    );
  }

  Widget _addressScreen() {
    return _standardPage(
      keyName: 'address',
      header: _header(
        'Business address',
        subtitle: 'Step 2 of 2 · Pakistan',
        onBack: _back,
      ),
      content: [
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: const LinearProgressIndicator(
            value: 1,
            minHeight: 6,
            backgroundColor: _line,
            color: _green,
          ),
        ),
        const SizedBox(height: 16),
        _dropdownField(
          'Province',
          value: _province,
          options: citiesByProvince.keys.toList(),
          onChanged: (value) {
            if (value == null) return;
            setState(() {
              _province = value;
              _city = citiesByProvince[value]!.first;
            });
          },
        ),
        _dropdownField(
          'City',
          value: _city,
          options: citiesByProvince[_province]!,
          onChanged: (value) {
            if (value != null) setState(() => _city = value);
          },
        ),
        _inputField('Area', controller: _areaController),
        _inputField(
          'Street address',
          controller: _streetController,
          hint: 'Shop number, street, landmark',
        ),
      ],
      footer: _primaryButton(
        label: 'Save Address',
        onPressed: _isWorking ? null : _saveBusinessProfile,
      ),
    );
  }

  Widget _successScreen() {
    final wholesaler = _role == 'Wholesaler';
    return Container(
      key: const ValueKey('success'),
      color: _page,
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 18),
      child: Column(
        children: [
          const Spacer(),
          Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 142,
                height: 142,
                decoration: const BoxDecoration(
                  color: _mint,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  wholesaler ? Icons.warehouse_outlined : Icons.storefront,
                  color: _dark,
                  size: 82,
                ),
              ),
              Positioned(
                bottom: 0,
                right: -4,
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: const BoxDecoration(
                    color: Color(0xFF24723A),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.check, color: Colors.white, size: 34),
                ),
              ),
            ],
          ),
          const SizedBox(height: 30),
          const Text(
            'Account registered',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: _dark,
              fontSize: 27,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '${_businessNameController.text} is set up as a $_role.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: _muted, fontSize: 15),
          ),
          const SizedBox(height: 20),
          _nextSteps(wholesaler),
          const Spacer(),
          _primaryButton(
            label: 'Go to Dashboard',
            onPressed: () => _show(_AppPage.workspace),
          ),
        ],
      ),
    );
  }

  Widget _nextSteps(bool wholesaler) {
    final steps = wholesaler
        ? const [
            ('Now', 'Add products, prices and delivery areas.'),
            ('Later', 'Receive and deliver shop orders.'),
          ]
        : const [
            ('Now', 'Add the stock on your shelves and set sale prices.'),
            ('Later', 'Browse suppliers and place your first order.'),
          ];
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: _line),
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Color(0x10000000),
            blurRadius: 4,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'What happens next',
            style: TextStyle(
              color: _dark,
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          for (final step in steps)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEDF1F2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      step.$1,
                      style: const TextStyle(
                        color: _dark,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      step.$2,
                      style: const TextStyle(
                        color: _dark,
                        fontSize: 14,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _standardPage({
    required String keyName,
    required Widget header,
    required List<Widget> content,
    Widget? footer,
  }) {
    return Container(
      key: ValueKey(keyName),
      color: _page,
      child: Column(
        children: [
          header,
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: content,
              ),
            ),
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 10, 24, 20),
              child: footer,
            ),
        ],
      ),
    );
  }

  Widget _header(
    String title, {
    String? subtitle,
    required VoidCallback onBack,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 20, 12),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: _line)),
      ),
      child: Row(
        children: [
          _backButton(onBack),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: _dark,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(color: _muted, fontSize: 14),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _progressHeader({
    required String title,
    required String subtitle,
    required String badge,
    required double progress,
    required VoidCallback onBack,
  }) {
    return Container(
      color: _page,
      padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
      child: Column(
        children: [
          Row(
            children: [
              _backButton(onBack),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: _dark,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: const TextStyle(color: _muted, fontSize: 14),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: badge == 'Wholesaler' ? _dark : _mint,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Text(
                  badge,
                  style: TextStyle(
                    color: badge == 'Wholesaler'
                        ? Colors.white
                        : const Color(0xFF26703A),
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 6,
              backgroundColor: _line,
              color: badge == 'Wholesaler' ? _dark : _green,
            ),
          ),
        ],
      ),
    );
  }

  Widget _backButton(VoidCallback onPressed) {
    return SizedBox(
      width: 44,
      height: 44,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          padding: EdgeInsets.zero,
          side: const BorderSide(color: _line),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: const Icon(Icons.arrow_back_ios_new, color: _dark, size: 18),
      ),
    );
  }

  Widget _pageTitle(String text) {
    return Text(
      text,
      style: const TextStyle(
        color: _dark,
        fontSize: 27,
        height: 1.2,
        fontWeight: FontWeight.w700,
      ),
    );
  }

  Widget _fieldLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Text(
        text,
        style: const TextStyle(
          color: _dark,
          fontSize: 15,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _inputField(
    String label, {
    TextEditingController? controller,
    String? hint,
    TextInputType? keyboardType,
    bool obscureText = false,
    String? helper,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _fieldLabel(label),
          TextField(
            key: ValueKey(label),
            controller: controller,
            keyboardType: keyboardType,
            obscureText: obscureText,
            style: const TextStyle(color: _dark, fontSize: 16),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: const TextStyle(color: Color(0xFF8A9296)),
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 16,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _line, width: 1.2),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _green, width: 1.5),
              ),
            ),
          ),
          if (helper != null) ...[
            const SizedBox(height: 6),
            Text(helper, style: const TextStyle(color: _muted, fontSize: 13)),
          ],
        ],
      ),
    );
  }

  Widget _phoneField(
    String label, {
    required TextEditingController controller,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _fieldLabel(label),
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: _line, width: 1.2),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 16,
                  ),
                  decoration: const BoxDecoration(
                    color: Color(0xFFF0F4F2),
                    borderRadius: BorderRadius.only(
                      topLeft: Radius.circular(11),
                      bottomLeft: Radius.circular(11),
                    ),
                  ),
                  child: const Text(
                    '+92',
                    style: TextStyle(color: _dark, fontWeight: FontWeight.w600),
                  ),
                ),
                Expanded(
                  child: TextField(
                    key: ValueKey(label),
                    controller: controller,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      hintText: '300 1234567',
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.symmetric(horizontal: 14),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _dropdownField(
    String label, {
    required String value,
    required List<String> options,
    required ValueChanged<String?> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _fieldLabel(label),
          Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () async {
                final selected = await showModalBottomSheet<String>(
                  context: context,
                  builder: (context) => SafeArea(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final option in options)
                          ListTile(
                            title: Text(option),
                            trailing: option == value
                                ? const Icon(Icons.check, color: _green)
                                : null,
                            onTap: () => Navigator.pop(context, option),
                          ),
                      ],
                    ),
                  ),
                );
                if (selected != null) onChanged(selected);
              },
              child: Container(
                height: 54,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  border: Border.all(color: _line, width: 1.2),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        value,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: _dark, fontSize: 16),
                      ),
                    ),
                    const Icon(Icons.keyboard_arrow_down, color: _dark),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _choicePill(
    String text, {
    required bool selected,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      height: 44,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          foregroundColor: selected ? Colors.white : _dark,
          backgroundColor: selected ? _dark : Colors.white,
          side: BorderSide(color: selected ? _dark : _line),
          shape: const StadiumBorder(),
        ),
        child: Text(
          text,
          maxLines: 1,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
    );
  }

  Widget _primaryButton({
    required String label,
    required VoidCallback? onPressed,
  }) {
    return SizedBox(
      width: double.infinity,
      height: 56,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: _green,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(fontFamily: 'Roboto', fontSize: 17, fontWeight: FontWeight.w600),
        ),
        child: _isWorking
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  color: Colors.white,
                  strokeWidth: 2,
                ),
              )
            : Text(label),
      ),
    );
  }

  Widget _outlineButton({
    required String label,
    required VoidCallback onPressed,
  }) {
    return SizedBox(
      width: double.infinity,
      height: 56,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: _green,
          backgroundColor: Colors.white,
          side: const BorderSide(color: _green, width: 1.2),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(fontFamily: 'Roboto', fontSize: 17, fontWeight: FontWeight.w600),
        ),
        child: Text(label),
      ),
    );
  }
}

class _SupplyIllustration extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: _mint,
        borderRadius: BorderRadius.circular(24),
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              Icon(Icons.warehouse_outlined, color: _dark, size: 42),
              Icon(Icons.local_shipping_outlined, color: _dark, size: 34),
              Icon(Icons.warehouse_outlined, color: _dark, size: 42),
            ],
          ),
          const Icon(Icons.storefront_outlined, color: _dark, size: 58),
          const Text(
            'Your shop',
            style: TextStyle(
              color: _dark,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
