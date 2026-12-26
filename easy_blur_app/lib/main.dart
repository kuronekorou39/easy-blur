import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'screens/home_screen.dart';
import 'utils/editor_settings.dart';
import 'utils/landscape_layout.dart';
import 'utils/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(EditorSettings.load());
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: AppTheme.bgPrimary,
  ));
  runApp(const EasyBlurApp());
}

class EasyBlurApp extends StatelessWidget {
  const EasyBlurApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Easy Blur',
      theme: AppTheme.darkTheme,
      debugShowCheckedModeBanner: false,
      builder: (context, child) => _StatusBarPolicy(child: child!),
      home: const HomeScreen(),
    );
  }
}

/// スマートフォンを横にしている間は、高さを映像に使うため、
/// Android の画面上端の帯（時計など）を隠す。iPhone では OS が隠す
class _StatusBarPolicy extends StatefulWidget {
  final Widget child;

  const _StatusBarPolicy({required this.child});

  @override
  State<_StatusBarPolicy> createState() => _StatusBarPolicyState();
}

class _StatusBarPolicyState extends State<_StatusBarPolicy> {
  bool _hidden = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final hide = defaultTargetPlatform == TargetPlatform.android &&
        LandscapeLayout.applies(MediaQuery.sizeOf(context));
    if (hide == _hidden) return;
    _hidden = hide;
    if (hide) {
      SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: [SystemUiOverlay.bottom],
      );
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
