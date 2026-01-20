import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

// The SettingsScreen now receives the current theme state and a callback
// function to change the theme globally in main.dart.
class SettingsScreen extends StatefulWidget {
  final bool isDarkMode;
  final ValueChanged<bool> onThemeChanged;

  const SettingsScreen({
    super.key,
    required this.isDarkMode,
    required this.onThemeChanged,
  });

  @override
  _SettingsScreenState createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  // State variables for local preferences (Notifications still local)
  bool _notificationsEnabled = true;
  bool _isLoading = false; // Set to false, Firebase user is available immediately

  // Get the current Firebase User (should not be null if navigated from AuthWrapper)
  final User? _currentUser = FirebaseAuth.instance.currentUser;

  // --- Theme Logic (Calls callback to update global theme in main.dart) ---
  void _toggleDarkMode(bool value) {
    // This calls the function passed from MyApp in main.dart
    widget.onThemeChanged(value);
    // Show a small confirmation
    _showFeedback('Theme updated!');
  }

  // --- Notification Logic (Still local) ---
  void _toggleNotifications(bool value) {
    setState(() {
      _notificationsEnabled = value;
      // In a real app, this would save to SharedPreferences or a remote service
    });
    _showFeedback('Notifications updated!');
  }

  // --- Firebase Account Logic ---

