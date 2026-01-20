import 'package:flutter/material.dart';
import 'package:firebase_database/firebase_database.dart';
import 'dart:async';
import 'package:intl/intl.dart';

class DriverTransactionScreen extends StatefulWidget {
  const DriverTransactionScreen({super.key});

  @override
  _DriverTransactionScreenState createState() => _DriverTransactionScreenState();
}

class _DriverTransactionScreenState extends State<DriverTransactionScreen> {
  // Controller for the number plate input field
  final _plateController = TextEditingController();

  // State variables for managing search results and process
  String? _searchedPlate;
  List<Map<String, dynamic>> _transactions = [];
  bool _isSearching = false;
  String? _errorMessage;

  @override
  void dispose() {
    _plateController.dispose();
    super.dispose();
  }

  // Function to initiate the transaction search based on the input plate
  void _searchTransactions() async {
    final plate = _plateController.text.trim().toUpperCase();

    if (plate.isEmpty) {
      setState(() {
        _errorMessage = 'Please enter a number plate to search.';
        _transactions = [];
        _searchedPlate = null;
        _isSearching = false;
      });
      return;
    }

    // Set loading state and clear previous results/errors
    setState(() {
      _isSearching = true;
      _errorMessage = null;
      _searchedPlate = plate;
      _transactions = [];
    });

    try {
      // Query transactions using the number plate from the /transactions node
      final transactionsRef = FirebaseDatabase.instance.ref('transactions');
      final transactionEvent = await transactionsRef
          .orderByChild('numberPlate')
          .equalTo(plate)
          .once();

      if (transactionEvent.snapshot.exists &&
          transactionEvent.snapshot.value != null) {
        final Map<dynamic, dynamic> data =
        transactionEvent.snapshot.value as Map<dynamic, dynamic>;

        final fetchedTransactions = data.entries.map((entry) {
          final transactionMap = Map<String, dynamic>.from(entry.value);
          // Add the Firebase key as the transaction ID
          transactionMap['id'] = entry.key;
          return transactionMap;
        }).toList();

        // Sort by Unix timestamp (integer) descending (newest first)
        fetchedTransactions.sort((a, b) {
          final int timestampA = (a['timestamp'] as int?) ?? 0;
          final int timestampB = (b['timestamp'] as int?) ?? 0;
          return timestampB.compareTo(timestampA);
        });

        setState(() {
          _transactions = fetchedTransactions;
        });
      }
    } catch (e) {
      print('Firebase Error: $e');
      setState(() {
        _errorMessage = 'An error occurred while loading transactions: ${e.toString()}';
      });
    } finally {
      setState(() {
        _isSearching = false;
      });
    }
  }

