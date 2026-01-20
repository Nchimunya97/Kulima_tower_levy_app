import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart';

enum UserRole { unknown, supervisor, collector, driver }

class MapsScreen extends StatefulWidget {
  final LatLng? initialTarget;
  final String? initialTargetTitle;
  final List<Map<String, dynamic>>? sosMarkers;

  const MapsScreen({
    super.key,
    this.initialTarget,
    this.initialTargetTitle,
    this.sosMarkers,
  });

  @override
  State<MapsScreen> createState() => _MapsScreenState();
}

class _MapsScreenState extends State<MapsScreen> {
  GoogleMapController? _mapController;

  final Set<Marker> _markers = {};
  bool _isLoading = true;
  bool _initialCameraSet = false;

  UserRole _userRole = UserRole.unknown;
  String? _currentUserId;

  StreamSubscription<DatabaseEvent>? _collectorListener;
  StreamSubscription<DatabaseEvent>? _roleListener;
  StreamSubscription<DatabaseEvent>? _ownLocationListener;

  Map<String, dynamic> _previousStatuses = {};
  Map<String, dynamic> _collectorsData = {};

  // These will be set in didChangeDependencies()
  LatLng? _effectiveTarget;
  String? _effectiveTitle;
  List<Map<String, dynamic>>? _incomingSosMarkers;

  // Add counts for collector statuses
  int _onlineCount = 0;
  int _offlineCount = 0;
  int _emergencyCount = 0;

  // Add filters for statuses
  bool _showOnline = true;
  bool _showOffline = true;
  bool _showEmergency = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    // THIS IS THE CORRECT PLACE TO READ ROUTE ARGUMENTS
    final args = ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;

    final lat = args?['lat'] is num ? (args!['lat'] as num).toDouble() : null;
    final lng = args?['lng'] is num ? (args!['lng'] as num).toDouble() : null;
    final passedTarget = lat != null && lng != null ? LatLng(lat, lng) : null;

