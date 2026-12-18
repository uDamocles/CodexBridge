import 'package:codex_bridge/design/bridge_theme.dart';
import 'package:codex_bridge/design_preview.dart';
import 'package:codex_bridge/models.dart';
import 'package:codex_bridge/project_page.dart';
import 'package:codex_bridge/terminal_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'Linux routes approvals to the terminal without faking local authentication',
    (tester) async {
      final controller = PreviewController();
      addTearDown(controller.dispose);
      final approval = Approval(
        id: 'linux-request',
        method: 'item/commandExecution/requestApproval',
        createdAt: DateTime.now(),
        command: 'go test ./...',
      );
      controller.runtime('preview::two')!.approvals = [approval];
      var resolved = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: bridgeTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => ApprovalPanel(
                    controller: controller,
                    projectId: 'preview::two',
                    approval: approval,
                    onResolve:
                        ({
                          decision,
                          answers,
                          permissions,
                          scope = 'turn',
                        }) async {
                          resolved++;
                        },
                  ),
                ),
                child: const Text('Open approval'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open approval'));
      await tester.pumpAndSettle();
      expect(find.text('Autoriser une fois'), findsNothing);
      expect(find.textContaining('La confirmation locale'), findsOneWidget);
      await tester.tap(find.text('Commandes / · Terminal Codex'));
      await tester.pumpAndSettle();
      expect(find.byType(CodexTerminalPage), findsOneWidget);
      expect(resolved, 0);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );
}
