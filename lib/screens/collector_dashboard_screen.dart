import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:geolocator/geolocator.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:path_provider/path_provider.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Assume Firebase is initialized elsewhere
  // final userCredential = await FirebaseAuth.instance.signInAnonymously();
  // final uid = userCredential.user!.uid;

  // // Set role for anonymous user to enable Collector features (including SOS)
  // await FirebaseDatabase.instance.ref('users/$uid').set({
  //   'role': 'Collector',
  //   'lastLogin': DateTime.now().toIso8601String(),
  // });

  runApp(const CollectorDashboardApp());
}

class CollectorDashboardApp extends StatelessWidget {
  const CollectorDashboardApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Collector Dashboard',
      theme: ThemeData(
        primarySwatch: Colors.blue,
        appBarTheme: AppBarTheme(
          color: Colors.blue[700],
          foregroundColor: Colors.white,
        ),
        floatingActionButtonTheme: FloatingActionButtonThemeData(
          backgroundColor: Colors.red[700],
          foregroundColor: Colors.white,
        ),
      ),
      // Temporarily use a wrapper for anonymous sign-in if needed for local testing
      home: const CollectorDashboardScreen(),
    );
  }
}

class PaymentVerificationResult {
  final bool isPaid;
  final String status;
  final double amount;
  final String numberPlate;
  final String provider;
  final DateTime? paymentDate;

  PaymentVerificationResult({
    required this.isPaid,
    required this.status,
    required this.amount,
    required this.numberPlate,
    required this.provider,
    this.paymentDate,
  });

  static PaymentVerificationResult notFound(String plate) {
    return PaymentVerificationResult(
      isPaid: false,
      status: 'NOT FOUND',
      amount: 0.0,
      numberPlate: plate,
      provider: 'N/A',
    );
  }
}

