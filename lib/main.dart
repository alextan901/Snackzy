import 'package:flutter/material.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'providers/auth_provider.dart';
import 'screens/auth/auth_screen.dart';
import 'screens/customer/home_screen.dart';
import 'screens/owner/restaurant_owner_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  Stripe.publishableKey =
  'pk_test_51Ueuk6LQrM8Z3UHFT2monToxwjsJp0BUBZM4gJISMnznLwSacuFdqPzLrPUSt8gqEbZolhlxNglQWkZbnSx03hDY00sgmD0PBb';
  await Stripe.instance.applySettings();

  await Supabase.initialize(
    url: 'https://winhcznbhtqilmhhhglc.supabase.co',
    anonKey: 'sb_publishable_E8LkjKXew3P13UyZpd-uLQ_zpzWYSoz',
  );

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthProvider()),
      ],
      child: const SnackzyApp(),
    ),
  );
}

class SnackzyApp extends StatelessWidget {
  const SnackzyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Snackzy',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFFF6B00)),
        useMaterial3: true,
      ),
      home: const AuthGate(),
    );
  }
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    final authProvider = context.watch<AuthProvider>();

    if (!authProvider.isAuthenticated) {
      return const AuthScreen();
    }

    if (authProvider.currentUser == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: Color(0xFFFF6B00))),
      );
    }

    return authProvider.currentUser!.role == 'owner'
        ? const RestaurantOwnerScreen()
        : const HomeScreen();
  }
}