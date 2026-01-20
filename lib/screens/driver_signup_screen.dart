import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
// UPDATED IMPORT FOR REALTIME DATABASE
import 'package:firebase_database/firebase_database.dart';
import 'dart:async';

class DriverSignupScreen extends StatefulWidget {
  const DriverSignupScreen({super.key});

  @override
  State<DriverSignupScreen> createState() => _DriverSignupScreenState();
}

class _DriverSignupScreenState extends State<DriverSignupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _firstNameController = TextEditingController();
  final _surnameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _licenseController = TextEditingController();
  final _numberPlateController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _isLoading = false;
  bool _isPlateValid = false;
  String? _plateError;
  String _plateStatus = 'query'; // 'query', 'valid', 'invalid'
  Timer? _debounce;

  @override
  void dispose() {
    _firstNameController.dispose();
    _surnameController.dispose();
    _phoneController.dispose();
    _licenseController.dispose();
    _numberPlateController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  // -----------------------------------------------------------
  // PLATE VALIDATION – FORMAT AND UNIQUENESS IN /BUSES
  // -----------------------------------------------------------
  Future<void> _validatePlate(String plate) async {
    if (plate.trim().isEmpty) {
      if (mounted) {
        setState(() {
          _isPlateValid = false;
          _plateError = 'Number plate is required';
          _plateStatus = 'query';
        });
      }
      return;
    }

    final normalizedPlate = plate.toUpperCase().trim();

    // Format validation: Three uppercase letters followed by one or more digits
    final formatRegex = RegExp(r'^[A-Z]{3}\d+$');
    if (!formatRegex.hasMatch(normalizedPlate)) {
      if (mounted) {
        setState(() {
          _isPlateValid = false;
          _plateError = 'Invalid format. Must be three letters followed by numbers (e.g., ABC123)';
          _plateStatus = 'invalid';
        });
      }
      return;
    }

    final query = FirebaseDatabase.instance
        .ref('buses')
        .orderByKey()  // Use orderByKey since plates are keys
        .equalTo(normalizedPlate);
    final snapshot = await query.get();

    bool valid = !snapshot.exists;
    String? error = snapshot.exists ? 'Number plate already registered to another bus' : null;

    if (mounted) {
      setState(() {
        _isPlateValid = valid;
        _plateError = error;
        _plateStatus = valid ? 'valid' : 'invalid';
      });
    }
  }

  // --- SIGN UP LOGIC ---
  Future<void> _signUp() async {
    // VALIDATION UPDATED: only checks form validation now
    if (!_formKey.currentState!.validate()) {
      _showSnackbar('Please fill out all required fields.', isError: true);
      return;
    }

    final numberPlate = _numberPlateController.text.toUpperCase().trim();
    if (numberPlate.isEmpty || !_isPlateValid) {
      _showSnackbar('Please enter a valid number plate.', isError: true);
      return;
    }

    // Double-check uniqueness to prevent race conditions
    final busQuery = FirebaseDatabase.instance
        .ref('buses')
        .orderByKey()
        .equalTo(numberPlate);
    final busSnapshot = await busQuery.get();
    if (busSnapshot.exists) {
      _showSnackbar('Number plate already in use. Please choose another.', isError: true);
      return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      // 1. Create user with Email and Password
      final userCredential = await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: _emailController.text.trim(),
        password: _passwordController.text,
      );
      final user = userCredential.user;

      if (user != null) {
        final firstName = _firstNameController.text.trim();
        final surname = _surnameController.text.trim();
        final phoneNumber = _phoneController.text.trim();
        final fullName = '$firstName $surname';
        final licenseNumber = _licenseController.text.trim();

        // 2. Save Driver details to /users
        final DatabaseReference userRef = FirebaseDatabase.instance.ref('users/${user.uid}');
        await userRef.set({
          'role': 'Driver',
          'fullName': fullName,
          'firstName': firstName,
          'surname': surname,
          'phoneNumber': phoneNumber,
          'licenseNumber': licenseNumber,
          'numberPlate': numberPlate,
          'createdAt': ServerValue.timestamp, // Use ServerValue.timestamp for RTDB
          'status': 'Pending Verification', // Initial status
        });

        // 3. Save Bus details to /buses/{numberPlate}
        final DatabaseReference busRef = FirebaseDatabase.instance.ref('buses/$numberPlate');
        await busRef.set({
          'driverName': firstName,
          'driverSurname': surname,
          'phoneNumber': phoneNumber,
          'registeredBy': user.uid,
          'timestamp': ServerValue.timestamp,
        });

        _showSnackbar('Registration successful! Please log in.', isError: false);
        // Navigate back to the Login Screen
        Navigator.pop(context);
      }
    } on FirebaseAuthException catch (e) {
      String message = e.message ?? 'Registration failed.';
      _showSnackbar(message, isError: true);
    } catch (e) {
      _showSnackbar('An unexpected error occurred: $e', isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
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
      appBar: AppBar(
        title: const Text('Driver Registration', style: TextStyle(color: Colors.white)),
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      extendBodyBehindAppBar: true, // Allow body to show behind transparent app bar
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [Colors.blue[700]!, Colors.teal[300]!],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16.0),
            child: Form(
              key: _formKey,
              child: Card(
                elevation: 10,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                color: Colors.white.withOpacity(0.95),
                child: Padding(
                  padding: const EdgeInsets.all(25.0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.directions_bus, size: 60, color: Colors.teal[500]),
                      const SizedBox(height: 10),
                      Text(
                        'Driver Account Setup',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          color: Colors.teal[500],
                        ),
                      ),
                      const SizedBox(height: 20),

                      // First Name
                      TextFormField(
                        controller: _firstNameController,
                        decoration: _inputDecoration(
                          'First Name', Icons.person_outline,
                        ),
                        validator: (value) => value!.isEmpty ? 'Enter your first name' : null,
                      ),
                      const SizedBox(height: 15),

                      // Surname
                      TextFormField(
                        controller: _surnameController,
                        decoration: _inputDecoration(
                          'Surname', Icons.person,
                        ),
                        validator: (value) => value!.isEmpty ? 'Enter your surname' : null,
                      ),
                      const SizedBox(height: 15),

                      // Driver's Phone
                      TextFormField(
                        controller: _phoneController,
                        decoration: _inputDecoration(
                          "Driver's Phone Number", Icons.phone,
                        ),
                        keyboardType: TextInputType.phone,
                        validator: (value) => value!.isEmpty ? 'Enter your phone number' : null,
                      ),
                      const SizedBox(height: 15),

                      // Driver's License Number
                      TextFormField(
                        controller: _licenseController,
                        decoration: _inputDecoration(
                          "Driver's License Number", Icons.badge_outlined,
                        ),
                        validator: (value) => value!.isEmpty ? 'Enter license number' : null,
                      ),
                      const SizedBox(height: 15),

                      // Vehicle Number Plate
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _numberPlateController,
                              onChanged: (value) {
                                _debounce?.cancel();
                                _debounce = Timer(const Duration(milliseconds: 500), () {
                                  _validatePlate(value);
                                });
                              },
                              decoration: InputDecoration(
                                labelText: "Vehicle Number Plate",
                                hintText: "e.g., ABC123",
                                prefixIcon: const Icon(Icons.directions_bus),
                                errorText: _plateError,
                                suffixIcon: _plateError == null || _plateStatus == 'query'
                                    ? null
                                    : (_isPlateValid
                                    ? const Icon(Icons.check_circle, color: Colors.green)
                                    : const Icon(Icons.error, color: Colors.red)),
                              ),
                              textCapitalization: TextCapitalization.characters,
                              validator: (value) => value!.isEmpty ? 'Enter vehicle number plate' : null,
                            ),
                          ),
                          IconButton(
                            icon: Icon(
                              _plateStatus == 'query'
                                  ? Icons.search
                                  : (_plateStatus == 'valid'
                                  ? Icons.check_circle
                                  : Icons.close),
                              color: _plateStatus == 'query'
                                  ? null
                                  : (_plateStatus == 'valid' ? Colors.green : Colors.red),
                            ),
                            onPressed: () => _validatePlate(_numberPlateController.text),
                            tooltip: 'Query Plate Availability',
                          ),
                        ],
                      ),
                      const SizedBox(height: 15),

                      // Email
                      TextFormField(
                        controller: _emailController,
                        decoration: _inputDecoration(
                          'Email', Icons.email,
                        ),
                        keyboardType: TextInputType.emailAddress,
                        validator: (value) => value!.isEmpty || !value.contains('@') ? 'Enter a valid email' : null,
                      ),
                      const SizedBox(height: 15),

                      // Password
                      TextFormField(
                        controller: _passwordController,
                        decoration: _inputDecoration(
                          'Password (min 6 characters)', Icons.lock,
                        ),
                        obscureText: true,
                        validator: (value) => value!.length < 6 ? 'Password must be at least 6 characters' : null,
                      ),

                      const SizedBox(height: 25), // Spacer before the button

                      // Register Button
                      ElevatedButton(
                        onPressed: _isLoading || !_isPlateValid ? null : _signUp,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.teal[500],
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 30),
                          minimumSize: const Size(double.infinity, 50),
                        ),
                        child: _isLoading
                            ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(color: Colors.white, strokeWidth: 3),
                        )
                            : const Text('Register Account', style: TextStyle(color: Colors.white, fontSize: 16)),
                      ),
                      const SizedBox(height: 15),
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: Text(
                          'Already have an account? Login',
                          style: TextStyle(color: Colors.blue[700]),
                        ),
                      )
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  InputDecoration _inputDecoration(String label, IconData icon) {
    return InputDecoration(
      labelText: label,
      prefixIcon: Icon(icon, color: Colors.blueGrey),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      filled: true,
      fillColor: Colors.grey[50],
    );
  }
}

// Placeholder main function for running this file independently
void main() {
  runApp(const MaterialApp(
    home: DriverSignupScreen(),
  ));
}