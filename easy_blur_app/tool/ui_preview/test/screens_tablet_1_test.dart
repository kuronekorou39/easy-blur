import 'package:flutter/material.dart';

import 'all_screens.dart';

// ファイルを分けてあるのは、並行して実行させるため
void main() => testDevices(const {
  'iPad mini': Size(744, 1133),
  'iPad 11': Size(834, 1194),
  'iPad 13': Size(1024, 1366),
});
