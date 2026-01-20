import 'package:flutter/material.dart';

/// A factory class to create standardized title widgets for the application.
/// This ensures consistent styling across different screens (e.g., Supervisor, Collector).
class TitleWidgetFactory {
  /// Creates a primary title widget with a consistent style.
  /// Used for major sections or screen titles.
  static Widget buildTitle(
      BuildContext context,
      String title, {
        Color color = Colors.black87,
        double fontSize = 28.0,
        FontWeight fontWeight = FontWeight.bold,
      }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16.0, horizontal: 8.0),
      child: Text(
        title,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: fontWeight,
          color: color,
          letterSpacing: -0.5,
          fontFamily: 'Roboto', // Consistent modern font
        ),
        textAlign: TextAlign.start,
      ),
    );
  }

  /// Creates a secondary/section title widget.
  static Widget buildSectionTitle(
      String title, {
        Color color = Colors.blueGrey,
        double fontSize = 18.0,
      }) {
    return Padding(
      padding: const EdgeInsets.only(top: 16.0, bottom: 8.0),
      child: Text(
        title,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w600,
          color: color,
        ),
        textAlign: TextAlign.start,
      ),
    );
  }
}