import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/notifications/push_notification_service.dart';
import '../../../core/platform/store_billing_platform.dart';
import '../../../core/storage/secure_token_storage.dart';
import '../../notifications/data/device_token_api.dart';
import '../../subscription/data/play_billing_gateway.dart';
import '../data/auth_api.dart';
import '../data/google_auth_gateway.dart';
import '../data/models/apple_auth_request.dart';
import '../data/models/auth_response.dart';
import '../data/models/google_auth_request.dart';
import '../data/models/plan_tier.dart';
import '../data/models/role.dart';
import '../data/models/signup_intent.dart';

enum AuthStatus { unknown, authenticated, unauthenticated }

class AuthController extends ChangeNotifier {
  final AuthApi _authApi;
  final SecureTokenStorage _storage;
  final DeviceTokenApi _deviceTokenApi;

  // The three platform-specific clean-up steps of [logout]. Injectable so a test can make them fail or hang;
  // the real app uses the defaults below.
  final Future<void> Function() _unregisterPush;
  final Future<void> Function() _signOutGoogle;
  final Future<void> Function() _signOutBilling;

  /// How long each clean-up step of [logout] may take before it is abandoned.
  static const logoutStepTimeout = Duration(seconds: 5);

  AuthController({
    required AuthApi authApi,
    required SecureTokenStorage storage,
    required DeviceTokenApi deviceTokenApi,
    Future<void> Function()? unregisterPush,
    Future<void> Function()? signOutGoogle,
    Future<void> Function()? signOutBilling,
    // ignore: prefer_initializing_formals
  }) : _authApi = authApi,
       // ignore: prefer_initializing_formals
       _storage = storage,
       // ignore: prefer_initializing_formals
       _deviceTokenApi = deviceTokenApi,
       _unregisterPush = unregisterPush ?? (() => PushNotificationService.instance.unregisterDevice()),
       _signOutGoogle = signOutGoogle ?? (() => GoogleAuthGateway.instance.signOut()),
       _signOutBilling = signOutBilling ??
           (() async {
             // Detach RevenueCat from this account so the next person on the phone starts clean.
             if (platformUsesStoreBilling()) {
               await RevenueCatPlayBillingGateway.instance.logOut();
             }
           });

  AuthStatus status = AuthStatus.unknown;
  String? token;
  String? _refreshToken;
  Role? role;
  SignupIntent? signupIntent;
  String? firstName;
  String? email;
  PlanTier? plan;
  DateTime? planExpiresAt;
  bool isLoading = false;
  String? errorMessage;

  Future<void> restoreSession() async {
    final session = await _storage.read();
    if (session == null) {
      status = AuthStatus.unauthenticated;
      notifyListeners();
      return;
    }

    if (!session.isExpired) {
      _applyStoredSession(session);
      status = AuthStatus.authenticated;
      notifyListeners();
      unawaited(PushNotificationService.instance.registerDevice(_deviceTokenApi));
      return;
    }

    // The short-lived access token has expired (hourly) - try the
    // long-lived refresh token before giving up and sending the user back
    // to login, so a session genuinely stays signed in across app
    // restarts the way a native app is expected to (see AuthController's
    // own PR description / the backend's RefreshTokenService).
    try {
      final response = await _authApi.refresh(session.refreshToken);
      await applyAuthResponse(response);
    } on ApiException catch (e) {
      // Only a server that actually REJECTED the refresh token (unknown /
      // revoked / logged out elsewhere) means the session is truly over.
      // No network, a timeout or a 5xx must never sign the user out: stay
      // signed in on the stored session and let ApiClient's 401 interceptor
      // refresh silently on the first real request. Users stay signed in
      // until they tap Log out, like Facebook/Messenger/Grab.
      final rejected = e.statusCode == 400 || e.statusCode == 401 || e.statusCode == 403;
      if (!rejected) {
        _applyStoredSession(session);
        status = AuthStatus.authenticated;
        notifyListeners();
        return;
      }
      await _storage.clear();
      status = AuthStatus.unauthenticated;
      notifyListeners();
    }
  }

  void _applyStoredSession(StoredSession session) {
    token = session.token;
    _refreshToken = session.refreshToken;
    role = RoleApi.fromApi(session.role);
    signupIntent = SignupIntentApi.fromApiNullable(session.signupIntent);
    firstName = session.firstName;
    email = session.email;
    plan = PlanTierApi.fromApiNullable(session.plan);
    planExpiresAt = session.planExpiresAt;
  }

