import 'dart:async';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fud_core/fud_core.dart';
import '../data/biker_auth_repository.dart';
import '../../online/domain/biker_background_dispatch.dart';

enum BikerAuthStage {
  loading,
  unauthenticated,
  locked,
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
    this.rememberedEmail,
    this.otpSentToEmail,
    this.otpResendSecondsRemaining = 0,
    this.pinLoginEmail,
    this.statusMessage,
    this.errorMessage,
    this.suspensionReason,
  });

  final BikerAuthStage stage;
  final FudUser? user;
  final bool isSubmitting;
  final String? rememberedEmail;
  final String? otpSentToEmail;
  final int otpResendSecondsRemaining;
  final String? pinLoginEmail;
  final String? statusMessage;
  final String? errorMessage;
  final String? suspensionReason;

  BikerAuthState copyWith({
    BikerAuthStage? stage,
    FudUser? user,
    bool? isSubmitting,
    String? rememberedEmail,
    String? otpSentToEmail,
    int? otpResendSecondsRemaining,
    String? pinLoginEmail,
    String? statusMessage,
    String? errorMessage,
    String? suspensionReason,
    bool clearOtp = false,
    bool clearPinEmail = false,
    bool clearStatus = false,
    bool clearError = false,
  }) {
    return BikerAuthState(
      stage: stage ?? this.stage,
      user: user ?? this.user,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      rememberedEmail: rememberedEmail ?? this.rememberedEmail,
      otpSentToEmail: clearOtp ? null : (otpSentToEmail ?? this.otpSentToEmail),
      otpResendSecondsRemaining:
          clearOtp ? 0 : (otpResendSecondsRemaining ?? this.otpResendSecondsRemaining),
      pinLoginEmail: clearPinEmail ? null : (pinLoginEmail ?? this.pinLoginEmail),
      statusMessage: clearStatus ? null : (statusMessage ?? this.statusMessage),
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
    _realtimeSub = socketClient.realtimeChangedStream.listen((topics) {
      if (state.stage == BikerAuthStage.pendingSecurityReview &&
          (topics.contains('bikers') || topics.contains('*'))) {
        bootstrap();
      }
    });
  }

  final BikerAuthRepository repository;
  final FudSocketClient socketClient;
  StreamSubscription<String>? _suspendedSub;
  StreamSubscription<List<String>>? _realtimeSub;
  Timer? _otpResendTimer;

  static const _deviceId = 'fud-biker-mobile-device';

  void _startOtpResendCooldown(int seconds) {
    _otpResendTimer?.cancel();
    final safeSeconds = seconds > 0 ? seconds : 60;
    state = state.copyWith(otpResendSecondsRemaining: safeSeconds);
    _otpResendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final next = state.otpResendSecondsRemaining - 1;
      if (next <= 0) {
        timer.cancel();
        state = state.copyWith(otpResendSecondsRemaining: 0);
      } else {
        state = state.copyWith(otpResendSecondsRemaining: next);
      }
    });
  }

  void _stopOtpResendCooldown() {
    _otpResendTimer?.cancel();
    _otpResendTimer = null;
  }

  Future<void> bootstrap() async {
    final lastEmail = await repository.readLastEmail();
    final user = await repository.restoreSession();
    if (user == null) {
      state = BikerAuthState(
        stage: BikerAuthStage.unauthenticated,
        rememberedEmail: lastEmail,
      );
      return;
    }

    if (user.status == UserStatus.suspended) {
      unawaited(BikerBackgroundDispatch.stopOnlineWatch());
      socketClient.disconnect();
      state = BikerAuthState(
        stage: BikerAuthStage.suspended,
        user: user,
        suspensionReason: 'Suspended by FUD Security Division',
      );
      return;
    }

    // If user enabled Fingerprint/Face ID or PIN lock, show quick unlock while keeping them logged in
    final requireUnlock = await repository.shouldRequireAppUnlock(user);
    if (requireUnlock) {
      state = BikerAuthState(
        stage: BikerAuthStage.locked,
        user: user,
        rememberedEmail: user.email,
      );
      return;
    }

    _routeUser(user);
  }

  void completeQuickUnlock() {
    final user = state.user;
    if (user == null) {
      state = const BikerAuthState(stage: BikerAuthStage.unauthenticated);
      return;
    }
    _routeUser(user);
  }

  /// Smart email entry: existing accounts with a Login PIN go straight to PIN login;
  /// new accounts or accounts without a PIN receive an Email OTP automatically.
  Future<void> continueWithEmail(String email) async {
    final normalized = email.trim().toLowerCase();
    if (normalized.isEmpty) return;

    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearStatus: true,
      clearOtp: true,
      clearPinEmail: true,
    );
    try {
      final check = await repository.checkAccount(normalized);
      if (check.exists && check.hasPin) {
        state = state.copyWith(
          isSubmitting: false,
          pinLoginEmail: normalized,
          rememberedEmail: normalized,
        );
        return;
      }

      final cooldown = await repository.requestEmailOtp(email: normalized, deviceId: _deviceId);
      state = state.copyWith(
        isSubmitting: false,
        otpSentToEmail: normalized,
        rememberedEmail: normalized,
      );
      _startOtpResendCooldown(cooldown);
    } catch (e) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: _formatError(e, fallback: 'Could not check account. Check email or connection.'),
      );
    }
  }

  Future<void> loginWithPin(String email, String pin) async {
    state = state.copyWith(isSubmitting: true, clearError: true);
    try {
      final session = await repository.loginWithPin(
        email: email.trim(),
        pin: pin.trim(),
        deviceId: _deviceId,
      );
      _routeUser(session.user);
    } catch (e) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: _formatError(e, fallback: 'Incorrect Login PIN.'),
      );
    }
  }

  Future<void> requestEmailOtp(String email) async {
    final normalized = email.trim().toLowerCase();
    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
      clearStatus: true,
      clearPinEmail: true,
    );
    try {
      final cooldown = await repository.requestEmailOtp(email: normalized, deviceId: _deviceId);
      state = state.copyWith(
        isSubmitting: false,
        otpSentToEmail: normalized,
        rememberedEmail: normalized,
      );
      _startOtpResendCooldown(cooldown);
    } catch (e) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: _formatError(e, fallback: 'Could not send OTP. Check email or wait a few minutes.'),
      );
    }
  }

  Future<void> resendEmailOtp() async {
    final email = state.otpSentToEmail;
    if (email == null || state.otpResendSecondsRemaining > 0 || state.isSubmitting) return;
    state = state.copyWith(isSubmitting: true, clearError: true, clearStatus: true);
    try {
      final cooldown = await repository.requestEmailOtp(email: email, deviceId: _deviceId);
      state = state.copyWith(
        isSubmitting: false,
        statusMessage: 'A new 6-digit code was sent to $email.',
      );
      _startOtpResendCooldown(cooldown);
    } catch (e) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: _formatError(e, fallback: 'Could not resend OTP yet. Please try again shortly.'),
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
    } catch (e) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: _formatError(e, fallback: 'Invalid or expired OTP code.'),
      );
    }
  }

  void resetSignInStep() {
    _stopOtpResendCooldown();
    state = state.copyWith(
      clearOtp: true,
      clearPinEmail: true,
      clearError: true,
      clearStatus: true,
    );
  }

  void markPinConfigured() {
    final current = state.user;
    if (current != null) {
      state = state.copyWith(user: current.copyWith(hasPin: true));
    }
  }

  Future<void> signInWithGoogle() async {
    state = state.copyWith(isSubmitting: true, clearError: true);
    try {
      final session = await repository.signInWithGoogle(deviceId: _deviceId);
      _routeUser(session.user);
    } catch (e) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: _formatError(e, fallback: 'Google sign-in failed.'),
      );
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
    VehicleType vehicleType = VehicleType.motorcycle,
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
        vehicleType: vehicleType,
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
    final email = state.user?.email ?? state.rememberedEmail;
    await BikerBackgroundDispatch.stopOnlineWatch();
    socketClient.disconnect();
    await repository.logout();
    state = BikerAuthState(
      stage: BikerAuthStage.unauthenticated,
      rememberedEmail: email,
    );
  }

  void _routeUser(FudUser user) {
    _stopOtpResendCooldown();
    if (user.status == UserStatus.suspended) {
      unawaited(BikerBackgroundDispatch.stopOnlineWatch());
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
      socketClient.connect();
      state = BikerAuthState(stage: BikerAuthStage.pendingSecurityReview, user: user);
      return;
    }

    socketClient.connect();
    state = BikerAuthState(
      stage: BikerAuthStage.verifiedActive,
      user: user,
      rememberedEmail: user.email,
    );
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
    _otpResendTimer?.cancel();
    _suspendedSub?.cancel();
    _realtimeSub?.cancel();
    super.dispose();
  }
}

final bikerAuthProvider = StateNotifierProvider<BikerAuthController, BikerAuthState>((ref) {
  return BikerAuthController(
    repository: ref.watch(bikerAuthRepositoryProvider),
    socketClient: ref.watch(fudSocketClientProvider),
  );
});
