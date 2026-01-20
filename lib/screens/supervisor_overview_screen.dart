// supervisor_overview_screen.dart
import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'maps_screen.dart'; // Assuming MapsScreen is in a file named maps_screen.dart

class SupervisorOverviewScreen extends StatefulWidget {
  const SupervisorOverviewScreen({super.key});

  @override
  _SupervisorOverviewScreenState createState() =>
      _SupervisorOverviewScreenState();
}

class _SupervisorOverviewScreenState extends State<SupervisorOverviewScreen>
    with SingleTickerProviderStateMixin {
  final DatabaseReference _dbRefTransactions =
  FirebaseDatabase.instance.ref('transactions');
  final DatabaseReference _dbRefCollectors =
  FirebaseDatabase.instance.ref('collectors');
  final DatabaseReference _dbRefSOSAlerts =
  FirebaseDatabase.instance.ref('sos_alerts');

  StreamSubscription<DatabaseEvent>? _transactionsSubscription;
  StreamSubscription<DatabaseEvent>? _collectorsComplianceSubscription;
  StreamSubscription<DatabaseEvent>? _alertsAndCollectorsSubscription;

  double _totalCollections = 0.0;
  int _pendingCount = 0;
  Map<String, double> _dailyCollections = {};
  double _complianceRate = 0.0;
  List<Map<String, dynamic>> _busList = [];

  int _activeSosAlerts = 0;
  int _activeCollectors = 0;

  Map<String, Map<String, dynamic>> _collectorLatestChecklist = {};
  List<String> _collectorIds = [];

  List<Map<String, dynamic>> _sosMarkers = [];
  Map<String, dynamic>? _latestSos;

  late AnimationController _controller;
  late Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 600));
    _fadeAnimation = CurvedAnimation(parent: _controller, curve: Curves.easeIn);
    _controller.forward();
    _attachListeners();
  }

  void _attachListeners() {
    _fetchDashboardData();
    _fetchComplianceRate();
    _fetchAlertsAndCollectorStatus();
  }

  @override
  void dispose() {
    _controller.dispose();
    _transactionsSubscription?.cancel();
    _collectorsComplianceSubscription?.cancel();
    _alertsAndCollectorsSubscription?.cancel();
    super.dispose();
  }

  void _fetchDashboardData() {
    _transactionsSubscription?.cancel();
    _transactionsSubscription = _dbRefTransactions.onValue.listen((event) {
      final data = event.snapshot.value as Map?;
      double total = 0.0;
      int pending = 0;
      final dailyMap = <String, double>{};
      final busMap = <String, Map<String, dynamic>>{};

      if (data != null) {
        data.forEach((key, t) {
          if (t is! Map) return;
          final amount = double.tryParse(t['amount']?.toString() ?? '0') ?? 0.0;
          final status = t['status'] as String?;
          final timestamp = t['timestamp'] as int?;
          final numberPlate = t['numberPlate'] as String?;
          final driverName = t['driverName'] as String? ?? '';
          final driverSurname = t['driverSurname'] as String? ?? '';

          if (status == 'Completed') {
            total += amount;
            if (numberPlate != null) {
              busMap.putIfAbsent(numberPlate,
                      () => {'total': 0.0, 'count': 0, 'driverName': 'N/A'});
              busMap[numberPlate]!['total'] += amount;
              busMap[numberPlate]!['count'] += 1;
              if (driverName.isNotEmpty || driverSurname.isNotEmpty) {
                busMap[numberPlate]!['driverName'] =
                    '$driverName $driverSurname'.trim();
              }
            }
            if (timestamp != null) {
              final day = DateTime.fromMillisecondsSinceEpoch(timestamp)
                  .toIso8601String()
                  .substring(0, 10);
              dailyMap[day] = (dailyMap[day] ?? 0.0) + amount;
            }
          } else if (status?.toLowerCase() == 'pending') {
            pending++;
          }
        });
      }

      final busList = busMap.entries
          .map((e) => {
        'busId': e.key,
        'driverName': e.value['driverName'],
        'totalTransactions': e.value['count'],
        'totalCollected': e.value['total'],
      })
          .toList();

      if (mounted) {
        setState(() {
          _totalCollections = total;
          _pendingCount = pending;
          _dailyCollections = dailyMap;
          _busList = busList;
        });
      }
    });
  }

  void _fetchComplianceRate() {
    _collectorsComplianceSubscription?.cancel();
    _collectorsComplianceSubscription = _dbRefCollectors.onValue.listen((event) {
      final data = event.snapshot.value as Map?;
      if (data == null) {
        if (mounted) setState(() => _complianceRate = 0.0);
        return;
      }

      final now = DateTime.now();
      final thirtyDaysAgo =
          now.subtract(const Duration(days: 30)).millisecondsSinceEpoch;
      final compliantDates = <String>{};
      final latestMap = <String, Map<String, dynamic>>{};

      data.forEach((id, collector) {
        if (collector is Map) {
          final logs = collector['safety_compliance_logs'] as Map?;
          if (logs != null) {
            logs.forEach((_, log) {
              if (log is Map) {
                final ts = log['timestamp'] as int?;
                final checklist = log['checklistDetails'] as Map?;
                final compliant =
                    checklist?.values.every((v) => v == true) ?? false;

                if (ts != null && ts >= thirtyDaysAgo) {
                  if (compliant) {
                    final date = DateTime.fromMillisecondsSinceEpoch(ts)
                        .toIso8601String()
                        .substring(0, 10);
                    compliantDates.add(date);
                  }
                  if (!latestMap.containsKey(id) ||
                      (latestMap[id]!['timestamp'] as int) < ts!) {
                    latestMap[id.toString()] = {
                      'timestamp': ts,
                      'checklistDetails': checklist,
                      'isFullyCompliant': compliant,
                      'status': log['status'] ?? ''
                    };
                  }
                }
              }
            });
          }
        }
      });

      final rate = (compliantDates.length / 30) * 100;

      if (mounted) {
        setState(() {
          _complianceRate = rate.clamp(0.0, 100.0);
          _collectorLatestChecklist = latestMap;
          _collectorIds = latestMap.keys.toList();
        });
      }
    });
  }

  void _fetchAlertsAndCollectorStatus() {
    _alertsAndCollectorsSubscription?.cancel();
    _alertsAndCollectorsSubscription =
        FirebaseDatabase.instance.ref().onValue.listen((event) {
          final data = event.snapshot.value as Map?;

          int activeAlerts = 0;
          final sosList = <Map<String, dynamic>>[];
          Map<String, dynamic>? latest;

          final sosData = data?['sos_alerts'] as Map?;
          if (sosData != null) {
            sosData.forEach((key, alert) {
              if (alert is Map) {
                activeAlerts++;
                final loc = alert['location'] as Map?;
                final lat = loc?['latitude'] is num
                    ? (loc!['latitude'] as num).toDouble()
                    : null;
                final lng = loc?['longitude'] is num
                    ? (loc!['longitude'] as num).toDouble()
                    : null;
                final ts = alert['timestamp'] as int?;

                if (lat != null && lng != null) {
                  final marker = {
                    'id': key,
                    'collectorId': alert['collectorId']?.toString(),
                    'lat': lat,
                    'lng': lng,
                    'message': alert['message']?.toString() ?? '',
                    'timestamp': ts,
                  };
                  sosList.add(marker);
                  if (ts != null && (latest == null || ts > latest?['timestamp']))
                    latest = marker;
                }
              }
            });
          }

          int activeCount = 0;
          final collectors = data?['collectors'] as Map?;
          final fiveMinAgo = DateTime.now().millisecondsSinceEpoch - 300000;

          if (collectors != null) {
            collectors.forEach((_, c) {
              if (c is Map) {
                final loc = c['location'] as Map?;
                final lastCheck = loc?['last_check'] as int?;
                if (lastCheck != null && lastCheck >= fiveMinAgo) activeCount++;
              }
            });
          }

          if (mounted) {
            setState(() {
              _activeSosAlerts = activeAlerts;
              _activeCollectors = activeCount;
              _sosMarkers = sosList;
              _latestSos = latest;
            });
          }
        });
  }

  Future<void> _logout() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Confirm Logout'),
        content: const Text('Are you sure you want to log out?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child:
              const Text('Logout', style: TextStyle(color: Colors.red))),
        ],
      ),
    );

    if (confirm == true) {
      _transactionsSubscription?.cancel();
      _collectorsComplianceSubscription?.cancel();
      _alertsAndCollectorsSubscription?.cancel();
      await FirebaseAuth.instance.signOut();
      if (mounted) {
        Navigator.pushNamedAndRemoveUntil(context, '/login', (route) => false);
      }
    }
  }

  Future<void> _generateReportPdf() async {
    final pdf = pw.Document();

    pw.Widget _buildPdfStat(String title, String value, PdfColor color) {
      return pw.Container(
        padding: const pw.EdgeInsets.all(8),
        width: 150,
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: color.shade(300)),
          borderRadius: pw.BorderRadius.circular(5),
          color: color.shade(50),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(title,
                style: pw.TextStyle(fontSize: 10, color: color.shade(700))),
            pw.SizedBox(height: 5),
            pw.Text(value,
                style: pw.TextStyle(
                    fontSize: 14,
                    fontWeight: pw.FontWeight.bold,
                    color: color.shade(900))),
          ],
        ),
      );
    }

    final tableHeaders = ['Bus ID', 'Driver', 'Transactions', 'Collected (ZMW)'];
    final tableData = _busList
        .map((bus) => [
      bus['busId'],
      bus['driverName'],
      bus['totalTransactions'].toString(),
      (bus['totalCollected'] as double).toStringAsFixed(2),
    ])
        .toList();

    final dailyReport = _dailyCollections.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final dailyList = dailyReport
        .map((e) => '${e.key}: ZMW ${e.value.toStringAsFixed(2)}')
        .toList();

    pdf.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(36),
      build: (pw.Context context) => [
        pw.Center(
            child: pw.Text('Kulima Levy System - Supervisor Report',
                style: pw.TextStyle(
                    fontSize: 22,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.blue800))),
        pw.SizedBox(height: 10),
        pw.Text('Generated: ${DateTime.now().toString().substring(0, 16)}',
            style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey)),
        pw.SizedBox(height: 15),
        pw.Divider(),
        pw.Header(
            level: 1,
            child: pw.Text('Key Performance Indicators',
                style: pw.TextStyle(
                    fontSize: 16,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.teal))),
        pw.Wrap(spacing: 10, runSpacing: 10, children: [
          _buildPdfStat('Total Collections', _totalCollections.toStringAsFixed(2),
              PdfColors.blue),
          _buildPdfStat('Pending', _pendingCount.toString(), PdfColors.orange),
          _buildPdfStat('Compliance', '${_complianceRate.toStringAsFixed(1)}%',
              PdfColors.green),
          _buildPdfStat('Active SOS', _activeSosAlerts.toString(), PdfColors.red),
          _buildPdfStat(
              'Active Collectors', _activeCollectors.toString(), PdfColors.cyan),
        ]),
        pw.SizedBox(height: 25),
        pw.Header(
            level: 1,
            child: pw.Text('Bus Activity Summary',
                style: pw.TextStyle(
                    fontSize: 16,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.teal))),
        pw.SizedBox(height: 10),
        pw.Table.fromTextArray(
          headers: tableHeaders,
          data: tableData,
          headerStyle: pw.TextStyle(
              color: PdfColors.white, fontWeight: pw.FontWeight.bold),
          headerDecoration: const pw.BoxDecoration(color: PdfColors.blue700),
          cellStyle: const pw.TextStyle(color: PdfColors.black),
          border: pw.TableBorder.all(color: PdfColors.grey400),
          cellPadding: const pw.EdgeInsets.all(8),
        ),
        pw.SizedBox(height: 25),
        pw.Header(
            level: 1,
            child: pw.Text('Collector Compliance Summary',
                style: pw.TextStyle(
                    fontSize: 16,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.teal))),
        pw.SizedBox(height: 10),
        pw.Column(
          children: _collectorLatestChecklist.entries.map((e) {
            final id = e.key;
            final data = e.value;
            final compliant = data['isFullyCompliant'] == true;
            final date = data['timestamp'] != null
                ? DateTime.fromMillisecondsSinceEpoch(data['timestamp'])
                .toString()
                .substring(0, 10)
                : 'Never';
            return pw.Container(
              padding: const pw.EdgeInsets.all(8),
              margin: const pw.EdgeInsets.only(bottom: 6),
              decoration: pw.BoxDecoration(
                color: compliant ? PdfColors.green50 : PdfColors.orange50,
                border: pw.Border.all(
                    color: compliant ? PdfColors.green : PdfColors.orange),
                borderRadius: pw.BorderRadius.circular(6),
              ),
              child: pw.Row(children: [
                pw.Text('Collector $id',
                    style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                pw.Spacer(),
                pw.Text('Last: $date • ${compliant ? "Compliant" : "Issues"}',
                    style: pw.TextStyle(
                        color: compliant ? PdfColors.green800 : PdfColors.orange800)),
              ]),
            );
          }).toList(),
        ),
        pw.SizedBox(height: 25),
        pw.Header(
            level: 1,
            child: pw.Text('Daily Collections',
                style: pw.TextStyle(
                    fontSize: 16,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.teal))),
        pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: dailyList.map((l) => pw.Text(l)).toList()),
        pw.SizedBox(height: 50),
        pw.Center(
            child: pw.Text('End of Report',
                style: const pw.TextStyle(color: PdfColors.grey))),
      ],
    ));

    try {
      await Printing.sharePdf(
        bytes: await pdf.save(),
        filename:
        'kulima_report_${DateTime.now().year}${DateTime.now().month}${DateTime.now().day}.pdf',
      );
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('PDF Error: $e')));
    }
  }

  Color _getStatColor(String title) {
    switch (title) {
      case 'Active SOS Alerts':
        return _activeSosAlerts > 0 ? Colors.red.shade600 : Colors.green.shade600;
      case 'Active Collectors (5min)':
        return _activeCollectors > 0 ? Colors.cyan.shade600 : Colors.grey.shade600;
      case 'Compliance Rate':
        return _complianceRate > 90 ? Colors.green.shade600 : Colors.amber.shade700;
      default:
        return Colors.blue.shade700;
    }
  }

  IconData _getStatIcon(String title) {
    switch (title) {
      case 'Total Collections':
        return Icons.attach_money;
      case 'Pending':
        return Icons.schedule;
      case 'Compliance Rate':
        return Icons.verified;
      case 'Active SOS Alerts':
        return _activeSosAlerts > 0 ? Icons.warning : Icons.check_circle;
      case 'Active Collectors (5min)':
        return Icons.location_on;
      default:
        return Icons.dashboard;
    }
  }

  Widget _buildStatCard(String title, String value, {VoidCallback? onTap}) {
    final color = _getStatColor(title);
    final icon = _getStatIcon(title);

    final card = Card(
      elevation: 8,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      child: Container(
        width: MediaQuery.of(context).size.width / 2.3,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Text(title,
                  style: TextStyle(
                      fontSize: 13, color: color, fontWeight: FontWeight.w600)),
              Icon(icon, color: color.withOpacity(0.7), size: 20),
            ]),
            const SizedBox(height: 8),
            Text(value,
                style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: color.withOpacity(0.9))),
          ],
        ),
      ),
    );

    return onTap != null ? InkWell(onTap: onTap, child: card) : card;
  }

  Widget _buildLineChart() {
    if (_dailyCollections.isEmpty) return const SizedBox(height: 220, child: Center(child: Text('No data')));

    final sortedEntries = _dailyCollections.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));

    final flSpots = <FlSpot>[];
    final xLabels = <String>[];
    for (var i = 0; i < sortedEntries.length; i++) {
      flSpots.add(FlSpot(i.toDouble(), sortedEntries[i].value));
      final date = DateTime.parse(sortedEntries[i].key);
      xLabels.add('${date.day} ${_monthAbbr(date.month)}');
    }

    return Card(
      elevation: 6,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      child: SizedBox(
        height: 220,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: LineChart(
            LineChartData(
              gridData: FlGridData(show: true, drawVerticalLine: true, drawHorizontalLine: true),
              titlesData: FlTitlesData(
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    interval: 1,
                    getTitlesWidget: (value, meta) {
                      final index = value.toInt();
                      if (index >= 0 && index < xLabels.length) {
                        return Transform.rotate(
                          angle: -0.4,
                          child: Text(
                            xLabels[index],
                            style: const TextStyle(fontSize: 10),
                          ),
                        );
                      }
                      return const Text('');
                    },
                  ),
                ),
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 40,
                    interval: _calculateYInterval(sortedEntries.map((e) => e.value).toList()),
                    getTitlesWidget: (value, meta) {
                      return Text('ZMW ${value.toStringAsFixed(0)}', style: const TextStyle(fontSize: 10));
                    },
                  ),
                ),
              ),
              borderData: FlBorderData(show: true),
              lineBarsData: [
                LineChartBarData(
                  spots: flSpots,
                  isCurved: true,
                  color: Colors.blue,
                  dotData: FlDotData(show: true),
                  belowBarData: BarAreaData(show: true, color: Colors.blue.withOpacity(0.2)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _monthAbbr(int month) {
    const months = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
    return months[month-1];
  }

  double _calculateYInterval(List<double> values) {
    if (values.isEmpty) return 10;
    final max = values.reduce((a, b) => a > b ? a : b);
    final min = values.reduce((a, b) => a < b ? a : b);
    final range = max - min;
    if (range <= 0) return 10;
    final step = (range / 5).ceilToDouble();
    return (step / 10).ceil() * 10;
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _fadeAnimation,
      child: DefaultTabController(
        length: 3,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Supervisor Overview'),
            actions: [
              IconButton(onPressed: _generateReportPdf, icon: const Icon(Icons.picture_as_pdf)),
              IconButton(onPressed: _logout, icon: const Icon(Icons.logout)),
            ],
            bottom: const TabBar(
              tabs: [
                Tab(text: 'Dashboard'),
                Tab(text: 'Compliance'),
                Tab(text: 'SOS Map'),
              ],
            ),
          ),
          body: TabBarView(
            children: [
              // Dashboard Tab
              SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        _buildStatCard('Total Collections', _totalCollections.toStringAsFixed(2)),
                        _buildStatCard('Pending', _pendingCount.toString()),
                        _buildStatCard('Compliance Rate', '${_complianceRate.toStringAsFixed(1)}%'),
                        _buildStatCard('Active SOS Alerts', _activeSosAlerts.toString()),
                        _buildStatCard('Active Collectors (5min)', _activeCollectors.toString()),
                      ],
                    ),
                    const SizedBox(height: 20),
                    _buildLineChart(),
                  ],
                ),
              ),
              // Compliance Tab
              ListView(
                padding: const EdgeInsets.all(12),
                children: _collectorLatestChecklist.entries.map((e) {
                  final id = e.key;
                  final data = e.value;
                  final compliant = data['isFullyCompliant'] == true;
                  return Card(
                    color: compliant ? Colors.green.shade50 : Colors.orange.shade50,
                    child: ListTile(
                      title: Text('Collector $id'),
                      subtitle: Text(
                          'Last Checklist: ${data['timestamp'] != null ? DateTime.fromMillisecondsSinceEpoch(data['timestamp']).toString().substring(0, 16) : 'N/A'}\nStatus: ${compliant ? "Compliant" : "Issues"}'),
                      trailing: Icon(compliant ? Icons.check : Icons.warning,
                          color: compliant ? Colors.green : Colors.orange),
                    ),
                  );
                }).toList(),
              ),
              // SOS Map Tab
              MapsScreen(
                sosMarkers: _sosMarkers,
                initialTarget: _latestSos != null ? LatLng(_latestSos!['lat'], _latestSos!['lng']) : null,
                initialTargetTitle: 'Latest SOS Alert',
              ),
            ],
          ),
        ),
      ),
    );
  }
}