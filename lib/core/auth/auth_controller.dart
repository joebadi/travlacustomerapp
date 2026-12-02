import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:travla_customer_app/core/auth/secure_token_store.dart';
import 'package:travla_customer_app/core/network/api_client.dart';
import 'package:travla_customer_app/core/network/api_failure.dart';
import 'package:travla_customer_app/features/auth/data/auth_repository.dart';
import 'package:travla_customer_app/features/auth/domain/app_user.dart';

enum AuthPhase { booting, authenticated, unauthenticated, offline }

class AuthSessionState {
  const AuthSessionState({
    required this.phase,
    this.user,
    this.isSubmitting = false,
    this.errorMessage,
    this.verificationPhone,
    this.verificationChannel,
    this.verificationDestination,
  });

  const AuthSessionState.booting() : this(phase: AuthPhase.booting);

  final AuthPhase phase;
  final AppUser? user;
  final bool isSubmitting;
  final String? errorMessage;
  final String? verificationPhone;
  final String? verificationChannel;
  final String? verificationDestination;

  AuthSessionState copyWith({
    AuthPhase? phase,
    AppUser? user,
    bool? isSubmitting,
    String? errorMessage,
    String? verificationPhone,
    String? verificationChannel,
    String? verificationDestination,
    bool clearError = false,
    bool clearVerification = false,
  }) {
    return AuthSessionState(
      phase: phase ?? this.phase,
      user: user ?? this.user,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      errorMessage: clearError ? null : errorMessage ?? this.errorMessage,
      verificationPhone: clearVerification
          ? null
          : verificationPhone ?? this.verificationPhone,
      verificationChannel: clearVerification
          ? null
          : verificationChannel ?? this.verificationChannel,
      verificationDestination: clearVerification
          ? null
          : verificationDestination ?? this.verificationDestination,
    );
  }
}

final secureTokenStoreProvider = Provider<SecureTokenStore>((ref) {
  return SecureTokenStore(const FlutterSecureStorage());
});

final apiClientProvider = Provider<ApiClient>((ref) {
  return ApiClient(ref.watch(secureTokenStoreProvider));
});

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository(
    ref.watch(apiClientProvider),
    ref.watch(secureTokenStoreProvider),
  );
});

final authControllerProvider =
    NotifierProvider<AuthController, AuthSessionState>(AuthController.new);

class AuthController extends Notifier<AuthSessionState> {
  AuthRepository get _repository => ref.read(authRepositoryProvider);

  @override
  AuthSessionState build() {
    unawaited(Future<void>.microtask(_restore));
    return const AuthSessionState.booting();
  }

  Future<void> _restore() async {
    if (!await _repository.hasSession()) {
      state = const AuthSessionState(phase: AuthPhase.unauthenticated);
      return;
    }

    try {
      final user = await _repository.currentUser();
      state = AuthSessionState(phase: AuthPhase.authenticated, user: user);
    } on ApiFailure catch (failure) {
      // A connectivity failure (no HTTP status) doesn't mean the session is
      // invalid — the user just can't reach Travla. Keep the session and show a
      // "no connection" screen instead of bouncing them to login.
      if (failure.statusCode == null) {
        state = AuthSessionState(
          phase: AuthPhase.offline,
          errorMessage: failure.message,
        );
        return;
      }
      state = AuthSessionState(
        phase: AuthPhase.unauthenticated,
        errorMessage: failure.statusCode == 401 ? null : failure.message,
      );
    }
  }

  /// Quietly re-fetch the signed-in user (e.g. to pick up a feature flag an
  /// admin just changed) without touching the session phase. Failures are
  /// ignored — the current user stays as it was.
  Future<void> refreshUser() async {
    if (state.phase != AuthPhase.authenticated) return;
    try {
      final user = await _repository.currentUser();
      if (state.phase == AuthPhase.authenticated) {
        state = AuthSessionState(phase: AuthPhase.authenticated, user: user);
      }
    } catch (_) {}
  }

  /// Retry session restore — used by the offline screen's "Try again".
  Future<void> retryRestore() async {
    state = const AuthSessionState.booting();
    await _restore();
  }

  Future<void> login({required String email, required String password}) async {
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearVerification: true,
    );
    try {
      final user = await _repository.login(email: email, password: password);
      state = AuthSessionState(phase: AuthPhase.authenticated, user: user);
    } on ApiFailure catch (failure) {
      state = AuthSessionState(
        phase: AuthPhase.unauthenticated,
        errorMessage: failure.message,
        verificationPhone: failure.details['phone']?.toString(),
        verificationChannel: failure.details['delivery_channel']?.toString(),
        verificationDestination: failure.details['destination_hint']
            ?.toString(),
      );
    }
  }

  Future<void> verifyRegistrationOtp({
    required String phone,
    required String code,
  }) async {
    state = state.copyWith(isSubmitting: true, clearError: true);
    try {
      final user = await _repository.verifyOtp(phone: phone, code: code);
      state = AuthSessionState(phase: AuthPhase.authenticated, user: user);
    } on ApiFailure catch (failure) {
      state = AuthSessionState(
        phase: AuthPhase.unauthenticated,
        errorMessage: failure.message,
        verificationPhone: phone,
      );
    }
  }

  Future<void> logout() async {
    state = state.copyWith(isSubmitting: true, clearError: true);
    await _repository.logout();
    state = const AuthSessionState(phase: AuthPhase.unauthenticated);
  }

  void clearError() {
    state = state.copyWith(clearError: true);
  }

  void replaceUser(AppUser user) {
    if (state.phase != AuthPhase.authenticated) return;
    state = state.copyWith(user: user, clearError: true);
  }
}