    _effectiveTarget = passedTarget ?? widget.initialTarget;
    _effectiveTitle = args?['title']?.toString() ?? widget.initialTargetTitle;
    _incomingSosMarkers = args?['sosMarkers'] as List<Map<String, dynamic>>? ?? widget.sosMarkers;
  }

  @override
  void initState() {
    super.initState();
    _initUser();
  }

  @override
  void dispose() {
    _collectorListener?.cancel();
    _roleListener?.cancel();
    _ownLocationListener?.cancel();
    _mapController?.dispose();
    super.dispose();
  }

  Future<void> _initUser() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      setState(() {
        _isLoading = false;
        _userRole = UserRole.unknown;
      });
      return;
    }

    _currentUserId = user.uid;

    _roleListener = FirebaseDatabase.instance
        .ref("users/${user.uid}/role")
        .onValue
        .listen((event) {
      final role = (event.snapshot.value ?? '').toString().toLowerCase();

      setState(() {
        if (role == "supervisor") {
          _userRole = UserRole.supervisor;
          _startCollectorListener();
        } else if (role == "collector") {
          _userRole = UserRole.collector;
          _startOwnLocationListener("collectors");
        } else if (role == "driver") {
          _userRole = UserRole.driver;
          _startOwnLocationListener("drivers");
        } else {
          _userRole = UserRole.unknown;
          _isLoading = false;
        }
      });
    });
  }

  void _startOwnLocationListener(String refPath) {
    _ownLocationListener?.cancel();

    _ownLocationListener = FirebaseDatabase.instance
        .ref("$refPath/$_currentUserId/location")
        .onValue
        .listen((event) {
      final data = event.snapshot.value;
      if (data == null || data is! Map) {
        if (mounted) setState(() => _isLoading = false);
        return;
      }

      final loc = Map<String, dynamic>.from(data);
      final lat = (loc["latitude"] as num?)?.toDouble();
      final lng = (loc["longitude"] as num?)?.toDouble();
      if (lat == null || lng == null) {
        if (mounted) setState(() => _isLoading = false);
        return;
      }

      final position = LatLng(lat, lng);
      final status = (loc["status"] ?? "offline").toString();
      final lastCheck = (loc["last_check"] ?? loc["timestamp"] ?? 0) as int;

      double hue = BitmapDescriptor.hueBlue; // Default for self

      if (mounted) {
        setState(() {
          _markers.clear();
          _markers.add(Marker(
            markerId: MarkerId(_currentUserId!),
            position: position,
            icon: BitmapDescriptor.defaultMarkerWithHue(hue),
            infoWindow: InfoWindow(
              title: "My Location (${status.toUpperCase()})",
              snippet: "Last seen: ${_timeAgo(lastCheck)}",
            ),
          ));
          _isLoading = false;
        });

        if (!_initialCameraSet && _mapController != null) {
          _mapController!.animateCamera(
            CameraUpdate.newCameraPosition(
              CameraPosition(target: position, zoom: 16),
            ),
          );
          _initialCameraSet = true;
        }
      }
    });
  }

  void _startCollectorListener() {
    _collectorListener?.cancel();

    _collectorListener = FirebaseDatabase.instance
        .ref("collectors")
        .onValue
        .listen((event) {
      final data = event.snapshot.value;
      if (data == null || data is! Map) {
        if (mounted) setState(() => _isLoading = false);
        return;
      }

      final collectors = Map<String, dynamic>.from(data);

      if (mounted) {
        setState(() {
          _collectorsData = collectors;
          _updateMarkers();
          _isLoading = false;
        });
      }
    });
  }

  void _updateMarkers() {
    final Set<Marker> newMarkers = {};
    // Reset counts
    _onlineCount = 0;
    _offlineCount = 0;
    _emergencyCount = 0;

    _collectorsData.forEach((uid, raw) {
      final entry = Map<String, dynamic>.from(raw);
      if (entry["location"] == null) return;

      final loc = Map<String, dynamic>.from(entry["location"]);
      final lat = (loc["latitude"] as num?)?.toDouble();
      final lng = (loc["longitude"] as num?)?.toDouble();
      if (lat == null || lng == null) return;

      final status = (loc["status"] ?? "offline").toString();
      final lastCheck = (loc["last_check"] ?? loc["timestamp"] ?? 0) as int;
      final name = entry["name"] ?? "Collector";

      double hue = BitmapDescriptor.hueYellow;
      bool addMarker = false;

      if (status == "online") {
        hue = BitmapDescriptor.hueGreen;
        _onlineCount++;
        addMarker = _showOnline;
      } else if (status == "EMERGENCY") {
        hue = BitmapDescriptor.hueRed;
        _emergencyCount++;
        addMarker = _showEmergency;
      } else {
        _offlineCount++;
        addMarker = _showOffline;
      }

      if (addMarker) {
        newMarkers.add(Marker(
          markerId: MarkerId(uid),
          position: LatLng(lat, lng),
          icon: BitmapDescriptor.defaultMarkerWithHue(hue),
          infoWindow: InfoWindow(
            title: "$name (${status.toUpperCase()})",
            snippet: "Last seen: ${_timeAgo(lastCheck)}",
          ),
        ));
      }

      final prev = _previousStatuses[uid];
      if (prev != status && status == "online") {
        _mapController?.animateCamera(
          CameraUpdate.newCameraPosition(CameraPosition(target: LatLng(lat, lng), zoom: 16)),
        );
      }
      _previousStatuses[uid] = status;
    });

    // ADD ALL SOS MARKERS FROM SUPERVISOR if showEmergency
    if (_showEmergency && _incomingSosMarkers != null && _incomingSosMarkers!.isNotEmpty) {
      for (var sos in _incomingSosMarkers!) {
        final lat = sos['lat'] is num ? (sos['lat'] as num).toDouble() : 0.0;
        final lng = sos['lng'] is num ? (sos['lng'] as num).toDouble() : 0.0;
        final id = sos['id']?.toString() ?? DateTime.now().millisecondsSinceEpoch.toString();
        final collectorId = sos['collectorId']?.toString() ?? 'Unknown';
        final message = sos['message']?.toString() ?? 'Emergency Alert';

        if (lat != 0.0 && lng != 0.0) {
          newMarkers.add(Marker(
            markerId: MarkerId('sos_$id'),
            position: LatLng(lat, lng),
            icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
            infoWindow: InfoWindow(
              title: "SOS: $collectorId",
              snippet: message,
            ),
          ));
        }
      }
    }

    // Highlight latest SOS if showEmergency
    if (_showEmergency && _effectiveTarget != null) {
      newMarkers.add(Marker(
        markerId: const MarkerId('latest_sos'),
        position: _effectiveTarget!,
        icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
        zIndex: 10,
        infoWindow: InfoWindow(
          title: _effectiveTitle ?? "Latest SOS",
          snippet: "Most recent emergency",
        ),
      ));
    }

    _markers.clear();
    _markers.addAll(newMarkers);
  }

  void _fitToMarkers() {
    if (_markers.isEmpty || _mapController == null) return;

    double minLat = _markers.first.position.latitude;
    double maxLat = minLat;
    double minLng = _markers.first.position.longitude;
    double maxLng = minLng;

    for (var marker in _markers) {
      final pos = marker.position;
      minLat = math.min(minLat, pos.latitude);
      maxLat = math.max(maxLat, pos.latitude);
      minLng = math.min(minLng, pos.longitude);
      maxLng = math.max(maxLng, pos.longitude);
    }

    final bounds = LatLngBounds(
      southwest: LatLng(minLat, minLng),
      northeast: LatLng(maxLat, maxLng),
    );

    _mapController!.animateCamera(
      CameraUpdate.newLatLngBounds(bounds, 50),
    );
  }

  String _timeAgo(int timestamp) {
    final diff = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(timestamp));
    if (diff.inSeconds < 60) return "${diff.inSeconds}s ago";
    if (diff.inMinutes < 60) return "${diff.inMinutes}m ago";
    if (diff.inHours < 24) return "${diff.inHours}h ago";
    return DateFormat("MMM dd, HH:mm").format(DateTime.fromMillisecondsSinceEpoch(timestamp));
  }

  void _onMapCreated(GoogleMapController controller) {
    _mapController = controller;

    if (_effectiveTarget != null && !_initialCameraSet) {
      controller.animateCamera(
        CameraUpdate.newCameraPosition(
          CameraPosition(target: _effectiveTarget!, zoom: 17),
        ),
      );
      _initialCameraSet = true;
    }

    if (mounted) setState(() => _isLoading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(" Map"),
        backgroundColor: Colors.blueAccent,
        foregroundColor: Colors.white,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _userRole == UserRole.unknown
          ? const Center(
        child: Text(
          "Access Denied: Only authorized users can view map.",
          style: TextStyle(fontSize: 18),
          textAlign: TextAlign.center,
        ),
      )
          : _userRole == UserRole.supervisor
          ? Stack(
        children: [
          GoogleMap(
            mapType: MapType.normal,
            markers: _markers,
            initialCameraPosition: const CameraPosition(
              target: LatLng(-15.3875, 28.3228),
              zoom: 12,
            ),
            onMapCreated: _onMapCreated,
            myLocationEnabled: true,
            myLocationButtonEnabled: true,
            zoomControlsEnabled: true,
            compassEnabled: true,
          ),
          // Add status counts and filters overlay at the bottom
          Positioned(
            bottom: 20,
            left: 20,
            right: 20,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.8),
                borderRadius: BorderRadius.circular(8),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black26,
                    blurRadius: 4,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _statusFilterChip('Online', _onlineCount, Colors.green, _showOnline, (val) {
                    setState(() {
                      _showOnline = val;
                      _updateMarkers();
                      _fitToMarkers();
                    });
                  }),
                  _statusFilterChip('Offline', _offlineCount, Colors.yellow[700]!, _showOffline, (val) {
                    setState(() {
                      _showOffline = val;
                      _updateMarkers();
                      _fitToMarkers();
                    });
                  }),
                  _statusFilterChip('Emergency', _emergencyCount, Colors.red, _showEmergency, (val) {
                    setState(() {
                      _showEmergency = val;
                      _updateMarkers();
                      _fitToMarkers();
                    });
                  }),
                ],
              ),
            ),
          ),
        ],
      )
          : GoogleMap(
        mapType: MapType.normal,
        markers: _markers,
        initialCameraPosition: const CameraPosition(
          target: LatLng(-15.3875, 28.3228),
          zoom: 12,
        ),
        onMapCreated: _onMapCreated,
        myLocationEnabled: true,
        myLocationButtonEnabled: true,
        zoomControlsEnabled: true,
        compassEnabled: true,
      ),
    );
  }

  Widget _statusFilterChip(String label, int count, Color color, bool selected, ValueChanged<bool> onSelected) {
    return FilterChip(
      label: Row(
        children: [
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color,
            ),
          ),
          const SizedBox(width: 4),
          Text('$label: $count', style: const TextStyle(fontWeight: FontWeight.bold)),
        ],
      ),
      selected: selected,
      onSelected: onSelected,
      backgroundColor: Colors.grey[200],
      selectedColor: color.withOpacity(0.3),
      checkmarkColor: color,
    );
  }
}