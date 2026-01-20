import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'dart:async';
import 'dart:math';
import 'package:qr_flutter/qr_flutter.dart';

class DriverPaymentScreen extends StatefulWidget {
  const DriverPaymentScreen({super.key});

  @override
  _DriverPaymentScreenState createState() => _DriverPaymentScreenState();
}

class _DriverPaymentScreenState extends State<DriverPaymentScreen> {
  final _nameController = TextEditingController();
  final _surnameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _numberPlateController = TextEditingController();
  final _amountController = TextEditingController();

  String _status = '';
  String? _qrData;
  Map<String, dynamic>? _lastTransaction;

  bool _isPlateValid = false;
  String? _plateError;
  String _plateStatus = 'query'; // 'query', 'valid', 'invalid'
  Timer? _debounce;

  bool _isLoadingRole = true;
  bool _isDriver = false;
  String? _roleError;

  @override
  void initState() {
    super.initState();
    _loadRole();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _nameController.dispose();
    _surnameController.dispose();
    _phoneController.dispose();
    _numberPlateController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _loadRole() async {
    final role = await _getUserRole();
    if (mounted) {
      setState(() {
        _isLoadingRole = false;
        _isDriver = role == 'Driver';
        // If role is null, the user is likely not registered or not logged in properly.
        _roleError = role ?? 'Unauthenticated/Unknown Role';
      });
    }
  }

  // Get user role (restrict screen)
  Future<String?> _getUserRole() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      final snapshot = await FirebaseDatabase.instance
          .ref('users/${user.uid}/role')
          .get();
      return snapshot.value as String?;
    }
    return null;
  }

  // -----------------------------------------------------------
  // HELPER TO FILL FIELDS FROM BUS DATA
  // -----------------------------------------------------------
  void _fillFromBusData(Map<dynamic, dynamic>? busData) {
    if (busData != null && mounted) {
      // Use null-aware access and robust trimming
      final name = busData['driverName']?.toString().trim() ?? '';
      final surname = busData['driverSurname']?.toString().trim() ?? '';
      final phone = busData['phoneNumber']?.toString().trim() ?? '';

      print('Filling with: Name=$name, Surname=$surname, Phone=$phone');

      setState(() {
        _nameController.text = name;
        _surnameController.text = surname;
        _phoneController.text = phone;
      });
    }
  }

  // -----------------------------------------------------------
  // PLATE VALIDATION – 30-DAY CHECK REMOVED
  // -----------------------------------------------------------
  Future<void> _validatePlate(String plate) async {
    print('Starting validation for plate: $plate');
    if (plate.trim().isEmpty) {
      if (mounted) {
        setState(() {
          _isPlateValid = false;
          _plateError = null;
          _plateStatus = 'query';
        });
      }
      return;
    }

    final normalizedPlate = plate.toUpperCase().trim();

    // Format validation: Three uppercase letters followed by one or more digits
    final formatRegex = RegExp(r'^[A-Z]{3}\d+$');
    if (!formatRegex.hasMatch(normalizedPlate)) {
      print('Format invalid for: $normalizedPlate');
      if (mounted) {
        setState(() {
          _isPlateValid = false;
          _plateError = 'Invalid format. Must be three letters followed by numbers (e.g., ABC1234)';
          _plateStatus = 'invalid';
        });
      }
      return;
    }

    print('Format valid, querying DB for: $normalizedPlate');

    try {
      // Query transactions by child (numberPlate)
      final txnQuery = FirebaseDatabase.instance
          .ref('transactions')
          .orderByChild('numberPlate')
          .equalTo(normalizedPlate);
      // Query buses by key (numberPlate is the key in /buses)
      final busQuery = FirebaseDatabase.instance
          .ref('buses')
          .orderByKey()
          .equalTo(normalizedPlate);

      final [txnSnapshot, busSnapshot] = await Future.wait([txnQuery.get(), busQuery.get()]);

      print('Bus exists: ${busSnapshot.exists}');
      print('Txn exists: ${txnSnapshot.exists}');

      // --- FIX: Extract the actual bus data map ---
      Map<dynamic, dynamic>? actualBusData;
      if (busSnapshot.exists) {
        final busMap = busSnapshot.value as Map<dynamic, dynamic>?;
        // The result is { "PQR007": { details... } }, so we extract the value using the plate key.
        if (busMap != null && busMap.containsKey(normalizedPlate)) {
          actualBusData = busMap[normalizedPlate] as Map<dynamic, dynamic>?;
          print('Actual Bus data extracted: $actualBusData');
          _fillFromBusData(actualBusData);
        }
      }
      // ---------------------------------------------

      // Registered if in buses OR has previous transactions
      bool exists = actualBusData != null || txnSnapshot.exists;
      bool valid = false;
      String? error;

      if (!exists) {
        error = 'Number plate not registered';
        valid = false;
      } else {
        // Plate exists, so it is VALID for payment, regardless of when the last payment was.
        valid = true;
        error = null;
      }

      print('Validation result - Valid: $valid, Error: $error');

      if (mounted) {
        setState(() {
          _isPlateValid = valid;
          _plateError = error;
          _plateStatus = valid ? 'valid' : 'invalid';
        });
      }
    } catch (e) {
      print('Query error: $e');
      if (mounted) {
        setState(() {
          _plateError = 'Query failed: $e';
          _plateStatus = 'invalid';
        });
      }
    }
  }

  // -----------------------------------------------------------
  // MAIN PAYMENT FUNCTION – 30-DAY CHECK REMOVED
  // -----------------------------------------------------------
  Future<void> _initiatePayment() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      setState(() => _status = 'Please log in to submit payment.');
      return;
    }

    final driverName = _nameController.text.trim();
    final driverSurname = _surnameController.text.trim();
    final phoneNumber = _phoneController.text.trim();
    final numberPlate = _numberPlateController.text.toUpperCase().trim();
    final amountText = _amountController.text.trim();

    if ([driverName, driverSurname, phoneNumber, numberPlate, amountText]
        .any((text) => text.isEmpty)) {
      setState(() => _status = 'Please fill all fields.');
      return;
    }

    final double amount = double.tryParse(amountText) ?? 0.0;
    if (amount <= 0) {
      setState(() => _status = 'Please enter a valid amount.');
      return;
    }

    // Use the real-time validation result or re-check
    if (!_isPlateValid && _plateError != null) {
      setState(() => _status = _plateError!);
      return;
    }

    print('Starting payment for plate: $numberPlate');

    // Double-check existence for safety
    try {
      final txnQuery = FirebaseDatabase.instance
          .ref('transactions')
          .orderByChild('numberPlate')
          .equalTo(numberPlate);
      final busQuery = FirebaseDatabase.instance
          .ref('buses')
          .orderByKey()
          .equalTo(numberPlate);
      final [txnSnapshot, busSnapshot] = await Future.wait([txnQuery.get(), busQuery.get()]);

      Map<dynamic, dynamic>? actualBusData;
      if (busSnapshot.exists) {
        final busMap = busSnapshot.value as Map<dynamic, dynamic>?;
        if (busMap != null && busMap.containsKey(numberPlate)) {
          actualBusData = busMap[numberPlate] as Map<dynamic, dynamic>?;
        }
      }

      bool exists = actualBusData != null || txnSnapshot.exists;
      if (!exists) {
        setState(() => _status = 'Number plate "$numberPlate" not found. Please register the vehicle first.');
        return;
      }

      // *** 30-DAY CHECK LOGIC REMOVED HERE ***

      print('All checks passed, proceeding to simulation');
    } catch (e) {
      print('Double-check error: $e');
      setState(() => _status = 'Double-check failed: $e');
      return;
    }

    _showProcessingDialog();

    await Future.delayed(const Duration(seconds: 4));

    if (mounted) Navigator.of(context).pop(); // close processing dialog

    try {
      final isSuccessful = Random().nextDouble() > 0.1;
      final transactionStatus = isSuccessful ? 'Completed' : 'Failed';

      // Build transaction object
      final txnData = {
        'sessionId': 'flutter_${DateTime.now().millisecondsSinceEpoch}',
        'driverName': driverName,
        'driverSurname': driverSurname,
        'phoneNumber': phoneNumber,
        'numberPlate': numberPlate,
        'amount': amount,
        'provider': 'Airtel Money',
        'timestamp': ServerValue.timestamp,
        'status': transactionStatus,
        'userId': user.uid,
      };

      print('Saving txn data: $txnData');

      // Push into Firebase & get auto key
      final ref = FirebaseDatabase.instance.ref('transactions').push();

      // Ensure the ID is a String for consistent map typing
      final transactionId = ref.key;
      if (transactionId == null) {
        throw Exception("Failed to generate unique transaction ID.");
      }
      txnData['id'] = transactionId;

      await ref.set(txnData);

      if (mounted) {
        setState(() {
          _lastTransaction = Map<String, dynamic>.from(txnData); // Ensure proper typing
          _status = 'Transaction $transactionStatus. ID: $transactionId';

          // QR contains Firebase ID, Plate, Amount
          _qrData = '$transactionId|$numberPlate|${amount.toStringAsFixed(2)}';
        });
      }

      print('Txn saved successfully');

      // Show dialogs
      if (isSuccessful) {
        _showSuccessDialog();
      } else {
        _showErrorSnackbar('Payment simulation failed. Please try again.');
      }
    } catch (e) {
      print('Save error: $e');
      if (mounted) {
        setState(() => _status = 'Error saving to database: $e');
        _showErrorSnackbar(_status);
      }
    }
  }

  // -----------------------------------------------------------
  // UI Helpers
  // -----------------------------------------------------------

  void _showProcessingDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Processing Payment...'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: const [
            CircularProgressIndicator(),
            SizedBox(height: 10),
            Text('Waiting for Mobile Money confirmation.'),
          ],
        ),
      ),
    );
  }

  // ✅ SUCCESS DIALOG – QR FIXED
  void _showSuccessDialog() {
    if (_lastTransaction == null || _qrData == null) {
      _showErrorSnackbar("QR data missing!");
      return;
    }

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Row(
          children: const [
            Icon(Icons.check_circle, color: Colors.green),
            SizedBox(width: 8),
            Text('Payment Successful')
          ],
        ),
        content: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.6,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text("Transaction ID: ${_lastTransaction!['id']}"),
                Text("Bus Plate: ${_lastTransaction!['numberPlate']}"),
                Text(
                    "Amount Paid: ZMW ${_lastTransaction!['amount'].toStringAsFixed(2)}"
                ),
                const SizedBox(height: 15),

                Center(
                  child: SizedBox(
                    width: 180,
                    height: 180,
                    child: QrImageView(
                      data: _qrData!,
                      version: QrVersions.auto,
                      backgroundColor: Colors.white,
                    ),
                  ),
                ),

                const SizedBox(height: 12),
                const Center(child: Text("Scan this code for verification")),
                const SizedBox(height: 6),
                Center(
                  child: Text(
                    "QR Data: $_qrData",
                    style: const TextStyle(fontSize: 10, color: Colors.grey),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("Close"),
          ),
        ],
      ),
    );
  }

  void _showErrorSnackbar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.red[700],
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // -----------------------------------------------------------
  // UI BUILD
  // -----------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    if (_isLoadingRole) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (!_isDriver) {
      return Scaffold(
        appBar: AppBar(title: const Text("Access Denied")),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(20.0),
            child: Text(
              _roleError == null || _roleError == 'Unauthenticated/Unknown Role'
                  ? 'Access denied. You must be logged in as a Driver to use this payment screen.'
                  : 'Your current role ($_roleError) does not have permission to access this page.',
              style: const TextStyle(
                  fontSize: 17, color: Colors.redAccent),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text("Kulima Tower Levy Payment",
            style: TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Card(
          elevation: 8,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(15)),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                const Text(
                  "Bus Levy Submission",
                  style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: Colors.teal),
                ),
                const Divider(height: 30),

                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _nameController,
                        decoration: const InputDecoration(
                            labelText: "Driver Name",
                            prefixIcon: Icon(Icons.person)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _surnameController,
                        decoration: const InputDecoration(
                            labelText: "Surname",
                            prefixIcon: Icon(Icons.person_outline)),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 15),

                TextField(
                  controller: _phoneController,
                  decoration: const InputDecoration(
                      labelText: "Mobile Money Number",
                      prefixIcon: Icon(Icons.phone)),
                  keyboardType: TextInputType.phone,
                ),

                const SizedBox(height: 15),

                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _numberPlateController,
                        onChanged: (value) {
                          print('Plate changed: $value');
                          _debounce?.cancel();
                          _debounce = Timer(const Duration(milliseconds: 500), () {
                            print('Debounce fired for: $value');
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
                      onPressed: () {
                        print('Manual query button pressed for: ${_numberPlateController.text}');
                        _validatePlate(_numberPlateController.text);
                      },
                      tooltip: 'Query Plate Status',
                    ),
                  ],
                ),

                const SizedBox(height: 15),

                TextField(
                  controller: _amountController,
                  decoration: const InputDecoration(
                      labelText: "Levy Amount (ZMW)",
                      prefixIcon: Icon(Icons.money)),
                  keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
                ),

                const SizedBox(height: 30),

                ElevatedButton.icon(
                  onPressed: (_isPlateValid || _numberPlateController.text.trim().isEmpty)
                      ? _initiatePayment
                      : null, // Disable if plate invalid
                  icon: const Icon(Icons.send, color: Colors.white),
                  label: const Text(
                    "Pay Levy ",
                    style: TextStyle(fontSize: 18, color: Colors.white),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    minimumSize: const Size(double.infinity, 50),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),

                const SizedBox(height: 20),

                Text(
                  _status,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: _status.contains("Completed")
                          ? Colors.green[800]
                          : Colors.red[800]),
                ),

                if (_lastTransaction != null)
                  _buildTransactionSummary(_lastTransaction!),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTransactionSummary(Map<String, dynamic> txn) {
    return Container(
      margin: const EdgeInsets.only(top: 20),
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.blue[50],
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          const Text("Last Transaction",
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const Divider(),
          _buildDetailRow("Status:", txn['status']),
          _buildDetailRow("Plate:", txn['numberPlate']),
          _buildDetailRow("Mobile:", txn['phoneNumber']),
          _buildDetailRow("Amount:",
              "ZMW ${txn['amount'].toStringAsFixed(2)}"),
        ],
      ),
    );
  }

  Widget _buildDetailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
          Text(value, style: const TextStyle(fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}