  // Helper function to build a detail row for the pop-up
  Widget _buildDetailRow(String label, dynamic value, {Color? valueColor}) {
    final String valueText = value?.toString() ?? 'N/A';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$label:', style: TextStyle(fontWeight: FontWeight.w500, color: Colors.grey[700])),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              valueText,
              textAlign: TextAlign.right,
              style: TextStyle(fontWeight: FontWeight.bold, color: valueColor ?? Colors.black87),
            ),
          ),
        ],
      ),
    );
  }

  // New function to display transaction details in an AlertDialog
  void _showTransactionDetailsPopup(Map<String, dynamic> txn) {
    // Determine status color for visual emphasis
    Color statusColor;
    switch ((txn['status'] ?? '').toLowerCase()) {
      case 'completed':
        statusColor = Colors.green[700]!;
        break;
      case 'failed':
        statusColor = Colors.red[700]!;
        break;
      case 'disputed':
        statusColor = Colors.purple[700]!;
        break;
      default:
        statusColor = Colors.orange[700]!;
    }

    // Convert Unix timestamp to human-readable date
    final int unixTimestamp = (txn['timestamp'] as int?) ?? 0;
    final String dateString = unixTimestamp > 0
        ? DateFormat('EEEE, dd MMM yyyy \n HH:mm:ss').format(DateTime.fromMillisecondsSinceEpoch(unixTimestamp))
        : 'Unknown Date';

    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: Text('Transaction Details', style: TextStyle(color: Theme.of(context).primaryColor, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Divider(height: 10, thickness: 2, color: Theme.of(context).colorScheme.secondary),
                const SizedBox(height: 10),

                // Transaction Status (Highlighted)
                _buildDetailRow('Status', txn['status'] ?? 'N/A', valueColor: statusColor),

                // Key Details
                _buildDetailRow('Amount', 'K${(txn['amount'] as num?)?.toStringAsFixed(2) ?? '0.00'}', valueColor: Colors.black),
                _buildDetailRow('Number Plate', txn['numberPlate'] ?? 'N/A'),
                _buildDetailRow('Date & Time', dateString),

                const Divider(height: 25),

                // Secondary Details
                _buildDetailRow('Driver Name', '${txn['driverName'] ?? 'N/A'} ${txn['driverSurname'] ?? ''}'),
                _buildDetailRow('Phone Number', txn['phoneNumber'] ?? 'N/A'),
                _buildDetailRow('Provider', txn['provider'] ?? 'N/A'),
                _buildDetailRow('Session ID', txn['sessionId'] ?? 'N/A'),
                _buildDetailRow('Transaction ID', txn['id'] ?? 'N/A'),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text('Close', style: TextStyle(color: Theme.of(context).primaryColor)),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final cardColor = Theme.of(context).cardColor;
    final primaryColor = Theme.of(context).primaryColor;
    final accentColor = Theme.of(context).colorScheme.secondary;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Driver Payment History Lookup'),
        backgroundColor: primaryColor,
        foregroundColor: Colors.white,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // --- Search Input Area (Enhanced Visually) ---
          Container(
            padding: const EdgeInsets.all(16.0),
            decoration: BoxDecoration(
              color: primaryColor.withOpacity(0.05), // Light background tint
              border: Border(bottom: BorderSide(color: Colors.grey[300]!)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _plateController,
                    decoration: InputDecoration(
                      labelText: 'Enter Number Plate',
                      hintText: 'Search transactions by plate',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none, // Hide default border for filled style
                      ),
                      filled: true,
                      fillColor: Colors.white, // White background for the input
                      contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
                      labelStyle: TextStyle(color: primaryColor),
                    ),
                    textCapitalization: TextCapitalization.characters,
                  ),
                ),
                const SizedBox(width: 10),
                ElevatedButton(
                  onPressed: _isSearching ? null : _searchTransactions,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accentColor,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    elevation: 5,
                  ),
                  child: _isSearching
                      ? const SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                  )
                      : const Text('Search', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          ),

          // --- Results/Error Display Area ---
          if (_errorMessage != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 10.0),
              color: Colors.red.withOpacity(0.1),
              child: Text(
                'Error: $_errorMessage',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.red, fontSize: 14),
              ),
            ),

          if (_searchedPlate != null && !_isSearching)
            Padding(
              padding: const EdgeInsets.only(left: 16.0, right: 16.0, top: 16.0, bottom: 8.0),
              child: Text(
                'Showing ${_transactions.length} transactions for: $_searchedPlate',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: primaryColor,
                ),
              ),
            ),

          Expanded(
            child: _isSearching
                ? Center(child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                CircularProgressIndicator(color: accentColor),
                const SizedBox(height: 10),
                Text('Searching for transactions...', style: TextStyle(color: Colors.grey[600])),
              ],
            ))
                : _searchedPlate != null && _transactions.isEmpty
                ? Center(
              child: Padding(
                padding: const EdgeInsets.all(20.0),
                child: Text(
                  'No levy transactions found for the number plate $_searchedPlate.',
                  style: const TextStyle(fontSize: 16, color: Colors.grey),
                  textAlign: TextAlign.center,
                ),
              ),
            )
                : _transactions.isEmpty && _searchedPlate == null
                ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.history_toggle_off, size: 50, color: Colors.grey[400]),
                  const SizedBox(height: 10),
                  const Text(
                    'Enter a number plate above to view payment history.',
                    style: TextStyle(fontSize: 16, color: Colors.grey),
                  ),
                ],
              ),
            )
                : ListView.builder(
              padding: const EdgeInsets.only(top: 8.0),
              itemCount: _transactions.length,
              itemBuilder: (context, index) {
                final txn = _transactions[index];
                final amount = (txn['amount'] as num?)?.toDouble() ?? 0.0;
                final status = txn['status'] ?? 'Pending';

                // Handle Unix timestamp (integer milliseconds)
                final int unixTimestamp = (txn['timestamp'] as int?) ?? 0;
                final timestamp = unixTimestamp > 0
                    ? DateFormat('dd MMM yyyy').format(DateTime.fromMillisecondsSinceEpoch(unixTimestamp))
                    : 'Unknown Date';

                // Determine icon and color based on status
                IconData statusIcon;
                Color statusColor;
                switch (status.toLowerCase()) {
                  case 'completed':
                    statusIcon = Icons.check_circle;
                    statusColor = Colors.green;
                    break;
                  case 'failed':
                    statusIcon = Icons.cancel;
                    statusColor = Colors.red;
                    break;
                  case 'disputed':
                    statusIcon = Icons.gavel;
                    statusColor = Colors.purple;
                    break;
                  default:
                    statusIcon = Icons.access_time_filled;
                    statusColor = Colors.orange;
                }

                // --- Transaction Card Visual Enhancement ---
                return Card(
                  margin: const EdgeInsets.symmetric(
                      vertical: 6, horizontal: 16),
                  elevation: 3,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  color: cardColor,
                  child: ListTile(
                    onTap: () => _showTransactionDetailsPopup(txn), // NEW: Tap opens details
                    contentPadding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),

                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: statusColor.withOpacity(0.1),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(statusIcon, color: statusColor, size: 28),
                    ),

                    title: Text(
                      'K${amount.toStringAsFixed(2)}',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: primaryColor),
                    ),

                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 4),
                        Text(
                          'Status: $status',
                          style: TextStyle(
                              color: statusColor,
                              fontWeight: FontWeight.w600
                          ),
                        ),
                        Text('Date: $timestamp', style: TextStyle(color: Colors.grey[600])),
                      ],
                    ),

                    trailing: const Icon(Icons.arrow_forward_ios, size: 18, color: Colors.grey),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}