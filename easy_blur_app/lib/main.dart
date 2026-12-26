import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemChrome, DeviceOrientation, SystemUiOverlayStyle;
import 'screens/home_screen.dart';
import 'utils/editor_settings.dart';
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
      builder: (context, child) => _OrientationPolicy(child: child!),
      home: const HomeScreen(),
    );
  }
}

/// スマートフォンでは縦に固定し、タブレットでは回転に任せる。
///
/// 折りたたみ端末は開閉で画面の大きさが変わるため、起動時だけでなく
/// 変わるたびに判断する
class _OrientationPolicy extends StatefulWidget {
  final Widget child;

  const _OrientationPolicy({required this.child});

  @override
  State<_OrientationPolicy> createState() => _OrientationPolicyState();
}

class _OrientationPolicyState extends State<_OrientationPolicy> {
  /// 短辺がこれ以上の画面をタブレットとみなす（Android の sw600dp と同じ）
  static const double _tabletShortestSide = 600;

  bool? _portraitOnly;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 画面分割で割り当てが狭いときに固定しないよう、アプリの大きさではなく
    // 画面そのものの大きさで判断する。MediaQuery は変化の通知を受けるために読む
    MediaQuery.sizeOf(context);
    final display = View.of(context).display;
    final shortest = display.size.shortestSide / display.devicePixelRatio;
    if (shortest <= 0) return;
    final portraitOnly = shortest < _tabletShortestSide;
    if (portraitOnly == _portraitOnly) return;
    _portraitOnly = portraitOnly;
    SystemChrome.setPreferredOrientations([
      if (portraitOnly) DeviceOrientation.portraitUp,
    ]);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
