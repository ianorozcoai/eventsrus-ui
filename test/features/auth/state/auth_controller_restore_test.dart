import 'package:eventsrus_ui/core/network/api_exception.dart';
import 'package:eventsrus_ui/core/storage/secure_token_storage.dart';
import 'package:eventsrus_ui/features/auth/data/auth_api.dart';
import 'package:eventsrus_ui/features/auth/data/models/auth_response.dart';
import 'package:eventsrus_ui/features/auth/state/auth_controller.dart';
import 'package:eventsrus_ui/features/notifications/data/device_token_api.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAuthApi implements AuthApi {
  ApiException? refreshError;

  @override
  Future<AuthResponse> refresh(String refreshToken) async => throw refreshError!;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeStorage implements SecureTokenStorage {
  bool cleared = false;

  // Access token already expired, so restoreSession has to try the refresh token.
  final StoredSession session = StoredSession(
    token: 'old',
    refreshToken: 'refresh',
    role: 'PLANNER',
    expiry: DateTime.now().subtract(const Duration(hours: 5)),
    email: 'someone@example.com',
  );

  @override
  Future<StoredSession?> read() async => cleared ? null : session;

  @override
  Future<void> clear() async => cleared = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDeviceTokenApi implements DeviceTokenApi {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<(AuthController, _FakeStorage)> _restore(int? statusCode) async {
  final api = _FakeAuthApi()..refreshError = ApiException(statusCode: statusCode, message: 'x');
  final storage = _FakeStorage();
  final c = AuthController(
    authApi: api,
    storage: storage,
    deviceTokenApi: _FakeDeviceTokenApi(),
    unregisterPush: () async {},
    signOutGoogle: () async {},
    signOutBilling: () async {},
  );
  await c.restoreSession();
  return (c, storage);
}

void main() {
  test('offline cold start (no network) keeps the user signed in', () async {
    final (c, storage) = await _restore(null);
    expect(c.status, AuthStatus.authenticated);
    expect(storage.cleared, isFalse);
  });

  test('server error (500) keeps the user signed in', () async {
    final (c, storage) = await _restore(500);
    expect(c.status, AuthStatus.authenticated);
    expect(storage.cleared, isFalse);
  });

  test('refresh token rejected (401) signs the user out', () async {
    final (c, storage) = await _restore(401);
    expect(c.status, AuthStatus.unauthenticated);
    expect(storage.cleared, isTrue);
  });
}
