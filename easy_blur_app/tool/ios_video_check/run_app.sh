#!/bin/bash
# シミュレーターに入れたアプリ（app_test.dart を組み込んだもの）を、写真への許可を変えながら動かす。
# 使い方: DEVICE=<シミュレーターの ID> SAMPLES=<見本のフォルダ> run_app.sh <結果の置き場所>
set -eu
OUT=$1
APP=com.easyblur.easyBlurApp
TCC=~/Library/Developer/CoreSimulator/Devices/$DEVICE/data/Library/TCC/TCC.db
mkdir -p "$OUT"

# simctl は写真全体への許可を古い形式（auth_version=1）で記録し、iOS 26 はそれを
# 「まだ決めていない」と扱うので、記録を今の形式に直す。auth_value は 2=すべて、3=選択した写真のみ
grant_photos() {
  xcrun simctl privacy "$DEVICE" grant photos $APP
  sqlite3 "$TCC" "update access set auth_version=2, auth_value=$1
    where client='$APP' and service='kTCCServicePhotos'"
}

# 印のファイルができるたびに、設定アプリを前面に出してから戻す
switch_app() {
  while true; do
    while [ ! -f "$SAMPLES/switch_now" ]; do sleep 0.2; done
    rm "$SAMPLES/switch_now"
    sleep 1
    xcrun simctl launch "$DEVICE" com.apple.Preferences
    sleep 5
    xcrun simctl launch "$DEVICE" $APP
  done
}

switch_app &
trap 'kill $(jobs -p) 2> /dev/null || true' EXIT
for access in full limited add; do
  xcrun simctl terminate "$DEVICE" $APP 2> /dev/null || true
  xcrun simctl privacy "$DEVICE" reset all $APP
  case $access in
    full) grant_photos 2 ;;
    limited) grant_photos 3 ;;
    add)
      xcrun simctl privacy "$DEVICE" revoke photos $APP
      xcrun simctl privacy "$DEVICE" grant photos-add $APP
      ;;
  esac
  echo $access > "$SAMPLES/access"
  xcrun simctl launch "$DEVICE" $APP
  # アプリが落ちて結果が出ないときも、次の許可に進む
  for _ in $(seq 400); do
    [ -f "$SAMPLES/result_$access.json" ] && break
    sleep 1
  done
  xcrun simctl io "$DEVICE" screenshot "$OUT/$access.png" || true
  cp "$SAMPLES/result_$access.json" "$OUT/" || true
done

python3 - "$OUT" <<'PY'
import json, pathlib, sys
ok = True
for access, count in (('full', 4), ('limited', 1), ('add', 1)):
    path = pathlib.Path(sys.argv[1], f'result_{access}.json')
    result = json.loads(path.read_text()) if path.exists() else {'tests': {}}
    tests = result['tests']
    passed = len(tests) == count and all(v == 'success' for v in tests.values())
    ok &= passed
    print('OK' if passed else 'NG', access, json.dumps(result, ensure_ascii=False))
sys.exit(not ok)
PY
