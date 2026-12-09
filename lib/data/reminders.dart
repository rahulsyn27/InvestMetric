import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../core/money.dart';
import '../logic/upcoming_events.dart';

/// Phone reminders for the next 30 days of events (maturities, SIPs, EMIs,
/// premiums, payouts, tax dates), at 9 am on the day. Rebuilt whenever the
/// data changes; nothing leaves the phone.
class Reminders {
  Reminders._();
  static final instance = Reminders._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  Future<bool> _init() async {
    if (_ready) return true;
    if (kIsWeb) return false;
    try {
      tzdata.initializeTimeZones();
      tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
      );
      _ready = true;
    } catch (e) {
      debugPrint('Reminders unavailable: $e');
    }
    return _ready;
  }

  /// Asks Android 13+ for permission to show notifications.
  Future<bool> requestPermission() async {
    if (!await _init()) return false;
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    return await android?.requestNotificationsPermission() ?? true;
  }

  Future<void> cancelAll() async {
    if (!await _init()) return;
    await _plugin.cancelAll();
  }

  /// Replaces all scheduled reminders with [events] (next 30 days).
  Future<void> schedule(List<UpcomingEvent> events, DateTime now) async {
    if (!await _init()) return;
    await _plugin.cancelAll();
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'reminders',
        'Reminders',
        channelDescription: 'Maturities, SIPs, EMIs, premiums and tax dates',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      ),
    );
    var id = 0;
    for (final e in events.take(60)) {
      final at = tz.TZDateTime(
        tz.local,
        e.date.year,
        e.date.month,
        e.date.day,
        9,
      );
      if (!at.isAfter(tz.TZDateTime.from(now, tz.local))) continue;
      try {
        await _plugin.zonedSchedule(
          id: id++,
          scheduledDate: at,
          notificationDetails: details,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          title: e.title,
          body: [
            if (e.subtitle.isNotEmpty) e.subtitle,
            // Never put amounts in notifications while privacy mode is on.
            if (e.amount != null && !MoneyMask.hidden) formatInr(e.amount!),
          ].join(' · '),
        );
      } catch (err) {
        debugPrint('Couldn\'t schedule reminder: $err');
      }
    }
  }
}
