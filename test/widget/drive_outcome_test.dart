import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/backup/drive_backup.dart';
import 'package:money_manager/widgets/common/drive_outcome.dart';

/// What the user sees of the daily Google Drive backup.
void main() {
  Future<BuildContext> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: Scaffold(body: Text('page')))));
    return tester.element(find.text('page'));
  }

  testWidgets('newer data of another phone is a choice, and can wait', (tester) async {
    final context = await pumpPage(tester);
    final done = showDriveOutcome(context, DriveOutcome.newerOnDrive, quiet: true);
    await tester.pumpAndSettle();

    expect(find.text('Newer data on Google Drive'), findsOneWidget);
    expect(find.text('Load from Drive'), findsOneWidget);
    expect(find.text('Keep this phone'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    await done;
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('the automatic backup is silent, the one the user starts is not', (tester) async {
    final context = await pumpPage(tester);
    for (final outcome in [DriveOutcome.uploaded, DriveOutcome.nothing, DriveOutcome.failed]) {
      await showDriveOutcome(context, outcome, quiet: true);
      await tester.pump();
      expect(find.byType(SnackBar), findsNothing);
    }
    await showDriveOutcome(context, DriveOutcome.failed);
    await tester.pump();
    expect(find.textContaining('Could not reach Google Drive'), findsOneWidget);
  });
}
