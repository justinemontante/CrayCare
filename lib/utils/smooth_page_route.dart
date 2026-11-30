import 'package:flutter/material.dart';

/// Smooth aquatic dissolve-and-float transition out of the splash screen.
/// Keeps an opaque pastel-aqua backing during the transition so there is never
/// a harsh white flash between Splash and Login/Dashboard.
Route<T> splashExitPageRoute<T>(WidgetBuilder builder) {
  return PageRouteBuilder<T>(
    transitionDuration: const Duration(milliseconds: 440),
    reverseTransitionDuration: const Duration(milliseconds: 300),
    pageBuilder: (context, animation, secondaryAnimation) => builder(context),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
      );
      final slide = Tween<Offset>(
        begin: const Offset(0, 0.028),
        end: Offset.zero,
      ).animate(curved);

      return FadeTransition(
        opacity: Tween<double>(begin: 0.0, end: 1.0).animate(
          CurvedAnimation(
            parent: animation,
            curve: const Interval(0.0, 0.78, curve: Curves.easeOut),
          ),
        ),
        child: SlideTransition(position: slide, child: child),
      );
    },
  );
}

/// Refined fade, subtle depth-scale, and upward float transition for top-level
/// authentication and shell navigation.
Route<T> smoothPageRoute<T>(WidgetBuilder builder) {
  return PageRouteBuilder<T>(
    transitionDuration: const Duration(milliseconds: 480),
    reverseTransitionDuration: const Duration(milliseconds: 340),
    pageBuilder: (context, animation, secondaryAnimation) => builder(context),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curvedAnimation = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      final slide = Tween<Offset>(
        begin: const Offset(0, 0.022),
        end: Offset.zero,
      ).animate(curvedAnimation);

      return FadeTransition(
        opacity: curvedAnimation,
        child: SlideTransition(
          position: slide,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.976, end: 1.0).animate(
              curvedAnimation,
            ),
            child: child,
          ),
        ),
      );
    },
  );
}
