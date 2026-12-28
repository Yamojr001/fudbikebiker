import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fud_core/fud_core.dart';
import 'package:google_sign_in/google_sign_in.dart';

class BikerProfileSnapshot {
  const BikerProfileSnapshot({
    required this.id,
    required this.email,
    required this.status,
    required this.verificationStatus,
    this.fullName,
    this.phone,
    this.plateNumber,
    this.securityBadgeNo,
    this.rejectionNote,
    this.ratingAvg = 5.0,
    this.completedTripsCount = 0,
  });

  final String id;
  final String email;
  final String? fullName;
  final String? phone;
  final String status;
  final String verificationStatus;
  final String? plateNumber;
  final String? securityBadgeNo;
  final String? rejectionNote;
  final double ratingAvg;
  final int completedTripsCount;
}

class BikerAuthRepository {
  static const String _defaultGoogleServerClientId = String.fromEnvironment(
    'GOOGLE_SERVER_CLIENT_ID',
    defaultValue: '429597388480-6i36u7pesejjtj39t4qfakhr74krro63.apps.googleusercontent.com',
  );

  BikerAuthRepository({
    required this.apiClient,
    GoogleSignIn? googleSignIn,
  }) : _googleSignIn = googleSignIn ??
            GoogleSignIn(
              scopes: const ['email', 'profile'],
              serverClientId: _defaultGoogleServerClientId,
            );

  final FudApiClient apiClient;
  final GoogleSignIn _googleSignIn;

  Future<FudUser?> restoreSession() {
    return apiClient.restorePersistentSession();
  }

  Future<String?> readLastEmail() => apiClient.tokenStorage.readLastEmail();

  Future<bool> shouldRequireAppUnlock(FudUser user) async {
    final appLock = await apiClient.tokenStorage.isAppLockEnabled();
    final bioEnabled = await apiClient.tokenStorage.isBiometricEnabled();
    if (!appLock && !bioEnabled) return false;
    return bioEnabled || user.hasPin;
  }

  Future<AccountCheckResult> checkAccount(String email) {
    return apiClient.checkAccount(email);
  }

  Future<AuthSession> loginWithPin({
    required String email,
    required String pin,
    required String deviceId,
  }) {
    return apiClient.loginWithPin(email: email, pin: pin, deviceId: deviceId);
  }

  Future<BikerProfileSnapshot> fetchBikerProfile() async {
    final res = await apiClient.rawDio.get<Map<String, dynamic>>('/biker/profile');
    final data = res.data!;
    final profile = (data['profile'] as Map<String, dynamic>?) ?? const {};
    return BikerProfileSnapshot(
      id: data['id'] as String,
      email: data['email'] as String,
      fullName: data['fullName'] as String?,
      phone: data['phone'] as String?,
      status: (data['status'] as String?) ?? 'PENDING',
      verificationStatus: (profile['verificationStatus'] as String?) ?? 'UNSUBMITTED',
      plateNumber: profile['plateNumber'] as String?,
      securityBadgeNo: profile['securityBadgeNo'] as String?,
      rejectionNote: profile['rejectionNote'] as String?,
      ratingAvg: (profile['ratingAvg'] as num?)?.toDouble() ?? 5.0,
      completedTripsCount: (profile['completedTripsCount'] as int?) ?? 0,
    );
  }

  Future<int> requestEmailOtp({required String email, required String deviceId}) {
    return apiClient.requestEmailOtp(email: email, deviceId: deviceId);
  }

  Future<AuthSession> verifyEmailOtp({
    required String email,
    required String code,
    required String deviceId,
  }) {
    return apiClient.verifyEmailOtp(
      email: email,
      code: code,
      deviceId: deviceId,
      intendedRole: 'BIKER',
    );
  }

  Future<AuthSession> signInWithGoogle({required String deviceId}) async {
    final account = await _googleSignIn.signIn();
    if (account == null) throw Exception('Google sign-in was cancelled');
    final auth = await account.authentication;
    final idToken = auth.idToken;
    if (idToken == null || idToken.isEmpty) {
      throw Exception('Google ID token unavailable');
    }
    return apiClient.signInWithGoogle(
      idToken: idToken,
      deviceId: deviceId,
      intendedRole: 'BIKER',
    );
  }

  Future<String> uploadDocument({
    required Uint8List bytes,
    required String fileName,
    required String folder,
  }) async {
    final formData = FormData.fromMap({
      'file': MultipartFile.fromBytes(bytes, filename: fileName),
    });
    final res = await apiClient.rawDio.post<Map<String, dynamic>>(
      '/files/upload',
      queryParameters: {'folder': folder},
      data: formData,
      options: Options(contentType: 'multipart/form-data'),
    );
    return res.data!['fileKey'] as String;
  }

  Future<void> submitVerification({
    required String fullName,
    required String phone,
    required String plateNumber,
    required String ninNumber,
    required String ninPhotoKey,
    required String papersPhotoKey,
    VehicleType vehicleType = VehicleType.motorcycle,
    String? clearancePhotoKey,
  }) async {
    await apiClient.rawDio.post<void>(
      '/biker/verification',
      data: {
        'vehicleType': vehicleType.apiValue,
        'fullName': fullName,
        'phone': phone,
        'plateNumber': plateNumber,
        'ninNumber': ninNumber,
        'ninPhotoKey': ninPhotoKey,
        'papersPhotoKey': papersPhotoKey,
        'clearancePhotoKey': ?clearancePhotoKey,
      },
    );
  }

  Future<void> logout() async {
    try {
      await _googleSignIn.signOut();
    } catch (_) {}
    await apiClient.logout();
  }
}

final bikerAuthRepositoryProvider = Provider<BikerAuthRepository>((ref) {
  return BikerAuthRepository(apiClient: ref.watch(fudApiClientProvider));
});

final bikerProfileSnapshotProvider = FutureProvider<BikerProfileSnapshot>((ref) {
  return ref.watch(bikerAuthRepositoryProvider).fetchBikerProfile();
});
