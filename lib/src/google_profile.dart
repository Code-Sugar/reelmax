import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

import 'api.dart';

bool get supportsGoogleProfile =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

bool _initialized = false;

Future<void> _initialize() async {
  if (_initialized) return;
  // Android identifies the app by its package and signing certificate.
  await GoogleSignIn.instance.initialize();
  _initialized = true;
}

Future<Json?> requestGoogleProfile(http.Client client) async {
  await _initialize();
  final google = GoogleSignIn.instance.authorizationClient;
  final GoogleSignInClientAuthorization grant;
  try {
    grant = await google.authorizeScopes(const [
      'openid',
      'https://www.googleapis.com/auth/userinfo.email',
      'https://www.googleapis.com/auth/userinfo.profile',
    ]);
  } on GoogleSignInException catch (e) {
    // Android AuthorizationClient can report cancellation as ApiException 16.
    if (e.code == GoogleSignInExceptionCode.canceled ||
        e.description?.startsWith('SDK reported an exception: 16:') == true) {
      return null;
    }
    rethrow;
  }

  // Keep the Google access token out of Reel Max requests and session storage.
  final response = await client
      .get(
        Uri.https('openidconnect.googleapis.com', '/v1/userinfo'),
        headers: {'Authorization': 'Bearer ${grant.accessToken}'},
      )
      .timeout(const Duration(seconds: 15));
  if (response.statusCode == 401) {
    await google.clearAuthorizationToken(accessToken: grant.accessToken);
  }
  if (response.statusCode != 200) {
    throw const ApiException(
      'Could not load your Google profile. Please retry.',
    );
  }
  final data = object(jsonDecode(utf8.decode(response.bodyBytes)));
  final id = string(data['sub']).trim();
  final email = string(data['email']).trim();
  final name = string(data['name']).trim();
  if (id.isEmpty || email.isEmpty || data['email_verified'] != true) {
    throw const ApiException(
      'Please choose a Google account with a verified email.',
    );
  }
  return {
    'accountId': id,
    'nickname': name.isEmpty ? email.split('@').first : name,
    'email': email,
    'profile': string(data['picture']),
  };
}

Future<void> signOutGoogle() async {
  try {
    await _initialize();
    await GoogleSignIn.instance.signOut();
  } on Exception {
    // Local sign-out must work even when Google Play services are unavailable.
  }
}