  Future<void> _changePassword() async {
    if (_currentUser == null || _currentUser!.email == null) {
      _showFeedback('No user or email found to send reset link.', isError: true);
      return;
    }

    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: _currentUser!.email!);
      _showFeedback('Password reset link sent! Check your email.', isLong: true);
    } catch (e) {
      _showFeedback('Failed to send reset email. Error: ${e.toString()}', isError: true, isLong: true);
    }
  }

  Future<void> _showEditProfileDialog() async {
    final nameController = TextEditingController(text: _currentUser?.displayName ?? '');

    // Split name to estimate first/last, or use the whole displayName as the name
    String firstName = '';
    String lastName = '';
    final parts = (_currentUser?.displayName ?? '').trim().split(' ');
    if (parts.isNotEmpty) {
      firstName = parts.first;
      if (parts.length > 1) {
        lastName = parts.sublist(1).join(' ');
      }
    }

    final firstNameController = TextEditingController(text: firstName);
    final lastNameController = TextEditingController(text: lastName);

    return showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('Update Profile'),
          content: SingleChildScrollView(
            child: ListBody(
              children: <Widget>[
                TextFormField(
                  controller: firstNameController,
                  decoration: const InputDecoration(labelText: 'First Name'),
                  keyboardType: TextInputType.text,
                ),
                TextFormField(
                  controller: lastNameController,
                  decoration: const InputDecoration(labelText: 'Surname'),
                  keyboardType: TextInputType.text,
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              child: const Text('Cancel'),
              onPressed: () {
                Navigator.of(dialogContext).pop();
              },
            ),
            ElevatedButton(
              child: const Text('Save'),
              onPressed: () async {
                final newFullName = '${firstNameController.text.trim()} ${lastNameController.text.trim()}'.trim();
                if (newFullName.isNotEmpty) {
                  try {
                    await _currentUser?.updateDisplayName(newFullName);
                    // Force a local state update to refresh the UI immediately
                    setState(() {});
                    _showFeedback('Profile updated successfully!');
                  } catch (e) {
                    _showFeedback('Failed to update profile: $e', isError: true);
                  }
                }
                Navigator.of(dialogContext).pop();
              },
            ),
          ],
        );
      },
    );
  }

  Future<void> _logout() async {
    try {
      await FirebaseAuth.instance.signOut();
      // Replace with your actual navigation to the login screen
      Navigator.of(context).pushReplacementNamed('/login');

      _showFeedback('Successfully logged out.');
    } catch (e) {
      _showFeedback('Logout failed: ${e.toString()}', isError: true);
    }
  }

  // --- Utility Functions ---

  void _showFeedback(String message, {bool isError = false, bool isLong = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Colors.red : Theme.of(context).primaryColor,
        duration: Duration(seconds: isLong ? 4 : 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Use the theme provided by the widget (which comes from main.dart)
    final isDarkMode = widget.isDarkMode;
    final bgColor = isDarkMode ? Colors.grey[900] : Colors.white;
    final primaryColor = isDarkMode ? Colors.tealAccent[400] : Colors.blue[700];
    final textColor = isDarkMode ? Colors.white70 : Colors.black87;

    if (_isLoading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Settings', style: TextStyle(color: Colors.white)), backgroundColor: Colors.blue[700]),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    // Determine the user's name for display
    final String userName = _currentUser?.displayName?.isEmpty ?? true
        ? 'N/A (Tap to Add)'
        : _currentUser!.displayName!;

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        title: const Text('User Settings', style: TextStyle(color: Colors.white)),
        backgroundColor: Colors.blue[700],
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // --- Personal Information ---
            Text('Personal Information', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: primaryColor)),
            const Divider(height: 10),

            Card(
              color: isDarkMode ? Colors.grey[800] : Colors.grey[50],
              elevation: 4,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              child: Column(
                children: [
                  // User Email
                  ListTile(
                    leading: Icon(Icons.email, color: primaryColor),
                    title: Text('Email', style: TextStyle(color: textColor)),
                    subtitle: Text(_currentUser?.email ?? 'Not Available', style: TextStyle(color: textColor.withOpacity(0.7))),
                  ),
                  const Divider(height: 0, indent: 72),
                  // User Name (Editable)
                  ListTile(
                    leading: Icon(Icons.person, color: primaryColor),
                    title: Text('Name / Surname', style: TextStyle(color: textColor)),
                    subtitle: Text(userName, style: TextStyle(color: textColor.withOpacity(0.7))),
                    trailing: Icon(Icons.edit, color: primaryColor, size: 20),
                    onTap: _showEditProfileDialog, // Logic to edit name
                  ),
                ],
              ),
            ),

            const SizedBox(height: 25),

            // --- Account Settings ---
            Text('Account Security', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: primaryColor)),
            const Divider(height: 10),

            Card(
              color: isDarkMode ? Colors.grey[800] : Colors.grey[50],
              elevation: 4,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              child: Column(
                children: [
                  // Change Password Tile (Firebase Logic)
                  ListTile(
                    leading: Icon(Icons.security, color: primaryColor),
                    title: Text('Change Password', style: TextStyle(color: textColor)),
                    subtitle: Text('Send a password reset link to your email.', style: TextStyle(color: textColor.withOpacity(0.7))),
                    trailing: Icon(Icons.key, color: primaryColor),
                    onTap: _changePassword, // Firebase logic implemented here
                  ),
                ],
              ),
            ),

            const SizedBox(height: 25),

            // --- Appearance Settings ---
            Text('Appearance & Display', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: primaryColor)),
            const Divider(height: 10),

            // Dark Mode Toggle (Global State Handler)
            Card(
              color: isDarkMode ? Colors.grey[800] : Colors.grey[50],
              elevation: 4,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              child: SwitchListTile(
                title: Text('Dark Mode', style: TextStyle(color: textColor)),
                subtitle: Text('Toggle app theme between light and dark.', style: TextStyle(color: textColor.withOpacity(0.7))),
                value: isDarkMode, // Uses the state from main.dart
                onChanged: _toggleDarkMode, // Calls the callback to change state in main.dart
                activeColor: primaryColor,
                secondary: Icon(Icons.dark_mode, color: primaryColor),
              ),
            ),

            const SizedBox(height: 25),

            // --- Notification Settings ---
            Text('Notifications', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: primaryColor)),
            const Divider(height: 10),

            // Notification Toggle
            Card(
              color: isDarkMode ? Colors.grey[800] : Colors.grey[50],
              elevation: 4,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              child: SwitchListTile(
                title: Text('System Notifications', style: TextStyle(color: textColor)),
                subtitle: Text('Receive alerts for payments, updates, and safety.', style: TextStyle(color: textColor.withOpacity(0.7))),
                value: _notificationsEnabled,
                onChanged: _toggleNotifications,
                activeColor: primaryColor,
                secondary: Icon(Icons.notifications_active, color: primaryColor),
              ),
            ),

            const SizedBox(height: 40),

            // --- Logout Button ---
            Center(
              child: ElevatedButton.icon(
                onPressed: _logout,
                icon: const Icon(Icons.logout, color: Colors.white),
                label: const Text('Logout', style: TextStyle(color: Colors.white, fontSize: 16)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.red[700],
                  padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                  elevation: 6,
                ),
              ),
            ),

            const SizedBox(height: 40),

            // --- App Info ---
            Center(
              child: Text(
                'Kulima Levy System v1.2.0',
                style: TextStyle(color: textColor.withOpacity(0.5), fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}