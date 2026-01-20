import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'; // Required for SystemNavigator.pop()

class HomeScreen extends StatefulWidget {
  final bool isDarkMode;

  const HomeScreen({super.key, required this.isDarkMode});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with SingleTickerProviderStateMixin {
  String? _userRole;
  String? _userName;
  String? _photoURL;
  late AnimationController _controller;
  late Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );
    _fadeAnimation = CurvedAnimation(parent: _controller, curve: Curves.easeIn);
    _controller.forward();
    _fetchUserRole();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _fetchUserRole() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      final snapshot = await FirebaseDatabase.instance.ref('users/${user.uid}').get();
      if (snapshot.exists && mounted) {
        final data = snapshot.value as Map<dynamic, dynamic>;
        setState(() {
          _userRole = data['role'] as String? ?? 'Unknown';
          _userName = data['name'] as String? ?? 'User';
          _photoURL = data['photoURL'] as String?;
        });
      }
    }
  }

  Future<void> _logout() async {
    try {
      await FirebaseAuth.instance.signOut();
      if (!mounted) return;
      Navigator.of(context).pushReplacementNamed('/login');
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Logout failed: $e')),
      );
    }
  }

  // Primary action button
  Widget _buildRoleButton(String label, String route, bool isDarkMode) {
    final buttonColor = isDarkMode ? Colors.teal : Colors.blue[700];

    return ElevatedButton(
      onPressed: () => Navigator.of(context).pushNamed(route),
      style: ElevatedButton.styleFrom(
        backgroundColor: buttonColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 32),
        elevation: 6,
      ),
      child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600)),
    );
  }

  // Secondary buttons (same style as primary for consistency)
  Widget _buildSecondaryButton(String label, String route, bool isDarkMode) {
    final buttonColor = isDarkMode ? Colors.teal : Colors.blue[700];

    return ElevatedButton(
      onPressed: () => Navigator.of(context).pushNamed(route),
      style: ElevatedButton.styleFrom(
        backgroundColor: buttonColor,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 32),
        elevation: 6,
      ),
      child: Text(label, style: const TextStyle(fontSize: 16)),
    );
  }

  Widget _buildQuickAccessIcon(IconData icon, String label, String route, bool isDarkMode, {bool isMap = false}) {
    final iconColor = isDarkMode ? Colors.teal : Colors.blue[700];
    final textColor = isDarkMode ? Colors.white70 : Colors.blue[700];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12.0),
      child: GestureDetector(
        onTap: () => Navigator.of(context).pushNamed(route),
        child: Column(
          children: [
            CircleAvatar(
              radius: 32,
              backgroundColor: iconColor,
              child: Icon(icon, size: 34, color: Colors.white),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              style: TextStyle(fontSize: 13, color: textColor, fontWeight: FontWeight.w600),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = widget.isDarkMode;
    final primaryColor = isDarkMode ? Colors.tealAccent[400] : Colors.blue[700];
    final cardColor = isDarkMode ? Colors.grey[850] : Colors.white.withOpacity(0.95);
    final welcomeTextColor = isDarkMode ? Colors.white : Colors.blue[900];

    return PopScope(
      canPop: false, // Blocks default back button
      onPopInvokedWithResult: (bool didPop, Object? result) async {
        if (didPop) return;

        final bool? shouldExit = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (context) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Text('Exit App?'),
            content: const Text('You will be logged out and the app will close.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: Colors.red[600]),
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Exit & Logout', style: TextStyle(color: Colors.white)),
              ),
            ],
          ),
        );

        if (shouldExit == true) {
          await FirebaseAuth.instance.signOut();
          // Optional: Clear any local saved login state here if you use SharedPreferences
          SystemNavigator.pop(); // Closes the app (Android), moves to background (iOS)
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Kulima Levy System', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          backgroundColor: Colors.blue[700],
          elevation: 0,
          actions: [
            IconButton(
              icon: const Icon(Icons.logout, color: Colors.white),
              onPressed: _logout,
              tooltip: 'Logout',
            ),
          ],
        ),
        body: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: isDarkMode
                  ? [Colors.grey[900]!, Colors.grey[800]!]
                  : [Colors.blue[700]!, Colors.teal[300]!],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: FadeTransition(
            opacity: _fadeAnimation,
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20.0),
                child: Card(
                  elevation: 12,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                  color: cardColor,
                  child: Padding(
                    padding: const EdgeInsets.all(28.0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // User Profile Photo
                        CircleAvatar(
                          radius: 35,
                          backgroundImage: _photoURL != null ? NetworkImage(_photoURL!) : null,
                          child: _photoURL == null ? Icon(Icons.person, size: 70, color: primaryColor) : null,
                        ),
                        const SizedBox(height: 16),

                        // Welcome Text
                        Text(
                          'Welcome, ${_userName ?? 'User'}',
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.bold,
                            color: welcomeTextColor,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Logged in as: ${_userRole ?? 'Loading...'}',
                          style: TextStyle(
                            fontSize: 16,
                            color: isDarkMode ? Colors.white70 : Colors.grey[700],
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 32),

                        // Quick Access Section
                        Text(
                          'Quick Access',
                          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: welcomeTextColor),
                        ),
                        const Divider(height: 24, thickness: 1),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (_userRole == 'Driver')
                                _buildQuickAccessIcon(Icons.receipt_long, 'Payment', '/driver', isDarkMode),
                              if (_userRole == 'Collector')
                                _buildQuickAccessIcon(Icons.dashboard, 'Dashboard', '/collector', isDarkMode),
                              if (_userRole == 'Supervisor')
                                _buildQuickAccessIcon(Icons.dashboard, 'Overview', '/supervisor', isDarkMode),
                              _buildQuickAccessIcon(Icons.map, 'Maps', '/maps', isDarkMode, isMap: true),
                              _buildQuickAccessIcon(Icons.person, 'Profile', '/settings', isDarkMode),
                            ],
                          ),
                        ),
                        const SizedBox(height: 36),

                        // Main Role-Based Button
                        if (_userRole == 'Driver')
                          _buildRoleButton('Proceed to Payment', '/driver', isDarkMode),
                        if (_userRole == 'Collector')
                          _buildRoleButton('Collector Dashboard', '/collector', isDarkMode),
                        if (_userRole == 'Supervisor')
                          _buildRoleButton('Supervisor Overview', '/supervisor', isDarkMode),

                        const SizedBox(height: 32),

                        // Secondary Actions
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (_userRole == 'Driver') ...[
                              _buildSecondaryButton('My Transactions', '/driver-transactions', isDarkMode),
                              const SizedBox(height: 12),
                            ],
                            _buildSecondaryButton('Settings & Profile', '/settings', isDarkMode),
                            const SizedBox(height: 12),
                            _buildSecondaryButton('View Maps', '/maps', isDarkMode),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}