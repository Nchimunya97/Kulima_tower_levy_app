import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:kulima_tower_levy_app/screens/collector_dashboard_screen.dart';
import 'package:kulima_tower_levy_app/screens/driver_payment_screen.dart';
import 'package:kulima_tower_levy_app/screens/driver_signup_screen.dart';
import 'package:kulima_tower_levy_app/screens/log_in_screen.dart';
import 'package:kulima_tower_levy_app/screens/maps_screen.dart';
import 'package:kulima_tower_levy_app/screens/settings_screen.dart';
import 'package:kulima_tower_levy_app/screens/supervisor_overview_screen.dart';
import 'package:kulima_tower_levy_app/screens/splash_screen.dart';
// NEW IMPORT: You must create this file named driver_transaction_screen.dart
import 'package:kulima_tower_levy_app/screens/driver_transaction_screen.dart';
import 'firebase_options.dart';
import 'screens/home_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  // Global state for Dark Mode
  bool _isDarkMode = false;

  void _handleThemeChange(bool newMode) {
    setState(() {
      _isDarkMode = newMode;
    });
    print('Global theme set to Dark Mode: $_isDarkMode');
  }

  
  ThemeData _buildTheme(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final primarySwatch = isDark ? Colors.teal : Colors.blue;

    return ThemeData(
      brightness: brightness,
      primarySwatch: primarySwatch,

      // Simple ColorScheme generation
      colorScheme: ColorScheme.fromSwatch(
        primarySwatch: primarySwatch,
        brightness: brightness,
      ).copyWith(
        secondary: isDark ? Colors.tealAccent[400] : Colors.blue[700],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Kulima Levy System',
      debugShowCheckedModeBanner: false,

      // Apply the theme based on the state variable
      theme: _buildTheme(Brightness.light),
      darkTheme: _buildTheme(Brightness.dark),
      themeMode: _isDarkMode ? ThemeMode.dark : ThemeMode.light,

     
      home: SplashScreen(),

      routes: {
        '/login': (context) => const LoginScreen(),
        '/signup': (context)=> const DriverSignupScreen(),
        '/auth-check': (context) => const AuthWrapper(),
        '/home': (context) => HomeScreen(isDarkMode: _isDarkMode),
        '/driver': (context) => const DriverPaymentScreen(),
        '/driver-transactions': (context) => const DriverTransactionScreen(),
        '/collector': (context) => const CollectorDashboardScreen(),
        '/supervisor': (context) => SupervisorOverviewScreen(),
        '/settings': (context) => SettingsScreen(
          isDarkMode: _isDarkMode,
          onThemeChanged: _handleThemeChange,
        ),
        '/maps': (context) => const MapsScreen(),
      },
    );
  }
}


class AuthWrapper extends StatelessWidget {
  const AuthWrapper({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          // Show a minimal indicator while the state is being determined
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }

        if (snapshot.hasData) {
          // User is logged in. Redirect to the Home screen route.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            // Use pushReplacementNamed to clean the stack and navigate to the home screen
            Navigator.of(context).pushReplacementNamed('/home');
          });
          // Show a placeholder while navigation executes
          return const Scaffold(body: Center(child: Text('Redirecting...')));
        }

        // No user, return the Login screen widget directly
        return const LoginScreen();
      },
    );
  }
}