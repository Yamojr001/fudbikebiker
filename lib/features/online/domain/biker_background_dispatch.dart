import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:fud_core/fud_core.dart';

/// Native Android bridge for:
/// 1. Running the online dispatch foreground service so ride calls arrive even when
///    the biker is in another app or the phone is locked.
/// 2. Waking the lock screen & triggering strong repeating phone-call vibration.
class BikerBackgroundDispatch {
  static const _channel = MethodChannel('ng.edu.fud.bike/biker_dispatch');

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> startOnlineWatch({
    required String apiBaseUrl,
    required TokenStorage tokenStorage,
    required bool soundEnabled,
  }) async {
    if (!_isAndroid) return;
    try {
      final tokens = await tokenStorage.readTokens();
      if (tokens == null) return;
      await _channel.invokeMethod<void>('startOnlineWatch', {
        'apiBaseUrl': apiBaseUrl,
        'accessToken': tokens.accessToken,
        'refreshToken': tokens.refreshToken,
        'soundEnabled': soundEnabled,
      });
    } catch (_) {
      // Safely no-op in unit tests / unsupported platforms
    }
  }

  static Future<void> stopOnlineWatch() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('stopOnlineWatch');
    } catch (_) {}
  }

  static Future<void> startCallVibration() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('startCallVibration');
    } catch (_) {}
  }

  static Future<void> stopCallAlert() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('stopCallAlert');
    } catch (_) {}
  }

  /// If the native foreground service refreshed an expired access token while the phone
  /// was locked for hours, sync the rotated token pair back into Flutter's TokenStorage.
  static Future<void> syncNativeRotatedTokens(TokenStorage tokenStorage) async {
    if (!_isAndroid) return;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'consumeNativeRotatedTokens',
      );
      if (raw == null) return;
      final access = raw['accessToken']?.toString();
      final refresh = raw['refreshToken']?.toString();
      if (access != null && access.isNotEmpty && refresh != null && refresh.isNotEmpty) {
        await tokenStorage.saveTokens(
          StoredTokens(accessToken: access, refreshToken: refresh),
        );
      }
    } catch (_) {}
  }
}
