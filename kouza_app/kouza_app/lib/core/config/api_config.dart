import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;

/// Backend API configuration for AgriSmart AI RAG Assistant.
/// Security: Gemini API keys are stored ONLY on the Python backend (.env),
/// NEVER in Flutter source code.
class ApiConfig {
  /// Compile-time override:
  /// flutter run --dart-define=RAG_API_BASE_URL=http://192.168.1.22:8000
  static const String _envBaseUrl = String.fromEnvironment('RAG_API_BASE_URL');

  /// Default base URL for Android Emulator accessing Windows host.
  static const String androidEmulatorBaseUrl = 'http://10.0.2.2:8000';

  /// Default base URL for physical Android devices on the same LAN.
  static const String physicalDeviceLanBaseUrl = 'http://192.168.1.22:8000';

  /// Default base URL for Windows desktop or Web local testing.
  static const String desktopLocalBaseUrl = 'http://127.0.0.1:8000';

  /// Resolves the active base URL cleanly by platform or --dart-define.
  static String get baseUrl {
    if (_envBaseUrl.isNotEmpty) {
      return _envBaseUrl.endsWith('/')
          ? _envBaseUrl.substring(0, _envBaseUrl.length - 1)
          : _envBaseUrl;
    }
    if (kIsWeb) {
      return desktopLocalBaseUrl;
    }
    if (Platform.isAndroid) {
      return androidEmulatorBaseUrl;
    }
    return desktopLocalBaseUrl;
  }

  static Uri get ragAskUri => Uri.parse('$baseUrl/api/v1/rag/ask');
  static Uri get healthUri => Uri.parse('$baseUrl/health');
}
