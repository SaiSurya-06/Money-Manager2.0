import 'package:home_widget/home_widget.dart';

import '../constants/app_constants.dart';
import '../utils/app_logger.dart';

/// Lets the owner keep today's spend off the home-screen widget (audit v2 No. 15).
/// The Android widget reads the same key when it draws.
class WidgetPrivacy {
  static const hideKey = 'widget_hide_figures';

  static Future<bool> isHidden() async {
    try {
      return await HomeWidget.getWidgetData<bool>(hideKey, defaultValue: false) ?? false;
    } catch (e) {
      AppLogger.d('Widget privacy setting unavailable (${e.runtimeType})', tag: 'WidgetPrivacy');
      return false;
    }
  }

  /// False when the widget could not be told, for example on a device without one.
  static Future<bool> setHidden(bool hidden) async {
    try {
      final saved = await HomeWidget.saveWidgetData<bool>(hideKey, hidden);
      await HomeWidget.updateWidget(qualifiedAndroidName: AppConstants.widgetProviderClass);
      return saved ?? false;
    } catch (e) {
      AppLogger.w('Could not update the widget privacy setting', error: e.runtimeType, tag: 'WidgetPrivacy');
      return false;
    }
  }
}
