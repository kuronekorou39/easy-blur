import 'package:flutter/material.dart';

import 'all_screens.dart';

// ファイルを分けてあるのは、並行して実行させるため
void main() => testDevices(const {
  'iPad 小さいウインドウ': Size(700, 500),
  'Android タブレット': Size(800, 1280),
});
