import 'package:flutter/material.dart';

class SplashScreen extends StatefulWidget {
  @override
  _SplashScreenState createState() => _SplashScreenState();
}

// 1. Add SingleTickerProviderStateMixin for the AnimationController
class _SplashScreenState extends State<SplashScreen> with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();

    // 2. Initialize the AnimationController
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500), // Animation duration (1.5 seconds)
    );

    // 3. Define the animation curve (smooth start and end)
    _animation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic, // A modern, smooth curve
    );

    // Start the animation and the navigation delay simultaneously
    _controller.forward();
    _startNavigationDelay();
  }

  void _startNavigationDelay() {
    // Wait for 5 seconds total (Animation completes during this time)
    Future.delayed(const Duration(seconds: 5), () {
      if (mounted) {
        print('SplashScreen: Transitioning to Auth Check');

        // Navigate to the AuthWrapper route
        Navigator.of(context).pushReplacementNamed('/auth-check');
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            // Use Theme colors for better visual consistency
            colors: [Theme.of(context).primaryColor, Theme.of(context).colorScheme.secondary],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Center(
          // 4. Use FadeTransition and ScaleTransition to animate the content
          child: FadeTransition(
            opacity: _animation,
            child: ScaleTransition(
              scale: _animation,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.payment, size: 100, color: Colors.white),
                  const SizedBox(height: 20),
                  Text(
                    'Kulima Tower Levy System',
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                      shadows: const [
                        Shadow(color: Colors.black26, offset: Offset(2, 2), blurRadius: 4),
                      ],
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
}