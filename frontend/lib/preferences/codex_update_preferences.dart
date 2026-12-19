import 'package:flutter/material.dart';

import '../bridge_controller.dart';
import '../localization/bridge_language.dart';
import 'preferences_workspace.dart';

class CodexUpdatePreferences extends StatefulWidget {
  const CodexUpdatePreferences({
    super.key,
    required this.controller,
    required this.connectionId,
  });

  final BridgeController controller;
  final String connectionId;

  @override
  State<CodexUpdatePreferences> createState() => _CodexUpdatePreferencesState();
}

class _CodexUpdatePreferencesState extends State<CodexUpdatePreferences> {
  bool submitting = false;

  Future<void> submit({bool? automatic}) async {
    setState(() => submitting = true);
    try {
      await widget.controller.updateCodex(
        widget.connectionId,
        automatic: automatic,
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.tr('Impossible de joindre le service de mise à jour.'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final status = widget.controller.codexUpdate(widget.connectionId);
      if (status == null) return const SizedBox.shrink();
      final l10n = MaterialLocalizations.of(context);
      final date = status.lastCheck;
      final checked = date == null
          ? context.tr('Jamais')
          : '${l10n.formatShortDate(date)} · ${l10n.formatTimeOfDay(TimeOfDay.fromDateTime(date), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context))}';
      final busy = submitting || status.state == 'updating';
      final error = status.state == 'failed' || status.state == 'unsupported';
      final message = switch (status.state) {
        'waiting' =>
          'En attente de la fin des tâches et de la résolution des demandes.',
        'updating' => 'Mise à jour en cours…',
        'updated' => 'Mise à jour installée.',
        'current' => 'Le serveur est à jour.',
        'unsupported' => 'Mise à jour indisponible sur cette installation.',
        'failed' => switch (status.failure) {
          'preferences' =>
            'Codex ne peut pas lire les préférences administrées de macOS.',
          'arguments' => 'La CLI Codex refuse les options de mise à jour.',
          'permission' => 'Accès refusé lors de la mise à jour de Codex.',
          'timeout' => 'Codex n’a pas répondu dans le délai prévu.',
          'installer' => 'Échec du téléchargement ou de l’exécution du programme d’installation de Codex.',
          'version' => 'Impossible de lire la version du serveur. Vérifiez que Codex est démarré.',
          'verification' => 'Impossible de confirmer la version après la mise à jour. Vérifiez que Codex est démarré.',
          'terminals' => 'Impossible de rouvrir un terminal du Bridge.',
          'storage' =>
            'Le Bridge ne peut pas enregistrer l’état de la mise à jour.',
          'command' => 'La commande de mise à jour de Codex a échoué. Vérifiez-la dans le terminal de l’hôte.',
          _ => 'Échec de la mise à jour du serveur Codex.',
        },
        _ => null,
      };
      return PreferenceSection(
        icon: Icons.system_update_alt_rounded,
        title: context.tr('Serveur Codex'),
        description:
            'Codex CLI ${status.cli.isEmpty ? "—" : status.cli} · ${context.tr("Serveur")} ${status.server.isEmpty ? "—" : status.server}',
        action: OutlinedButton.icon(
          key: const Key('codex-update-now'),
          onPressed: busy || status.state == 'waiting' ? null : () => submit(),
          icon: const Icon(Icons.download_rounded),
          label: Text(
            context.tr('Mettre à jour maintenant'),
            textAlign: TextAlign.center,
          ),
        ),
        children: [
          SwitchListTile.adaptive(
            key: const Key('codex-auto-update'),
            title: Text(context.tr('Mises à jour automatiques via le Bridge')),
            subtitle: Text(
              context.tr(
                'Toutes les 24 h, quand Codex est inactif. Le Bridge rouvre ensuite ses terminaux.',
              ),
            ),
            value: status.automatic,
            onChanged: busy ? null : (value) => submit(automatic: value),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Text(
                '${context.tr("Dernière vérification")} · $checked',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (message != null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    context.tr(message),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: error
                          ? PreferenceSection.dangerForeground(context)
                          : null,
                    ),
                  ),
                ),
            ],
          ),
        ],
      );
    },
  );
}