class QrScannerScreen extends StatefulWidget {
  const QrScannerScreen({super.key});

  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen> {
  late final MobileScannerController _controller;
  bool _isProcessing = false;

  @override
  void initState() {
    super.initState();
    _controller = MobileScannerController(
      detectionSpeed: DetectionSpeed.normal,
      returnImage: false,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan Plate QR Code'),
        backgroundColor: Colors.blue[700],
        foregroundColor: Colors.white,
      ),
      body: Stack(
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: (capture) async {
              if (_isProcessing || !mounted) return;

              final List<Barcode> barcodes = capture.barcodes;
              if (barcodes.isNotEmpty && barcodes.first.rawValue != null) {
                final plate = barcodes.first.rawValue!;

                // 1. Stop processing new scans immediately
                _isProcessing = true;

                // 2. Stop the camera feed (this pauses the scanning)
                await _controller.stop();

                // 3. Provide visual feedback on the scanner screen before popping
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Scanned Data: $plate. Navigating to verification...'),
                    duration: const Duration(seconds: 2),
                    backgroundColor: Colors.green,
                  ),
                );
                await Future.delayed(const Duration(milliseconds: 1500));
                if (Navigator.canPop(context) && mounted) {
                  Navigator.pop(context, plate);
                }
              }
            },
          ),
          Center(
            child: Container(
              width: 250,
              height: 250,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.red, width: 4),
                borderRadius: BorderRadius.circular(20),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class CollectorDashboardScreen extends StatefulWidget {
  const CollectorDashboardScreen({super.key});

  @override
  State<CollectorDashboardScreen> createState() =>
      _CollectorDashboardScreenState();
}

class _CollectorDashboardScreenState extends State<CollectorDashboardScreen>
    with SingleTickerProviderStateMixin {
  final DatabaseReference _dbRef = FirebaseDatabase.instance.ref(
      'transactions');
  final DatabaseReference _dbUserRef = FirebaseDatabase.instance.ref();
  late Stream<DatabaseEvent> _transactionStream;

  StreamSubscription<User?>? _authSubscription;
  StreamSubscription<Position>? _positionSubscription;

  PaymentVerificationResult? _lastScanResult;

  Map<String, bool> _checklistStatus = {
    'device_checked_ok': false,
    'gps_operational': false,
    'battery_level_ok': false,
    'network_test_ok': false,
  };

  bool _isOnline = false;
  bool _isLoadingStatus = true;


  final AudioRecorder _audioRecorder = AudioRecorder();

  // State for transaction dispute recording (mic button in the list item)
  bool _isRecording = false;
  String? _currentRecordingPath;

  // New state variables for dedicated non-payment report recording
  bool _isReportRecording = false;
  String? _currentReportRecordingPath;


  @override
  void initState() {
    super.initState();
    _initializeScreen();
    _fetchCurrentStatus();
    _transactionStream = _dbRef.onValue;
    _authSubscription = FirebaseAuth.instance.authStateChanges().listen((user) {
      if (user != null) {
        _startLocationTracking(user.uid);
      } else {
        _stopLocationTracking();
      }
    });
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    _stopLocationTracking();
    _audioRecorder.dispose();
    super.dispose();
  }

  void _initializeScreen() {
    _requestPermissions();
  }

  Future<void> _requestPermissions() async {
    await Geolocator.requestPermission();
    await Permission.microphone.request();
  }

  Future<void> _fetchCurrentStatus() async {
    final userId = FirebaseAuth.instance.currentUser?.uid;
    if (userId == null) {
      setState(() => _isLoadingStatus = false);
      return;
    }

    try {
      final snapshot = await _dbUserRef.child(
          'collectors/$userId/location/status').get();
      final status = snapshot.value as String? ?? 'offline';
      setState(() {
        _isOnline = status == 'online';
        _isLoadingStatus = false;
      });
      print('Fetched status: $_isOnline');
    } catch (e) {
      print('Error fetching status: $e');
      setState(() => _isLoadingStatus = false);
    }
  }

  Future<void> _toggleOnlineStatus() async {
    final userId = FirebaseAuth.instance.currentUser?.uid;
    if (userId == null) return;

    setState(() => _isOnline = !_isOnline);

    try {
      await _dbUserRef.child('collectors/$userId/location').update({
        'status': _isOnline ? 'online' : 'offline',
        'last_check': ServerValue.timestamp,
      });
      print('Status toggled to: ${_isOnline ? "online" : "offline"}');

      if (_isOnline) {
        _startLocationTracking(userId);
      } else {
        _stopLocationTracking();
      }

      // KEEP: Online/Offline status update notification
      _showSnackbar(
        'Status updated: ${_isOnline ? "Online" : "Offline"}',
        isError: false,
      );
    } catch (e) {
      print('Error toggling status: $e');
      setState(() => _isOnline = !_isOnline);
      // KEEP: Online/Offline status update notification
      _showSnackbar('Failed to update status: $e', isError: true);
    }
  }

  Future<void> _startQrScan() async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const QrScannerScreen()),
    );
    if (result is String && result.isNotEmpty) {
      String plateToVerify = result;
      if (result.contains('|')) {
        final parts = result.split('|');
        if (parts.length >= 2) {
          plateToVerify = parts[1].toUpperCase().trim();
          // _showSnackbar('QR parsed. Verifying plate: $plateToVerify', isError: false); // REMOVED
        } else {
          // _showSnackbar('QR data format error. Verifying raw scan data.', isError: true); // REMOVED
          plateToVerify = result;
        }
      } else {
        // _showSnackbar('Verifying simple plate: $plateToVerify', isError: false); // REMOVED
      }
      final verification = await _verifyPaymentByPlate(plateToVerify);
      setState(() {
        _lastScanResult = verification;
      });
    } else if (result != null) {
      // _showSnackbar('QR Scan cancelled or failed to read.', isError: true); // REMOVED
    }
  }

  Future<PaymentVerificationResult> _verifyPaymentByPlate(String plate) async {
    final sanitized =
    plate.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

    final snap = await FirebaseDatabase.instance
        .ref("transactions")
        .orderByChild("numberPlate")
        .equalTo(sanitized)
        .get();
    if (!snap.exists) {
      return PaymentVerificationResult.notFound(sanitized);
    }
    Map all = snap.value as Map;
    final latest = all.values
        .map<Map>((e) => Map<String, dynamic>.from(e))
        .toList()
      ..sort((a, b) =>
          ((b['timestamp'] ?? 0) as int)
              .compareTo((a['timestamp'] ?? 0) as int));
    final data = latest.first;
    final status = (data['status'] ?? 'Unknown').toString();
    final amount =
    (data['amount'] is num) ? (data['amount'] as num).toDouble() : 0.0;
    final provider = data['provider']?.toString() ?? 'Unknown';

    DateTime? paymentDate;
    if (data['timestamp'] != null) {
      paymentDate = DateTime.fromMillisecondsSinceEpoch(data['timestamp']);
    }

    final paid = status.toLowerCase() == "completed";

    return PaymentVerificationResult(
      isPaid: paid,
      status: status,
      amount: amount,
      numberPlate: sanitized,
      provider: provider,
      paymentDate: paymentDate,
    );
  }

  void _showPlateSearchDialog() {
    final plateController = TextEditingController();

    showDialog<PaymentVerificationResult>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text(
            'Manual Plate Verification',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: plateController,
                autofocus: true,
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[A-Z0-9]')),
                  LengthLimitingTextInputFormatter(10),
                ],
                decoration: const InputDecoration(
                  labelText: 'Plate Number (e.g. ABC123)',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.directions_car),
                ),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () async {
                    final plate = plateController.text.trim();
                    if (plate.isEmpty) return;

                    final result = await _verifyPaymentByPlate(plate);

                    // Close dialog and return the result safely
                    if (dialogContext.mounted) {
                      Navigator.pop(dialogContext, result);
                    }
                  },
                  icon: const Icon(Icons.verified),
                  label: const Text('VERIFY & CLOSE'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green[700],
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
          ],
        );
      },
    ).then((result) {
      // This runs ONLY after the dialog is fully dismissed → completely safe
      if (result is PaymentVerificationResult) {
        setState(() {
          _lastScanResult = result;
        });
      }
      plateController.dispose(); // Always dispose here
    });
  }

  Widget _buildVerificationResultCard(PaymentVerificationResult r) {
    final color = r.isPaid ? Colors.green[700] : Colors.red[700];
    final icon = r.isPaid ? Icons.check_circle : Icons.cancel;
    return Card(
      color: color!.withOpacity(0.1),
      shape: RoundedRectangleBorder(
        side: BorderSide(color: color, width: 2),
        borderRadius: BorderRadius.circular(10),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.all(12),
        leading: Icon(icon, color: color, size: 36),
        title: Text(
          r.isPaid ? 'PAYMENT VERIFIED' : 'PAYMENT REQUIRED',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: color,
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Divider(height: 10, color: Colors.black26),
            Text('Plate: ${r.numberPlate}',
                style: const TextStyle(fontWeight: FontWeight.bold)),
            Text('Status: ${r.status}'),
            Text('Amount: K${r.amount.toStringAsFixed(2)}'),
            Text('Provider: ${r.provider}'),
            if (r.paymentDate != null)
              Text(
                'Date: ${DateFormat('yyyy-MM-dd HH:mm').format(
                    r.paymentDate!)}',
              ),
          ],
        ),
      ),
    );
  }

  // New method to show transaction details in a dialog
  void _showTransactionDetailsDialog(PaymentVerificationResult result) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Transaction Details',
              style: TextStyle(fontWeight: FontWeight.bold)),
          // FIX: Wrapped content in SingleChildScrollView to prevent overflow on small screens
          content: SingleChildScrollView(
            child: _buildVerificationResultCard(result),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }


  Future<void> _launchSms(String number, String message) async {
    final uri = Uri.parse('sms:$number?body=${Uri.encodeComponent(message)}');
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri);
        print('SMS launched successfully to $number');
      } else {
        print('Cannot launch SMS to $number');
        // _showSnackbar('Unable to launch SMS.', isError: true); // REMOVED
      }
    } catch (e) {
      print('SMS launch error: $e');
      // _showSnackbar('SMS launch failed: $e', isError: true); // REMOVED
    }
  }

  Future<void> _launchPhoneCall(String number) async {
    final uri = Uri.parse('tel:$number');
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri);
        print('Phone call launched to $number');
      } else {
        print('Cannot launch phone call to $number');
        // _showSnackbar('Unable to launch phone app.', isError: true); // REMOVED
      }
    } catch (e) {
      print('Phone call launch error: $e');
      // _showSnackbar('Phone call failed: $e', isError: true); // REMOVED
    }
  }

  Future<void> _activateSOS() async {
    print('SOS button pressed - starting activation...');
    final userId = FirebaseAuth.instance.currentUser?.uid;
    print('Current user ID: $userId');
    if (userId == null) {
      print('SOS failed: User not logged in.');
      // _showSnackbar('SOS failed: User not logged in.', isError: true); // REMOVED
      return;
    }

    final userSnap = await _dbUserRef.child('users/$userId/role').get();
    final role = userSnap.value as String?;
    print('User role: $role');
    if (role != 'Collector') {
      print('SOS failed: Role not Collector. Current: $role');
      // _showSnackbar('SOS failed: Invalid role ($role). Re-login required.', isError: true); // REMOVED
      return;
    }

    Position? currentPosition;
    try {
      print('Checking if location services are enabled...');
      final locationEnabled = await Geolocator.isLocationServiceEnabled();
      if (!locationEnabled) {
        print('Location services disabled - prompting user...');
        await Geolocator.openLocationSettings();
        // _showSnackbar('Please enable GPS and try again.', isError: true); // REMOVED
        return;
      }

      print('Location services enabled. Requesting permission if needed...');
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        print('Location permission denied.');
        // _showSnackbar('Location permission required for SOS. Please enable in settings.', isError: true); // REMOVED
        return;
      }

      print('Attempting to get current location with 10s timeout...');
      currentPosition = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.bestForNavigation,
        timeLimit: const Duration(seconds: 10),
        forceAndroidLocationManager: true,
      ).timeout(
        const Duration(seconds: 15),
        onTimeout: () {
          throw TimeoutException(
              'Location timeout after 15s', const Duration(seconds: 15));
        },
      );
      print('Location obtained: ${currentPosition.latitude}, ${currentPosition
          .longitude}');
    } catch (e) {
      print('Location error: $e');
      // _showSnackbar('Failed to obtain live location for SOS: $e. Please ensure GPS is accurate and try again.', isError: true); // REMOVED
      return;
    }

    final lat = currentPosition.latitude;
    final lng = currentPosition.longitude;
    const emergencyNumber = '999';
    final helpMessage =
        'URGENT HELP NEEDED! Collector $userId is in distress.\n'
        'GPS: $lat, $lng\n'
        'Time: ${DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now())}';

    print('Attempting Firebase updates...');
    try {
      await _dbUserRef.child('collectors/$userId/location').update({
        'status': 'EMERGENCY',
        'last_emergency_time': ServerValue.timestamp,
        'latitude': lat,
        'longitude': lng,
      });
      print('User location updated successfully.');

      await FirebaseDatabase.instance.ref('sos_alerts').push().set({
        'collectorId': userId,
        'location': {'latitude': lat, 'longitude': lng},
        'message': 'Collector emergency activated.',
        'timestamp': ServerValue.timestamp,
      });
      print('SOS alert pushed successfully.');
    } catch (e) {
      print('Firebase update error: $e');
      // _showSnackbar('SOS Firebase update failed: $e', isError: true); // REMOVED
    }

    print('Attempting to launch SMS and call...');
    await Future.wait([
      _launchSms(emergencyNumber, helpMessage),
      _launchPhoneCall(emergencyNumber),
    ]);

    print('SOS activation complete.');
    // _showSnackbar('SOS Activated! Emergency contacts notified. (Live Location: $lat, $lng)', isError: false); // REMOVED
  }

  void _startLocationTracking(String userId) async {
    if (_positionSubscription != null) return;

    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.deniedForever ||
        perm == LocationPermission.denied) {
      // _showSnackbar('Location permission required.', isError: true); // REMOVED
      return;
    }

    const settings = LocationSettings(
      accuracy: LocationAccuracy.bestForNavigation,
      distanceFilter: 5,
    );

    _positionSubscription =
        Geolocator.getPositionStream(locationSettings: settings)
            .listen((pos) {
          FirebaseDatabase.instance.ref('collectors/$userId/location').update({
            'latitude': pos.latitude,
            'longitude': pos.longitude,
            'status': 'online',
            'last_check': ServerValue.timestamp,
            'timestamp': ServerValue.timestamp,
          });

          print('Live location updated: ${pos.latitude}, ${pos.longitude}');
        });

    FirebaseDatabase.instance.ref('collectors/$userId/location').update({
      'status': 'online',
      'last_check': ServerValue.timestamp,
    });

    // KEEP: Online/Offline status update notification
    _showSnackbar('Online - sharing live location', isError: false);
  }


  void _stopLocationTracking() async {
    _positionSubscription?.cancel();
    _positionSubscription = null;

    final userId = FirebaseAuth.instance.currentUser?.uid;
    if (userId == null) return;

    FirebaseDatabase.instance.ref('collectors/$userId/location').update({
      'status': 'offline',
      'last_check': ServerValue.timestamp,
    });

    // KEEP: Online/Offline status update notification
    _showSnackbar('Offline - location stopped', isError: false);
  }


  Future<void> _runDeviceHealthCheck(StateSetter setState) async {
    setState(() => _checklistStatus['battery_level_ok'] = false);

    await Future.delayed(const Duration(milliseconds: 1000));

    final simulatedBattery =
        65 + (DateTime
            .now()
            .millisecondsSinceEpoch % 30);
    final ok = simulatedBattery > 60;
    setState(() => _checklistStatus['battery_level_ok'] = ok);
    if (ok) {
      // _showSnackbar('Device OK. Battery $simulatedBattery%.', isError: false); // REMOVED
    } else {
      // _showSnackbar('Battery too low ($simulatedBattery%).', isError: true); // REMOVED
    }
  }

  Future<void> _testNetworkConnectivity(StateSetter setState) async {
    setState(() => _checklistStatus['network_test_ok'] = false);

    await Future.delayed(const Duration(milliseconds: 1500));

    final ok =
        (DateTime
            .now()
            .millisecondsSinceEpoch % 100) < 85;
    setState(() => _checklistStatus['network_test_ok'] = ok);

    if (ok) {
      // _showSnackbar('Network OK.', isError: false); // REMOVED
    } else {
      // _showSnackbar('Network test failed.', isError: true); // REMOVED
    }
  }

  Future<void> _logCompletedChecklist() async {
    final userId = FirebaseAuth.instance.currentUser?.uid;
    if (userId == null) return;

    await _dbUserRef
        .child('collectors/$userId/safety_compliance_logs')
        .push()
        .set({
      'timestamp': ServerValue.timestamp,
      'status': 'Checklist Completed',
      'checklistDetails': _checklistStatus,
      'collector_notes': 'Device ready.',
    });
    // _showSnackbar('Checklist logged. Ready for shift.', isError: false); // REMOVED
    setState(() {
      _checklistStatus = {
        'device_checked_ok': false,
        'gps_operational': false,
        'battery_level_ok': false,
        'network_test_ok': false,
      };
    });
  }

  void _showSafetyChecklistDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return StatefulBuilder(builder: (context, setStateInDialog) {
          final allPassed = _checklistStatus.values.every((b) => b);

          return AlertDialog(
            title: const Text(
              'Pre-Shift Checklist',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            content: SingleChildScrollView(
              child: Column(
                children: [
                  _buildChecklistItem(
                    Icons.phone_android,
                    'Physical Device Check',
                    'device_checked_ok',
                    Colors.blue,
                        (v) =>
                        setStateInDialog(() =>
                        _checklistStatus['device_checked_ok'] =
                            v ?? false),
                    isInteractive: true,
                  ),
                  _buildChecklistItem(
                    Icons.location_on,
                    'GPS Operational',
                    'gps_operational',
                    Colors.blue,
                        (v) =>
                        setStateInDialog(() =>
                        _checklistStatus['gps_operational'] =
                            v ?? false),
                    isInteractive: true,
                  ),
                  const Divider(),
                  _buildChecklistItem(
                    Icons.battery_charging_full,
                    'Battery > 60%',
                    'battery_level_ok',
                    _checklistStatus['battery_level_ok']!
                        ? Colors.green
                        : Colors.red,
                    null,
                    isInteractive: false,
                    actionButton: ElevatedButton(
                      onPressed: () =>
                          _runDeviceHealthCheck(setStateInDialog),
                      child: const Text('RUN'),
                    ),
                  ),
                  _buildChecklistItem(
                    Icons.signal_cellular_alt,
                    'Network Test',
                    'network_test_ok',
                    _checklistStatus['network_test_ok']!
                        ? Colors.green
                        : Colors.red,
                    null,
                    isInteractive: false,
                    actionButton: ElevatedButton(
                      onPressed: () =>
                          _testNetworkConnectivity(setStateInDialog),
                      child: const Text('TEST'),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: allPassed
                    ? () {
                  Navigator.pop(context);
                  _logCompletedChecklist();
                }
                    : null,
                child: const Text('Finish'),
              ),
            ],
          );
        });
      },
    );
  }

  Widget _buildChecklistItem(IconData icon,
      String text,
      String statusKey,
      Color color,
      ValueChanged<bool?>? onChanged, {
        required bool isInteractive,
        Widget? actionButton,
      }) {
    final status = _checklistStatus[statusKey]!;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                decoration: status
                    ? TextDecoration.lineThrough
                    : TextDecoration.none,
              ),
            ),
          ),
          if (isInteractive)
            Checkbox(
              value: status,
              onChanged: onChanged,
            ),
          if (actionButton != null) actionButton,
        ],
      ),
    );
  }

  Future<void> _generateReport() async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
      const AlertDialog(
        content: Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: 20),
            Text("Generating report..."),
          ],
        ),
      ),
    );

    await Future.delayed(const Duration(milliseconds: 500));

    final snapshot = await _dbRef.get();
    Navigator.pop(context);
    if (!snapshot.exists) {
      // _showSnackbar('No data found.', isError: true); // REMOVED
      return;
    }
    final data = Map<String, dynamic>.from(snapshot.value as Map);
    int total = 0;
    double revenue = 0;
    int completed = 0;
    int pending = 0;
    data.forEach((key, value) {
      final txn = value as Map;
      total++;
      final amount =
          (txn['amount'] as num?)?.toDouble() ?? 0;
      revenue += amount;

      final status =
          (txn['status'] as String?)?.toLowerCase() ??
              'pending';
      if (status == 'completed') {
        completed++;
      } else {
        pending++;
      }
    });
    final report = '--- Revenue Summary ---\n\n'
        'Total Transactions: $total\n'
        'Total Revenue: K${revenue.toStringAsFixed(2)}\n'
        'Completed: $completed\n'
        'Pending: $pending\n\n'
        'Generated: ${DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now())}';
    showDialog(
      context: context,
      builder: (_) =>
          AlertDialog(
            title: const Text('Daily Report'),
            content: Text(report),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
              ),
            ],
          ),
    );
  }

  void _showSnackbar(String message, {required bool isError}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Colors.red : Colors.blue,
      ),
    );
  }

  Future<void> _recordDispute(String transactionId) async {
    final userId = FirebaseAuth.instance.currentUser?.uid;
    if (userId == null) {
      // _showSnackbar('User not logged in.', isError: true); // REMOVED
      return;
    }

    final micStatus = await Permission.microphone.status;
    if (!micStatus.isGranted) {
      final request = await Permission.microphone.request();
      if (!request.isGranted) {
        // _showSnackbar('Microphone permission required for recording.', isError: true); // REMOVED
        return;
      }
    }

    if (_isRecording) {
      await _stopRecordingAndUpload(transactionId);
      setState(() => _isRecording = false);
    } else {
      try {
        final tempDir = await getTemporaryDirectory();
        _currentRecordingPath = '${tempDir.path}/dispute_${DateTime
            .now()
            .millisecondsSinceEpoch}.m4a';
        await _audioRecorder.start(const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 128000,
        ), path: _currentRecordingPath!);
        setState(() => _isRecording = true);
        // _showSnackbar('Recording... Tap to stop (max 30s).', isError: false); // REMOVED

        Timer(const Duration(seconds: 30), () async {
          if (_isRecording) {
            await _stopRecordingAndUpload(transactionId);
            setState(() => _isRecording = false);
          }
        });
      } catch (e) {
        print('Recording start error: $e');
        // _showSnackbar('Failed to start recording: $e', isError: true); // REMOVED
      }
    }
  }

  Future<void> _stopRecordingAndUpload(String transactionId) async {
    try {
      final recordedPath = await _audioRecorder.stop();
      if (recordedPath == null) {
        // _showSnackbar('No audio recorded.', isError: true); // REMOVED
        return;
      }

      final file = File(recordedPath);
      if (!await file.exists()) {
        // _showSnackbar('Recorded file not found.', isError: true); // REMOVED
        return;
      }

      final audioBytes = await file.readAsBytes();

      final userId = FirebaseAuth.instance.currentUser?.uid;
      if (userId == null) return;

      final storageRef = FirebaseStorage.instance
          .ref()
          .child('disputes/${transactionId}_${DateTime
          .now()
          .millisecondsSinceEpoch}.m4a');
      final uploadTask = await storageRef.putData(audioBytes);
      final downloadUrl = await uploadTask.ref.getDownloadURL();

      await _dbRef.child(transactionId).child('disputes').push().set({
        'url': downloadUrl,
        'timestamp': ServerValue.timestamp,
        'collectorId': userId,
        'duration': 30,
      });

      // Update the transaction status to disputed if it's not completed
      await _dbRef.child(transactionId).update({
        'status': 'disputed',
        'lastDisputeTime': ServerValue.timestamp,
      });

      await file.delete();

      // _showSnackbar('Dispute recorded and uploaded successfully.', isError: false); // REMOVED
      print('Dispute uploaded: $downloadUrl');
    } catch (e) {
      print('Recording stop/upload error: $e');
      // _showSnackbar('Failed to save dispute: $e', isError: true); // REMOVED
    }
  }

  // --- NEW UNPAID REPORT FUNCTIONALITY ---

  Future<void> _recordAudioForReport(StateSetter setStateInDialog) async {
    final userId = FirebaseAuth.instance.currentUser?.uid;
    if (userId == null) {
      // _showSnackbar('User not logged in.', isError: true); // REMOVED
      return;
    }

    final micStatus = await Permission.microphone.status;
    if (!micStatus.isGranted) {
      final request = await Permission.microphone.request();
      if (!request.isGranted) {
        // _showSnackbar('Microphone permission required for recording.', isError: true); // REMOVED
        return;
      }
    }

    if (_isReportRecording) {
      await _audioRecorder.stop();
      setStateInDialog(() => _isReportRecording = false);
      // _showSnackbar('Recording stopped. Ready to submit report.', isError: false); // REMOVED
    } else {
      try {
        final tempDir = await getTemporaryDirectory();
        _currentReportRecordingPath = '${tempDir.path}/unpaid_report_${DateTime
            .now()
            .millisecondsSinceEpoch}.m4a';

        await _audioRecorder.start(const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 128000,
        ), path: _currentReportRecordingPath!);

        setStateInDialog(() => _isReportRecording = true);
        // _showSnackbar('Recording Non-Payment Report... Tap to stop (max 60s).', isError: false); // REMOVED

        Timer(const Duration(seconds: 60), () async {
          if (_isReportRecording) {
            await _audioRecorder.stop();
            setStateInDialog(() => _isReportRecording = false);
            // _showSnackbar('Recording auto-stopped after 60 seconds.', isError: false); // REMOVED
          }
        });
      } catch (e) {
        print('Recording start error: $e');
        // _showSnackbar('Failed to start recording: $e', isError: true); // REMOVED
      }
    }
  }

  Future<String?> _uploadReportVoiceNote() async {
    if (_currentReportRecordingPath == null) return null;

    try {
      final file = File(_currentReportRecordingPath!);
      if (!await file.exists()) {
        // This case can happen if recording was started but stopped/cancelled without data
        return null;
      }

      final audioBytes = await file.readAsBytes();
      final userId = FirebaseAuth.instance.currentUser?.uid;
      if (userId == null) return null;

      final storageRef = FirebaseStorage.instance
          .ref()
          .child('unpaid_reports/${userId}_${DateTime
          .now()
          .millisecondsSinceEpoch}.m4a');

      final uploadTask = await storageRef.putData(audioBytes);
      final downloadUrl = await uploadTask.ref.getDownloadURL();

      // Clean up local file
      await file.delete();
      _currentReportRecordingPath = null;

      return downloadUrl;
    } catch (e) {
      print('Report upload error: $e');
      // _showSnackbar('Failed to upload voice note: $e', isError: true); // REMOVED
      return null;
    }
  }

  Future<void> _submitUnpaidReport(String plate) async {
    if (plate.isEmpty) {
      // _showSnackbar('Plate number is required.', isError: true); // REMOVED, but error is handled by button being disabled
      return;
    }

    final userId = FirebaseAuth.instance.currentUser?.uid;
    if (userId == null) {
      // _showSnackbar('User not logged in.', isError: true); // REMOVED
      return;
    }

    // Safety check: ensure recording is stopped before attempting submission logic
    if (_isReportRecording) {
      _showSnackbar('Please stop the recording before submitting the report.',
          isError: true); // KEEP: This is a critical error to prevent data loss
      return;
    }

    String? downloadUrl;

    if (_currentReportRecordingPath != null) {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) =>
        const AlertDialog(
          content: Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 20),
              Text("Uploading voice note..."),
            ],
          ),
        ),
      );

      downloadUrl = await _uploadReportVoiceNote();
      Navigator.pop(context); // Dismiss loading dialog

      if (downloadUrl == null && _currentReportRecordingPath != null) {
        // _showSnackbar('Failed to upload report voice note.', isError: true); // REMOVED
        return;
      }
    }

    // Get current location (Optional, but good for context)
    Position? pos;
    try {
      pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.low,
        timeLimit: const Duration(seconds: 5),
      ).timeout(const Duration(seconds: 7));
    } catch (e) {
      print('Could not get current location for report: $e');
    }

    try {
      await FirebaseDatabase.instance.ref('unpaid_reports').push().set({
        'plate': plate.toUpperCase().trim(),
        'collectorId': userId,
        'voiceNoteUrl': downloadUrl,
        // Can be null if no recording was made/uploaded
        'timestamp': ServerValue.timestamp,
        'status': 'submitted',
        if (pos != null) 'location': {
          'latitude': pos.latitude,
          'longitude': pos.longitude
        },
      });

      // _showSnackbar('Non-Payment Report submitted for $plate.', isError: false); // REMOVED
    } catch (e) {
      // _showSnackbar('Failed to save report to database: $e', isError: true); // REMOVED
    }
  }

  void _showUnpaidReportDialog() {
    final plateController = TextEditingController();

    // Clear previous report state
    _currentReportRecordingPath = null;
    setState(() => _isReportRecording = false); // Update main state

    // Define a variable to hold the reference to the specific listener closure.
    late VoidCallback plateListener;

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setStateInDialog) {
            // Initialize the listener only once.
            if (!plateController.hasListeners) {
              // Define the listener closure, capturing setStateInDialog
              plateListener = () => setStateInDialog(() {});
              plateController.addListener(plateListener);
            }

            final recordingAction = () async {
              await _recordAudioForReport(setStateInDialog);
              // Update main widget's state to reflect recording status in BottomAppBar
              setState(() {});
            };

            final submitAction = () {
              final plate = plateController.text.trim();

              if (plate.isNotEmpty) {
                // Remove caret before closing dialog (prevents the 'attached' crash)
                FocusScope.of(context).unfocus();

                // Close dialog safely in next frame
                WidgetsBinding.instance.addPostFrameCallback((_) async {
                  Navigator.pop(context); // close input dialog

                  // Submit the report
                  await _submitUnpaidReport(plate);

                  // Show success confirmation
                  _showReportSuccessDialog();
                });
              }
            };


            final cancelAction = () {
              // NO CLEANUP HERE. Cleanup happens in whenComplete.

              // Stop recording and clear path on cancel
              if (_isReportRecording) {
                _audioRecorder.stop().then((_) {
                  setState(() {
                    _isReportRecording = false;
                    _currentReportRecordingPath = null;
                  });
                  Navigator.pop(context);
                });
              } else {
                setState(() {
                  _currentReportRecordingPath = null;
                });
                Navigator.pop(context);
              }
            };


            return AlertDialog(
              title: const Text('New Non-Payment Report'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: plateController,
                      textCapitalization: TextCapitalization.characters,
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[A-Z0-9]')),
                        LengthLimitingTextInputFormatter(8),
                      ],
                      decoration: const InputDecoration(
                        labelText: 'Plate Number (e.g., ABC123)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 20),
                    // ElevatedButton for Voice Note Recording
                    ElevatedButton.icon(
                      onPressed: recordingAction,
                      icon: Icon(
                        _isReportRecording ? Icons.stop : Icons.mic,
                      ),
                      label: Text(
                        _isReportRecording
                            ? 'Stop Recording'
                            : 'Record Voice Note',
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _isReportRecording
                            ? Colors.red
                            : Colors.blueAccent,
                        foregroundColor: Colors.white,
                      ),
                    ),
                    if (_currentReportRecordingPath != null &&
                        !_isReportRecording)
                      const Padding(
                        padding: EdgeInsets.only(top: 10),
                        child: Text('Voice note recorded. Ready to submit.'),
                      ),
                    const SizedBox(height: 10),
                    const Text(
                        'Recording is optional, but helps with investigation.',
                        style: TextStyle(fontSize: 12, color: Colors.grey)),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: cancelAction,
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  // Button enabled only if plate is not empty
                  onPressed: plateController.text
                      .trim()
                      .isEmpty ? null : submitAction,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green,
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('SUBMIT REPORT'),
                ),
              ],
            );
          },
        );
      },
    ).whenComplete(() {
      // Guaranteed to run when the dialog is dismissed for ANY reason.
      // This is the ONLY place we should dispose the controller.
      if (plateController.hasListeners) {
        plateController.removeListener(
            plateListener); // Safely remove the listener
      }
      plateController.dispose(); // Safely dispose the controller once.
    });
  }

  // --- END OF NEW UNPAID REPORT FUNCTIONALITY ---

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Collector Dashboard'),
          backgroundColor: Colors.blue[700],
          foregroundColor: Colors.white,
          bottom: const TabBar(
            labelColor: Colors.white,
            unselectedLabelColor: Colors.black54,
            indicatorColor: Colors.white,
            tabs: [
              Tab(icon: Icon(Icons.hourglass_empty), text: 'Pending'),
              Tab(icon: Icon(Icons.check_circle_outline), text: 'Completed'),
            ],
          ),
          actions: [
            if (!_isLoadingStatus)
              IconButton(
                icon: Icon(
                  _isOnline ? Icons.power_settings_new : Icons
                      .power_settings_new_outlined,
                  color: _isOnline ? Colors.green : Colors.orange,
                ),
                tooltip: _isOnline ? 'Go Offline' : 'Go Online',
                onPressed: _toggleOnlineStatus,
              ),
            IconButton(
              onPressed: _showPlateSearchDialog,
              icon: const Icon(Icons.search),
            )
          ],
        ),
        body: StreamBuilder<DatabaseEvent>(
          stream: _transactionStream,
          builder: (context, snapshot) {
            final Map<String, dynamic> transactions = {};

            if (snapshot.hasData &&
                snapshot.data!.snapshot.value != null) {
              transactions.addAll(
                Map<String, dynamic>.from(
                  snapshot.data!.snapshot.value as Map,
                ),
              );
            }
            // Retaining the original, correct filtering logic
            final pending = transactions.entries
                .where((e) =>
            (e.value['status'] as String?)?.toLowerCase() !=
                'completed')
                .toList();
            final completed = transactions.entries
                .where((e) =>
            (e.value['status'] as String?)?.toLowerCase() ==
                'completed')
                .toList();

            return Column(
              children: [
                if (_lastScanResult != null)
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Stack(
                      children: [
                        _buildVerificationResultCard(_lastScanResult!),
                        Positioned(
                          top: 4,
                          right: 4,
                          child: IconButton(
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            icon: const Icon(
                                Icons.close, color: Colors.black54, size: 20),
                            onPressed: () {
                              setState(() {
                                _lastScanResult = null;
                              });
                            },
                          ),
                        ),
                      ],
                    ),
                  ),

                Expanded(
                  child: TabBarView(
                    children: [
                      _buildTransactionList(pending, 'pending'),
                      _buildTransactionList(completed, 'completed'),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
        // 1. SOS button floating to the left, no "depression" in the bar
        floatingActionButtonLocation: FloatingActionButtonLocation
            .miniStartFloat,
        floatingActionButton: FloatingActionButton(
          backgroundColor: Colors.red[700],
          onPressed: _activateSOS,
          child: const Icon(Icons.sos_outlined, size: 30),
        ),
        bottomNavigationBar: _buildBottomAppBar(),
      ),
    );
  }

  Widget _buildBottomAppBar() {
    return BottomAppBar(
      color: Colors.blue[700],
      // No shape/notch margin for floating FAB
      child: Row(
        // 2. Space out the buttons nicely
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _buildBottomAppBarItem(
            icon: Icons.qr_code_scanner,
            label: 'Verify',
            onPressed: _startQrScan,
          ),
          _buildBottomAppBarItem(
            icon: Icons.checklist,
            label: 'Checklist',
            onPressed: _showSafetyChecklistDialog,
          ),
          _buildBottomAppBarItem(
            icon: Icons.analytics_outlined,
            label: 'Report',
            onPressed: _generateReport,
          ),
          // Unpaid Report Button
          _buildBottomAppBarItem(
            icon: Icons.flag,
            label: 'Unpaid',
            onPressed: _showUnpaidReportDialog,
          ),
        ],
      ),
    );
  }

  Widget _buildBottomAppBarItem({
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
  }) {
    // Ensuring the label and icon fit well
    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: Colors.white, size: 24),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTransactionList(List<MapEntry<String, dynamic>> transactions,
      String status,) {
    if (transactions.isEmpty) {
      return Center(child: Text('No $status transactions.'));
    }
    return ListView.builder(
      itemCount: transactions.length,
      itemBuilder: (context, i) {
        final entry = transactions[i];
        final txn = entry.value;
        final transactionId = entry.key;
        final plate = txn['numberPlate'] ?? 'N/A';
        final amount =
            (txn['amount'] as num?)?.toDouble() ?? 0;
        final statusText =
            (txn['status'] as String?)?.toLowerCase() ??
                'pending';
        final isCompleted = statusText == 'completed';
        final isDisputed = statusText == 'disputed';
        final isPending = !isCompleted &&
            !isDisputed; // Effectively 'pending' or 'unknown'

        // Determine trailing widget based on status
        Widget trailingWidget;

        if (isCompleted) {
          // Completed transactions only need a simple view/icon
          trailingWidget = const Icon(Icons.done_all, color: Colors.green);
        } else if (isPending) {
          // Pending or unknown transactions need action buttons
          trailingWidget = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 1. Mark as Completed Button
              IconButton(
                icon: const Icon(Icons.check, color: Colors.green),
                tooltip: 'Mark as Paid',
                onPressed: () async {
                  await FirebaseDatabase.instance.ref(
                      'transactions/$transactionId').update({
                    'status': 'completed',
                    'completedAt': ServerValue.timestamp,
                  });
                  // _showSnackbar('Transaction marked as completed.', isError: false); // REMOVED
                },
              ),
              // 2. Dispute Recording (Microphone) - Kept the old logic here
              IconButton(
                icon: Icon(
                  Icons.mic,
                  color: _isRecording && transactionId == _currentRecordingPath
                      ?.split('_')
                      .last
                      .split('.')
                      .first
                      ? Colors.red
                      : Colors.blueAccent,
                ),
                tooltip: _isRecording ? 'Stop Recording' : 'Record Dispute',
                onPressed: () => _recordDispute(transactionId),
              ),
            ],
          );
        } else if (isDisputed) {
          // Disputed transactions just show the record/report status
          trailingWidget =
          const Icon(Icons.campaign_rounded, color: Colors.purple);
        }
        else {
          trailingWidget = const SizedBox.shrink();
        }

        // Determine the onTap action
        final onTapAction = isCompleted
            ? () {
          final paymentDate = txn['timestamp'] != null
              ? DateTime.fromMillisecondsSinceEpoch(txn['timestamp'])
              : null;

          final result = PaymentVerificationResult(
            isPaid: true,
            status: statusText.toUpperCase(),
            amount: amount,
            numberPlate: plate,
            provider: txn['provider'] ?? 'N/A',
            paymentDate: paymentDate,
          );

          _showTransactionDetailsDialog(result);
        }
            : null; // Only completed transactions are tappable for details

        return Card(
          margin: const EdgeInsets.all(8),
          child: ListTile(
            onTap: onTapAction,
            // Added onTap handler
            leading: Icon(
              isCompleted
                  ? Icons.check_circle
                  : isDisputed
                  ? Icons.campaign_rounded
                  : Icons.warning_amber_rounded,
              color: isCompleted
                  ? Colors.green
                  : isDisputed
                  ? Colors.purple
                  : Colors.orange,
            ),
            title: Text('Plate: $plate'),
            subtitle: Text(
              'Amount: K${amount.toStringAsFixed(2)} | Status: $statusText',
            ),
            trailing: trailingWidget,
          ),
        );
      },
    );
  }

  void _showReportSuccessDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return AlertDialog(
          title: const Text(
            "Success",
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          content: const Text(
            "Your non-payment report has been successfully submitted.",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Close"),
            ),
          ],
        );
      },
    );
  }
}