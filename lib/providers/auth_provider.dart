import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/user_model.dart';

class AuthProvider extends ChangeNotifier {
  final SupabaseClient _supabase = Supabase.instance.client;

  UserModel? _currentUser;
  bool _isLoading = false;
  String? _errorMessage;

  UserModel? get currentUser => _currentUser;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  bool get isAuthenticated => _supabase.auth.currentSession != null;

  AuthProvider() {
    _initSession();
  }

  Future<void> _initSession() async {
    final session = _supabase.auth.currentSession;
    if (session != null) {
      await fetchUserProfile(session.user.id);
    }
  }

  Future<void> fetchUserProfile(String userId) async {
    try {
      final data = await _supabase
          .from('users')
          .select()
          .eq('user_id', userId)
          .single();
      _currentUser = UserModel.fromJson(data);
      notifyListeners();
    } catch (e) {
      _errorMessage = 'Failed to load profile: $e';
      notifyListeners();
    }
  }

  Future<bool> register({
    required String name,
    required String email,
    required String phone,
    required String password,
    required String role, // 'customer' or 'owner'
  }) async {
    _setLoading(true);
    _errorMessage = null;
    try {
      final response = await _supabase.auth.signUp(
        email: email.trim(),
        password: password,
        data: {
          'name': name.trim(),
          'phone': phone.trim(),
          'role': role,
        },
      );

      if (response.user != null) {
        // Wait briefly for the on_auth_user_created SQL trigger to insert into public.users
        await Future.delayed(const Duration(milliseconds: 500));
        await fetchUserProfile(response.user!.id);
        _setLoading(false);
        return true;
      }
      _errorMessage = 'Registration failed. Please try again.';
      _setLoading(false);
      return false;
    } on AuthException catch (e) {
      _errorMessage = e.message;
      _setLoading(false);
      return false;
    } catch (e) {
      _errorMessage = 'Unexpected error: $e';
      _setLoading(false);
      return false;
    }
  }

  Future<bool> login({
    required String email,
    required String password,
  }) async {
    _setLoading(true);
    _errorMessage = null;
    try {
      final response = await _supabase.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );

      if (response.user != null) {
        await fetchUserProfile(response.user!.id);
        _setLoading(false);
        return true;
      }
      _errorMessage = 'Login failed.';
      _setLoading(false);
      return false;
    } on AuthException catch (e) {
      _errorMessage = e.message;
      _setLoading(false);
      return false;
    } catch (e) {
      _errorMessage = 'Unexpected error: $e';
      _setLoading(false);
      return false;
    }
  }

  Future<void> resetPassword(String email) async {
    if (email.trim().isEmpty) {
      _errorMessage = 'Please enter your email address first.';
      notifyListeners();
      return;
    }
    try {
      await _supabase.auth.resetPasswordForEmail(email.trim());
    } on AuthException catch (e) {
      _errorMessage = e.message;
      notifyListeners();
    }
  }

  Future<bool> upgradeToOwner() async {
    if (_currentUser == null) return false;
    _setLoading(true);
    _errorMessage = null;
    try {
      await _supabase.rpc('upgrade_to_owner');
      await fetchUserProfile(_currentUser!.userId);
      _setLoading(false);
      return true;
    } catch (e) {
      _errorMessage = 'Failed to upgrade role: $e';
      _setLoading(false);
      return false;
    }
  }

  Future<void> logout() async {
    await _supabase.auth.signOut();
    _currentUser = null;
    notifyListeners();
  }

  void _setLoading(bool value) {
    _isLoading = value;
    notifyListeners();
  }
}