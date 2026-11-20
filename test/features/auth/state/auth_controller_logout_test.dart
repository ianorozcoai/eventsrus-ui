import 'dart:async';

import 'package:eventsrus_ui/features/auth/data/auth_api.dart';
import 'package:eventsrus_ui/features/auth/state/auth_controller.dart';
import 'package:eventsrus_ui/core/storage/secure_token_storage.dart';
import 'package:eventsrus_ui/features/notifications/data/device_token_api.dart';
import 'package:flutter_test/flutter_test.dart';

// Fakes: only the members AuthController.logout touches are implemented.
class _FakeAuthApi implements AuthApi {
  bool failLogout = false;
  int logoutCalls = 0;

  @override
  Future<void> logout(String refreshToken) async {
    logoutCalls++;
    if (failLogout) throw Exception('offline');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeStorage implements SecureTokenStorage {
  bool cleared = false;
  bool failClear = false;

  @override
  Future<void> clear() async {
    if (failClear) throw Exception('keystore unavailable');
    cleared = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDeviceTokenApi implements DeviceTokenApi {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

AuthController _controller({
  required _FakeAuthApi api,
  required _FakeStorage storage,
  Future<void> Function()? unregisterPush,
  Future<void> Function()? signOutGoogle,
  Future<void> Function()? signOutBilling,
}) {
  final c = AuthController(
    authApi: api,
    storage: storage,
    deviceTokenApi: _FakeDeviceTokenApi(),
    unregisterPush: unregisterPush ?? () async {},
    signOutGoogle: signOutGoogle ?? () async {},
    signOutBilling: signOutBilling ?? () async {},
  );
  // Pretend a session is active.
  c.status = AuthStatus.authenticated;
  c.token = 'access';
  c.email = 'someone@example.com';
  return c;
}

void main() {
  test('logout signs the user out when everything works', () async {
    final api = _FakeAuthApi();
    final storage = _FakeStorage();
    final c = _controller(api: api, storage: storage);

    await c.logout();

    expect(c.status, AuthStatus.unauthenticated);
    expect(c.token, isNull);
    expect(c.email, isNull);
    expect(storage.cleared, isTrue);
  });

  test('logout still signs out when the push-token clean-up throws (iPhone without APNs token, offline Android)', () async {
    final storage = _FakeStorage();
    final c = _controller(
      api: _FakeAuthApi(),
      storage: storage,
      unregisterPush: () async => throw Exception('apns-token-not-set'),
    );

    await c.logout();

    expect(c.status, AuthStatus.unauthenticated);
    expect(storage.cleared, isTrue);
  });

  test('logout still signs out when Google sign-out and billing sign-out both fail', () async {
    final storage = _FakeStorage();
    final c = _controller(
      api: _FakeAuthApi(),
      storage: storage,
      signOutGoogle: () async => throw StateError('GoogleSignIn not initialized'),
      signOutBilling: () async => throw Exception('RevenueCat error'),
    );

    await c.logout();

    expect(c.status, AuthStatus.unauthenticated);
    expect(storage.cleared, isTrue);
  });

  test('logout still signs out when the server cannot be reached', () async {
    final api = _FakeAuthApi()..failLogout = true;
    final c = _controller(api: api, storage: _FakeStorage());
    // logout() reads the refresh token it has in memory
    c.restoreForTest(refreshToken: 'refresh');

    await c.logout();

    expect(api.logoutCalls, 1);
    expect(c.status, AuthStatus.unauthenticated);
  });

  test('logout does not wait forever on a hanging step', () async {
    final c = _controller(
      api: _FakeAuthApi(),
      storage: _FakeStorage(),
      unregisterPush: () => Completer<void>().future, // never completes
    );

    final started = DateTime.now();
    await c.logout();
    final took = DateTime.now().difference(started);

    expect(c.status, AuthStatus.unauthenticated);
    expect(took, lessThan(AuthController.logoutStepTimeout + const Duration(seconds: 3)));
  });

  test('logout still signs out when clearing the stored session fails', () async {
    final storage = _FakeStorage()..failClear = true;
    final c = _controller(api: _FakeAuthApi(), storage: storage);

    await c.logout();

    expect(c.status, AuthStatus.unauthenticated);
    expect(c.token, isNull);
  });
}
