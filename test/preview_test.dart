// Drives the real screens (inside the PC preview frame) the way a person
// would, and checks that the student's screen follows the sale.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vault_pos/services/demo.dart';
import 'package:vault_pos/services/services.dart';
import 'package:vault_pos/ui/customer_screen.dart';
import 'package:vault_pos/ui/preview_shell.dart';

void main() {
  testWidgets(
    'the sale runs on the vendor screen and is sent to the student screen',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final services = buildDemoServices();
      await tester.pumpWidget(PreviewShell(services: services));
      await tester.pumpAndSettle(const Duration(milliseconds: 200));

      await tester.enterText(find.byType(TextField), '0772000111');
      await tester.tap(find.text('SIGN IN'));
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      expect(find.text('CHARGE →'), findsOneWidget);

      for (final k in ['2', '5', '0', '0']) {
        await tester.tap(find.text(k).first);
        await tester.pump();
      }
      await tester.tap(find.text('CHARGE →'));
      await tester.pump(const Duration(milliseconds: 600));

      // What the till sends to the student's screen.
      expect(services.customer.view.value.phase, CustomerPhase.pay);
      // The student's screen is a separate screen, never part of this one.
      expect(find.byType(CustomerScreen), findsNothing);

      // A finger, the confirmation box, and the result.
      (services.reader as DemoReader).pressFinger('SVT00001');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Confirm Transaction'), findsOneWidget);
      await tester.tap(find.text('CONFIRM & CHARGE'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('NEW TRANSACTION'), findsOneWidget);
      expect(services.customer.view.value.phase, CustomerPhase.paid);

      // Let the sample data's pretend delays run out before the test ends.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    },
  );
}
