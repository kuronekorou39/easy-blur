import 'package:flutter/material.dart';

import 'all_screens.dart';

// ファイルを分けてあるのは、並行して実行させるため
void main() => testDevices(const {
  'iPhone SE': Size(375, 667),
  'iPhone 12': Size(390, 844),
  'Pixel 9a': Size(412, 923),
  'iPad 画面分割': Size(590, 834),
  'iPad 画面分割（細）': Size(320, 1024),
});
