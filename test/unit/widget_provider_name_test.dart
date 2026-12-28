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
    // The manifest uses relative class names, so the Gradle namespace must be that package.
    expect(File('android/app/build.gradle').readAsStringSync(), contains('namespace = "$package"'));
  });

  test('both approved application IDs are listed and the default is the new identity', () {
    final gradle = File('android/app/build.gradle').readAsStringSync();
    expect(gradle, contains('"com.saisurya.moneymanager", "com.example.money_manager"'));
    expect(gradle, contains('applicationId = releaseApplicationId'));
  });
}
