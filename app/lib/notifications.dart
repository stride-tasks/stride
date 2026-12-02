import 'dart:io';
import 'dart:math';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:uuid/uuid.dart';

const _applicationId = String.fromEnvironment(
  'STRIDE_APPLICATION_ID',
  defaultValue: 'org.stridetasks.stride',
);

class NotificationService {
  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static Future<void> init() async {
    const androidSettings = AndroidInitializationSettings(
      '@mipmap/ic_launcher',
    );
    const iosSettings = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );
    const macosSettings = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );

    const linuxSettings = LinuxInitializationSettings(
      defaultActionName: 'Stride',
    );

    final windowsSettings = WindowsInitializationSettings(
      appName: 'Stride',
      guid: const Uuid().v4(),
      appUserModelId: _applicationId,
    );

    final settings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
      macOS: macosSettings,
      linux: linuxSettings,
      windows: windowsSettings,
    );

    await _plugin.initialize(settings: settings);
  }

  static Future<void> show(String title, String? body) async {
    if (Platform.isAndroid) {
      await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()!
          .requestNotificationsPermission();
    }

    final androidDetails = AndroidNotificationDetails(
      'stride_background',
      'Background notifications',
      channelDescription: 'Notifications about background activities.',
      importance: Importance.max,
      priority: Priority.high,
      ticker: 'Stride background notification',
    );

    final details = NotificationDetails(
      android: androidDetails,
      iOS: const DarwinNotificationDetails(),
      macOS: const DarwinNotificationDetails(),
      linux: const LinuxNotificationDetails(),
      windows: const WindowsNotificationDetails(),
    );

    final uniqueId =
        DateTime.now().millisecondsSinceEpoch.remainder(100000) * 100 +
        Random().nextInt(100);

    await _plugin.show(
      id: uniqueId,
      title: title,
      body: body,
      notificationDetails: details,
    );
  }
}
