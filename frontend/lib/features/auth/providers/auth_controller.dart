import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthChangeEvent;

import '../../../core/errors/app_exception.dart';
import '../../../core/providers.dart';
import '../../../models/store.dart';

enum AuthStatus { loading, signedOut, signedIn, profileError }

class AuthSession {
  const AuthSession(this.status, {this.profile, this.error});

  final AuthStatus status;
  final Profile? profile;
  final String? error;
}

class AuthController extends Notifier<AuthSession> {
  StreamSubscription<Object>? _sub;

  @override
  AuthSession build() {
    final repo = ref.watch(authRepositoryProvider);
    _sub?.cancel();
    _sub = repo.authChanges.listen((change) {
      switch (change.event) {
        case AuthChangeEvent.signedIn:
        case AuthChangeEvent.initialSession when change.session != null:
          if (state.status != AuthStatus.signedIn) unawaited(_loadProfile());
        case AuthChangeEvent.signedOut:
          state = const AuthSession(AuthStatus.signedOut);
        default:
          break;
      }
    });
    ref.onDispose(() => _sub?.cancel());
    if (repo.currentSession == null) return const AuthSession(AuthStatus.signedOut);
    unawaited(Future.microtask(_loadProfile));
    return const AuthSession(AuthStatus.loading);
  }

  bool _loading = false;

  Future<void> _loadProfile() async {
    if (_loading) return;
    _loading = true;
    state = const AuthSession(AuthStatus.loading);
    try {
      final profile = await ref.read(authRepositoryProvider).fetchProfile();
      state = AuthSession(AuthStatus.signedIn, profile: profile);
    } catch (e) {
      state = AuthSession(AuthStatus.profileError, error: errorMessage(e));
    } finally {
      _loading = false;
    }
  }

  Future<void> retryProfile() => _loadProfile();

  Future<void> signIn(String email, String password) async {
    await ref.read(authRepositoryProvider).signIn(email, password);
    await _loadProfile();
  }

  Future<void> signOut() async {
    await ref.read(authRepositoryProvider).signOut();
    state = const AuthSession(AuthStatus.signedOut);
  }
}

final authControllerProvider = NotifierProvider<AuthController, AuthSession>(AuthController.new);
