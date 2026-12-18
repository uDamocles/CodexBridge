import 'package:flutter/material.dart';

import '../models.dart';
import 'bridge_language.dart';

String approvalSummary(BuildContext context, Approval approval) {
  if (approval.reason.isNotEmpty) return approval.reason;
  if (approval.command.isNotEmpty) return approval.command;
  if (approval.fileChanges.length == 1) {
    final change = approval.fileChanges.first;
    return '${context.tr(change.actionLabel)} · ${change.path}';
  }
  if (approval.fileChanges.isNotEmpty) {
    return context.counted(
      '{n} fichiers concernés',
      approval.fileChanges.length,
    );
  }
  if (approval.grantRoot.isNotEmpty) {
    return '${context.tr('Accès en écriture')} · ${approval.grantRoot}';
  }
  return context.tr(
    approval.isQuestion
        ? 'Codex attend votre choix.'
        : 'Touchez pour examiner la demande.',
  );
}
