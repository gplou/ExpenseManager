import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:expense_manager/core/services/analytics_service.dart';
import 'package:expense_manager/core/services/app_review_service.dart';
import 'package:expense_manager/core/services/external_activity_guard.dart';
import 'package:expense_manager/core/utils/app_logger.dart';
import 'package:expense_manager/core/utils/extensions.dart';
import 'package:expense_manager/l10n/app_localizations.dart';

/// "Compartir la app": hoja del sistema con un mensaje y el enlace a la tienda.
Future<void> shareApp(BuildContext context) async {
  final l10n = AppLocalizations.of(context);
  AnalyticsService.track(AnalyticsService.shareAppTapped);
  final box = context.findRenderObject() as RenderBox?;
  try {
    await ExternalActivityGuard.run(
      () => SharePlus.instance.share(
        ShareParams(
          text: l10n.shareAppMessage(AppLinks.playStoreUrl),
          subject: l10n.shareAppSubject,
          sharePositionOrigin:
              box == null ? null : box.localToGlobal(Offset.zero) & box.size,
        ),
      ),
    );
  } catch (e) {
    AppLogger.log('[Support] shareApp error: $e');
  }
}

/// "Enviar comentarios": abre la app de correo con el destinatario, asunto y
/// la versión de la app ya rellenos. Si no hay app de correo, copia la
/// dirección al portapapeles y lo avisa.
Future<void> sendFeedback(BuildContext context) async {
  final l10n = AppLocalizations.of(context);
  AnalyticsService.track(AnalyticsService.feedbackTapped);

  var versionLine = '';
  try {
    final info = await PackageInfo.fromPlatform();
    versionLine = '${info.version} (${info.buildNumber})';
  } catch (_) {}
  final footer = '\n\n---\nApp: $versionLine\n'
      'OS: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}';

  // Query a mano: `Uri.queryParameters` codifica los espacios como '+', y
  // muchas apps de correo los muestran literalmente.
  final uri = Uri.parse(
    'mailto:${AppLinks.supportEmail}'
    '?subject=${Uri.encodeComponent(l10n.feedbackEmailSubject)}'
    '&body=${Uri.encodeComponent(footer)}',
  );

  var launched = false;
  try {
    launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (e) {
    AppLogger.log('[Support] sendFeedback error: $e');
  }
  if (launched || !context.mounted) return;

  await Clipboard.setData(const ClipboardData(text: AppLinks.supportEmail));
  if (context.mounted) {
    context.showSnackbar(l10n.feedbackNoEmailApp(AppLinks.supportEmail));
  }
}
