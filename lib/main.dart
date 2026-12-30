import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'src/api.dart';
import 'src/account_state.dart';
import 'src/app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  // Start the public request before the first frame builds MaterialApp.
  final api = SkitApi(debugAssets: rootBundle);
  api.cachedGet('skit/show').ignore();
  api.startupPreview.ignore();
  final account = AccountStore(api: api)..initialize();
  runApp(ReelMaxApp(account: account));
}
