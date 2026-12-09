import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/money.dart';

/// A yes/no setting kept on this phone only (not synced).
class DeviceFlag extends Notifier<bool> {
  DeviceFlag(this.key);

  final String key;

  @override
  bool build() {
    SharedPreferences.getInstance().then((p) {
      final v = p.getBool(key) ?? false;
      if (v != state) state = v;
    });
    return false;
  }

  Future<void> set(bool value) async {
    state = value;
    final p = await SharedPreferences.getInstance();
    await p.setBool(key, value);
  }
}

/// Hide rupee amounts (privacy mode).
final privacyModeProvider = NotifierProvider<DeviceFlag, bool>(
  () => _PrivacyFlag(),
);

class _PrivacyFlag extends DeviceFlag {
  _PrivacyFlag() : super('privacyMode');

  @override
  set state(bool value) {
    MoneyMask.hidden = value;
    super.state = value;
  }
}

/// Ask for fingerprint / face / screen lock when the app opens.
final appLockProvider = NotifierProvider<DeviceFlag, bool>(
  () => DeviceFlag('appLock'),
);
