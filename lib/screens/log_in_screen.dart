import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'driver_signup_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> with SingleTickerProviderStateMixin {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final LocalAuthentication auth = LocalAuthentication();
  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  String? _selectedRole;
  late AnimationController _controller;
  late Animation<double> _fadeAnimation;

  bool _isCheckComplete = false;
  bool _canAuthenticateBiometrically = false;
  bool _isAuthenticating = false;
  String? _lastLoggedInUserId;
  String? _lastLoggedInRole;
  String? _lastLoggedInEmail;
  String? _lastLoggedInPassword;
  String _biometricType = '';

  @override
  void initState() {
    super.initState();
    _checkBiometricsAndLastUser();

    _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 400));
    _fadeAnimation = CurvedAnimation(parent: _controller, curve: Curves.easeIn);
    _controller.forward();
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _navigateToDashboard(String role) {
    _showSnackbar('Welcome back, $role!', isError: false);
    Navigator.pushReplacementNamed(context, '/home');
  }

  Future<void> _checkBiometricsAndLastUser() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final lastUserId = prefs.getString('lastUserId');
      final lastUserRole = prefs.getString('lastUserRole');
      final lastEmail = await _secureStorage.read(key: 'lastEmail');
      final lastPassword = await _secureStorage.read(key: 'lastPassword');

      final bool deviceSupported = await auth.isDeviceSupported();
      final List<BiometricType> availableBiometrics = await auth.getAvailableBiometrics();

      String detectedType = '';
      if (availableBiometrics.contains(BiometricType.face)) {
        detectedType = 'Face ID';
      } else if (availableBiometrics.contains(BiometricType.fingerprint)) {
        detectedType = 'Fingerprint';
      } else if (deviceSupported) {
        detectedType = 'Device Lock';
      }

      final bool canUseBiometrics = deviceSupported &&
          lastUserId != null &&
          lastUserRole != null &&
          lastEmail != null &&
          lastPassword != null;

      setState(() {
        _canAuthenticateBiometrically = canUseBiometrics;
        _lastLoggedInUserId = lastUserId;
        _lastLoggedInRole = lastUserRole;
        _lastLoggedInEmail = lastEmail;
        _lastLoggedInPassword = lastPassword;
        _biometricType = detectedType;
        _isCheckComplete = true;
      });
    } catch (e) {
      setState(() => _isCheckComplete = true);
    }
  }

  Future<void> _saveLastUser(String userId, String email, String password, String role) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString('lastUserId', userId);
    await prefs.setString('lastUserRole', role);
    await _secureStorage.write(key: 'lastEmail', value: email);
    await _secureStorage.write(key: 'lastPassword', value: password);
  }

  Future<void> _showSaveBiometricsDialog(String userId, String email, String password, String role) async {
    final bool deviceSupported = await auth.isDeviceSupported();
    if (!deviceSupported) {
      _navigateToDashboard(role);
      return;
    }

    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Enable Quick Login?'),
        content: Text('Save your credentials and use $_biometricType to log in faster next time?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('No thanks')),
          ElevatedButton(onPressed: () => Navigator.pop(context, true), child: const Text('Yes, save')),
        ],
      ),
    );

    if (result == true) {
      await _saveLastUser(userId, email, password, role);
    }
    _navigateToDashboard(role);
  }

  Future<void> _loginWithBiometrics() async {
    if (_isAuthenticating) return;
    setState(() => _isAuthenticating = true);

    try {
      final authenticated = await auth.authenticate(
        localizedReason: 'Log in quickly with $_biometricType',
        options: const AuthenticationOptions(biometricOnly: false),
      );

      if (authenticated && _lastLoggedInEmail != null && _lastLoggedInPassword != null) {
        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: _lastLoggedInEmail!,
          password: _lastLoggedInPassword!,
        );

        final role = _lastLoggedInRole!;
        await FirebaseDatabase.instance.ref('users/${FirebaseAuth.instance.currentUser!.uid}').update({
          'lastLogin': DateTime.now().toIso8601String(),
        });

        _navigateToDashboard(role);
      }
    } catch (e) {
      _showSnackbar('Quick login failed. Please try again.', isError: true);
    } finally {
      if (mounted) setState(() => _isAuthenticating = false);
    }
  }

  // NEW: Forgot Password Function
  Future<void> _resetPassword() async {
    final email = _emailController.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      _showSnackbar('Please enter a valid email address.', isError: true);
      return;
    }

    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      _showSnackbar('Password reset email sent! Check your inbox.', isError: false);
    } on FirebaseAuthException catch (e) {
      String msg = 'Failed to send reset email.';
      if (e.code == 'user-not-found') {
        msg = 'No account found with this email.';
      }
      _showSnackbar(msg, isError: true);
    }
  }

  Future<void> _login() async {
    if (_selectedRole == null) {
      _showSnackbar('Please select your role.', isError: true);
      return;
    }

    final email = _emailController.text.trim();
    final password = _passwordController.text;

    if (email.isEmpty || password.isEmpty) {
      _showSnackbar('Please fill in all fields.', isError: true);
      return;
    }

    try {
      final credential = await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email,
        password: password,
      );

      final user = credential.user!;
      final role = _selectedRole!;

      await FirebaseDatabase.instance.ref('users/${user.uid}').update({
        'role': role,
        'lastLogin': DateTime.now().toIso8601String(),
      });

      await _showSaveBiometricsDialog(user.uid, email, password, role);
    } on FirebaseAuthException catch (e) {
      String message = 'Login failed. Please try again.';
      if (e.code == 'user-not-found' || e.code == 'wrong-password' || e.code == 'invalid-credential') {
        message = 'Incorrect email or password.';
      } else if (e.code == 'invalid-email') {
        message = 'Invalid email address.';
      } else if (e.code == 'too-many-requests') {
        message = 'Too many attempts. Try again later.';
      }
      _showSnackbar(message, isError: true);
    } catch (e) {
      _showSnackbar('An error occurred. Please try again.', isError: true);
    }
  }

  void _showSnackbar(String message, {required bool isError}) {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Colors.red[700] : Colors.green[700],
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [Colors.blue[700]!, Colors.teal[300]!],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Center(
          child: FadeTransition(
            opacity: _fadeAnimation,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16.0),
              child: _isCheckComplete
                  ? Card(
                elevation: 10,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                color: Colors.white.withOpacity(0.95),
                child: Padding(
                  padding: const EdgeInsets.all(25.0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.payment, size: 60, color: Colors.blue[700]),
                      const SizedBox(height: 10),
                      Text(
                        'Kulima Tower Levy Login',
                        style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: Colors.blue[700]),
                      ),
                      const SizedBox(height: 20),

                      // Email
                      TextField(
                        controller: _emailController,
                        decoration: InputDecoration(
                          labelText: 'Email',
                          prefixIcon: const Icon(Icons.email),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          filled: true,
                          fillColor: Colors.grey[50],
                        ),
                        keyboardType: TextInputType.emailAddress,
                      ),
                      const SizedBox(height: 15),

                      // Password
                      TextField(
                        controller: _passwordController,
                        obscureText: true,
                        decoration: InputDecoration(
                          labelText: 'Password',
                          prefixIcon: const Icon(Icons.lock),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          filled: true,
                          fillColor: Colors.grey[50],
                        ),
                      ),
                      const SizedBox(height: 15),

                      // Role Dropdown
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.grey[300]!),
                          color: Colors.grey[50],
                        ),
                        child: DropdownButton<String>(
                          hint: const Text('Select Role'),
                          value: _selectedRole,
                          isExpanded: true,
                          underline: const SizedBox(),
                          items: ['Supervisor', 'Collector', 'Driver']
                              .map((role) => DropdownMenuItem(value: role, child: Text(role)))
                              .toList(),
                          onChanged: (val) => setState(() => _selectedRole = val),
                        ),
                      ),
                      const SizedBox(height: 20),

                      // Login Button
                      ElevatedButton(
                        onPressed: _login,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.blue[700],
                          minimumSize: const Size(double.infinity, 50),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        child: const Text('Login', style: TextStyle(fontSize: 16, color: Colors.white)),
                      ),

                      // Quick Biometric Login
                      if (_canAuthenticateBiometrically) ...[
                        const SizedBox(height: 15),
                        const Divider(),
                        const SizedBox(height: 10),
              ElevatedButton.icon(
                onPressed: _isAuthenticating ? null : _loginWithBiometrics,
                icon: _isAuthenticating
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                    : Icon(
                  _biometricType.contains('Face') ? Icons.face : Icons.fingerprint,
                  color: Colors.white,
                ),
                label: Text(
                  _isAuthenticating ? 'Authenticating...' : 'Quick Login with $_biometricType',
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.teal[600],
                  minimumSize: const Size(double.infinity, 50),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),

                      ],

                      const SizedBox(height: 15),

                      // Forgot Password Button
                      TextButton(
                        onPressed: _resetPassword,
                        child: Text(
                          'Forgot Password?',
                          style: TextStyle(color: Colors.blue[700], fontWeight: FontWeight.bold),
                        ),
                      ),

                      const SizedBox(height: 10),

                      // Driver Signup Link
                      TextButton(
                        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DriverSignupScreen())),
                        child: Text(
                          'Are you a Driver? Sign Up Here',
                          style: TextStyle(color: Colors.blue[700], fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                ),
              )
                  : const Center(child: CircularProgressIndicator(color: Colors.white)),
            ),
          ),
        ),
      ),
    );
  }
}