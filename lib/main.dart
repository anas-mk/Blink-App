import 'package:blink/screens/splash_screen.dart';
import 'package:blink/widget/navigation_service.dart';
import 'package:flutter/material.dart';
import 'package:get/get_navigation/src/root/get_material_app.dart';
import 'package:get/get_navigation/src/routes/transitions_type.dart';


void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return GetMaterialApp(
      debugShowCheckedModeBanner: false,
      navigatorKey:
      navigationService.navigatorKey, // Key for context free dialog alerts
      title: 'blink',
      defaultTransition: Transition.cupertino,
      transitionDuration: Duration(milliseconds: 1200),
      theme: ThemeData(
        useMaterial3: true,
        primarySwatch: Colors.purple,
      ),
      home: const SplashScreen(),
    );
  }
}