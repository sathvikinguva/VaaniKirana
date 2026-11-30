import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/errors/app_exception.dart';
import '../models/store.dart';
import '../services/api_service.dart';

/// Supabase Auth for identity; role/profile come from the backend (database-authoritative).
class AuthRepository {
  AuthRepository(this._auth, this._api);

  final GoTrueClient _auth;
  final ApiService _api;

  Session? get currentSession => _auth.currentSession;
  Stream<AuthState> get authChanges => _auth.onAuthStateChange;

  Future<void> signIn(String email, String password) => _guard(() => _auth.signInWithPassword(email: email, password: password));

  /// The requested role is only a hint for profile creation: the database trigger
  /// accepts customer/shopkeeper and never admin. Store access still needs approval.
  Future<bool> register({required String email, required String password, required String fullName, required String phone, required UserRole role}) async {
    final res = await _guard(() => _auth.signUp(
          email: email,
          password: password,
          data: {'full_name': fullName, 'phone': phone, 'role': role == UserRole.shopkeeper ? 'shopkeeper' : 'customer'},
        ));
    return res.session != null; // false => email confirmation required
  }

  Future<void> resetPassword(String email) => _guard(() => _auth.resetPasswordForEmail(email));

  Future<void> signOut() => _guard(() => _auth.signOut());

  Future<Profile> fetchProfile() async => Profile.fromJson(await _api.get('/api/me') as Map<String, dynamic>);

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on AuthException catch (e) {
      throw AppException(e.message, code: 'auth');
    }
  }
}
