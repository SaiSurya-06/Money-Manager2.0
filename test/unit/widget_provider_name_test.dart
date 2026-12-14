import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/constants/app_constants.dart';

void main() {
  test('home widget is addressed by the class that exists on Android', () {
    const name = AppConstants.widgetProviderClass;
    final source = File(
        'android/app/src/main/kotlin/${name.replaceAll('.', '/')}.kt');
    expect(source.existsSync(), isTrue, reason: 'no source for $name');
    final package = name.substring(0, name.lastIndexOf('.'));
    expect(source.readAsStringSync(), contains('package $package'));
  });
}