  /// [intent] is the role-picker's choice ("planner" or "vendor" door) -
  /// see GoogleAuthRequest's doc comment. Passed through untouched on an
  /// existing account too, so the backend can reject a cross-door login
  /// attempt (AccountIdentityConflictException) with a clear message.
  Future<void> completeLogin(String idToken, {SignupIntent? intent}) async {
    isLoading = true;
    errorMessage = null;
    notifyListeners();

    try {
      final response = await _authApi.authenticateWithGoogle(
        GoogleAuthRequest(idToken: idToken, intent: intent?.toApi()),
      );
      await applyAuthResponse(response);
    } on ApiException catch (e) {
      isLoading = false;
      errorMessage = e.message;
      notifyListeners();
      rethrow;
    }
  }

  /// Sign in with Apple (iPhone). Same session handling and error behaviour as [completeLogin].
  Future<void> completeAppleLogin(AppleAuthRequest request) async {
    isLoading = true;
    errorMessage = null;
    notifyListeners();

    try {
      final response = await _authApi.authenticateWithApple(request);
      await applyAuthResponse(response);
    } on ApiException catch (e) {
      isLoading = false;
      errorMessage = e.message;
      notifyListeners();
      rethrow;
    }
  }

  /// Persists a fresh AuthResponse (from login or becoming a vendor) and
  /// updates in-memory state. Shared so any flow that yields a new token
  /// applies it the same way.
  Future<void> applyAuthResponse(AuthResponse response) async {
    await _storage.save(
      token: response.token,
      refreshToken: response.refreshToken,
      role: response.role.toApi(),
      expiresInSeconds: response.expiresIn,
      signupIntent: response.signupIntent?.toApi(),
      firstName: response.firstName,
      email: response.email,
      plan: response.plan?.toApi(),
      planExpiresAt: response.planExpiresAt,
    );
    token = response.token;
    _refreshToken = response.refreshToken;
    role = response.role;
    signupIntent = response.signupIntent;
    firstName = response.firstName;
    email = response.email;
    plan = response.plan;
    planExpiresAt = response.planExpiresAt;
    status = AuthStatus.authenticated;
    isLoading = false;
    notifyListeners();
    unawaited(PushNotificationService.instance.registerDevice(_deviceTokenApi));
  }

  /// Refreshes plan/expiry only (e.g. after a subscription purchase),
  /// without touching the session token.
  Future<void> applyPlanUpdate({
    required PlanTier? plan,
    DateTime? planExpiresAt,
  }) async {
    await _storage.updatePlan(
      plan: plan?.toApi(),
      planExpiresAt: planExpiresAt,
    );
    this.plan = plan;
    this.planExpiresAt = planExpiresAt;
    notifyListeners();
  }

  @visibleForTesting
  void restoreForTest({required String refreshToken}) => _refreshToken = refreshToken;

  /// Runs one logout clean-up step without ever letting it block or break the logout: a push-token lookup that
  /// throws (no APNs/FCM token, offline, no Google Play services) or hangs must not leave the user signed in.
  Future<void> _bestEffort(String name, Future<void> Function() step) async {
    try {
      await step().timeout(logoutStepTimeout);
    } catch (e) {
      debugPrint('AuthController.logout: "$name" failed or timed out, continuing. ($e)');
    }
  }

  Future<void> logout() async {
    final refreshToken = _refreshToken;
    try {
      // Every step below is best-effort: whatever happens, the local session is cleared at the end.
      await _bestEffort('unregister push', _unregisterPush);
      if (refreshToken != null) {
        // A failed revoke (offline, server hiccup) shouldn't block the user from logging out locally.
        await _bestEffort('revoke refresh token', () => _authApi.logout(refreshToken));
      }
      await _bestEffort('clear stored session', _storage.clear);
      await _bestEffort('Google sign-out', _signOutGoogle);
      await _bestEffort('billing sign-out', _signOutBilling);
    } finally {
      token = null;
      _refreshToken = null;
      role = null;
      signupIntent = null;
      firstName = null;
      email = null;
      plan = null;
      planExpiresAt = null;
      isLoading = false;
      status = AuthStatus.unauthenticated;
      notifyListeners();
    }
  }
}
