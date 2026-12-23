import 'dart:async';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fud_core/fud_core.dart';
import '../data/biker_auth_repository.dart';

enum BikerAuthStage {
  loading,
  unauthenticated,
  needsOnboarding,
  pendingSecurityReview,
  suspended,
  verifiedActive,
}

class BikerAuthState {
  const BikerAuthState({
    required this.stage,
    this.user,
    this.isSubmitting = false,
    this.otpSentToEmail,
    this.errorMessage,
    this.suspensionReason,
  });

  final BikerAuthStage stage;
  final FudUser? user;
  final bool isSubmitting;
  final String? otpSentToEmail;
  final String? errorMessage;
  final String? suspensionReason;

  BikerAuthState copyWith({
    BikerAuthStage? stage,
    FudUser? user,
    bool? isSubmitting,
    String? otpSentToEmail,
    String? errorMessage,
    String? suspensionReason,
    bool clearError = false,
  }) {
    return BikerAuthState(
      stage: stage ?? this.stage,
      user: user ?? this.user,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      otpSentToEmail: otpSentToEmail ?? this.otpSentToEmail,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      suspensionReason: suspensionReason ?? this.suspensionReason,
    );
  }
}

class BikerAuthController extends StateNotifier<BikerAuthState> {
  BikerAuthController({
    required this.repository,
    required this.socketClient,
  }) : super(const BikerAuthState(stage: BikerAuthStage.loading)) {
    // Immediate lockout when FUD Security suspends a biker mid-shift
    _suspendedSub = socketClient.suspendedStream.listen((reason) {
      state = BikerAuthState(
        stage: BikerAuthStage.suspended,
        user: state.user,
        suspensionReason: reason,
      );
    });
  }

  final BikerAuthRepository repository;
  final FudSocketClient socketClient;
  StreamSubscription<String>? _suspendedSub;

  static const _deviceId = 'fud-biker-mobile-device';

  Future<void> bootstrap() async {
    final user = await repository.restoreSession();
    if (user == null) {
      state = const BikerAuthState(stage: BikerAuthStage.unauthenticated);
      return;
    }
    _routeUser(user);
  }

  Future<void> requestEmailOtp(String email) async {
    state = state.copyWith(isSubmitting: true, clearError: true);
    try {
      await repository.requestEmailOtp(email: email.trim(), deviceId: _deviceId);
      state = state.copyWith(
        isSubmitting: false,
        otpSentToEmail: email.trim().toLowerCase(),
      );
    } catch (e) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: _formatError(e, fallback: 'Could not send OTP. Check email or wait a few minutes.'),
      );
    }
  }

  Future<void> verifyEmailOtp(String email, String code) async {
    state = state.copyWith(isSubmitting: true, clearError: true);
    try {
      final session = await repository.verifyEmailOtp(
        email: email.trim(),
        code: code.trim(),
        deviceId: _deviceId,
      );
      _routeUser(session.user);
    } catch (_) {
      state = state.copyWith(isSubmitting: false, errorMessage: 'Invalid or expired OTP code.');
    }
  }

  Future<void> signInWithGoogle() async {
    state = state.copyWith(isSubmitting: true, clearError: true);
    try {
      final session = await repository.signInWithGoogle(deviceId: _deviceId);
      _routeUser(session.user);
    } catch (_) {
      state = state.copyWith(isSubmitting: false, errorMessage: 'Google sign-in failed.');
    }
  }

  Future<void> submitDocuments({
    required String fullName,
    required String phone,
    required String plateNumber,
    required String ninNumber,
    required Uint8List ninBytes,
    required String ninFileName,
    required Uint8List papersBytes,
    required String papersFileName,
  }) async {
    state = state.copyWith(isSubmitting: true, clearError: true);
    try {
      final ninKey = await repository.uploadDocument(
        bytes: ninBytes,
        fileName: ninFileName,
        folder: 'biker-nin',
      );
      final papersKey = await repository.uploadDocument(
        bytes: papersBytes,
        fileName: papersFileName,
        folder: 'biker-papers',
      );
      await repository.submitVerification(
        fullName: fullName,
        phone: phone,
        plateNumber: plateNumber,
        ninNumber: ninNumber,
        ninPhotoKey: ninKey,
        papersPhotoKey: papersKey,
      );
      state = state.copyWith(
        isSubmitting: false,
        stage: BikerAuthStage.pendingSecurityReview,
      );
    } catch (_) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: 'Document submission failed. Verify plate/NIN and try again.',
      );
    }
  }

  Future<void> logout() async {
    socketClient.disconnect();
    await repository.logout();
    state = const BikerAuthState(stage: BikerAuthStage.unauthenticated);
  }

  void _routeUser(FudUser user) {
    if (user.status == UserStatus.suspended) {
      socketClient.disconnect();
      state = BikerAuthState(
        stage: BikerAuthStage.suspended,
        user: user,
        suspensionReason: 'Suspended by FUD Security Division',
      );
      return;
    }

    final verif = user.bikerVerificationStatus;
    if (verif == null || verif == VerificationStatus.unsubmitted) {
      state = BikerAuthState(stage: BikerAuthStage.needsOnboarding, user: user);
      return;
    }
    if (verif != VerificationStatus.verified || user.status != UserStatus.active) {
      state = BikerAuthState(stage: BikerAuthStage.pendingSecurityReview, user: user);
      return;
    }

    socketClient.connect();
    state = BikerAuthState(stage: BikerAuthStage.verifiedActive, user: user);
  }

  String _formatError(Object error, {required String fallback}) {
    if (error is DioException) {
      final data = error.response?.data;
      if (data is Map && data['message'] != null) {
        final msg = data['message'];
        return msg is List ? msg.join(', ') : msg.toString();
      }
      if (error.type == DioExceptionType.connectionError ||
          error.type == DioExceptionType.connectionTimeout) {
        return 'Cannot reach API (${repository.apiClient.config.apiBaseUrl}). Make sure the backend is running.';
      }
    }
    return fallback;
  }

  @override
  void dispose() {
    _suspendedSub?.cancel();
    super.dispose();
  }
}

final bikerAuthProvider = StateNotifierProvider<BikerAuthController, BikerAuthState>((ref) {
  return BikerAuthController(
    repository: ref.watch(bikerAuthRepositoryProvider),
    socketClient: ref.watch(fudSocketClientProvider),
  );
});
