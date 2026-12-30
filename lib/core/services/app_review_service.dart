import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:expense_manager/core/services/analytics_service.dart';
import 'package:expense_manager/core/services/external_activity_guard.dart';
import 'package:expense_manager/core/utils/app_logger.dart';

/// Enlaces públicos de la app (tienda, soporte). Centralizados para que
/// compartir, valorar y enviar comentarios no repitan cadenas.
abstract class AppLinks {
  static const androidPackageId = 'com.gpm.expensemanager_app';
  static const playStoreUrl =
      'https://play.google.com/store/apps/details?id=$androidPackageId';
  static const supportEmail = 'gpmarco98@gmail.com';

  /// La app aún no está publicada en App Store: valorar y compartir solo se
  /// ofrecen donde hay una ficha a la que enlazar. Al publicar en iOS, añadir
  /// el App Store id aquí y a `openStoreListing(appStoreId: ...)`.
  static bool get hasStoreListing =>
      defaultTargetPlatform == TargetPlatform.android;
}

/// Wrapper sobre `in_app_review` (los tests sustituyen
/// [appReviewServiceProvider]) más la política de cuándo pedir la valoración
/// automáticamente.
///
/// Política de Google Play: el diálogo nativo se pide sin preguntar antes
/// "¿te gusta la app?" (nada de filtrar a quién se manda a la tienda), y
/// Play aplica su propia cuota, así que [requestReview] puede no mostrar nada.
class AppReviewService {
  AppReviewService([InAppReview? inAppReview])
      : _inAppReview = inAppReview ?? InAppReview.instance;

  final InAppReview _inAppReview;

  /// Transacciones nuevas guardadas antes de pedir la valoración.
  static const promptAfterTransactions = 5;

  /// Días mínimos desde la primera transacción registrada por este contador.
  static const promptAfterDays = 3;

  static const kCountKey = 'review_prompt_tx_count_v1';
  static const kFirstSeenKey = 'review_prompt_first_seen_v1';
  static const kRequestedKey = 'review_prompt_requested_v1';

  /// Abre la ficha de la tienda (botón "Valorar la app" de Ajustes).
  /// Devuelve false si no se pudo abrir. Nunca lanza.
  Future<bool> openStoreListing() async {
    try {
      await _inAppReview.openStoreListing();
      return true;
    } catch (e) {
      AppLogger.log('[AppReview] openStoreListing error: $e');
      return false;
    }
  }

  /// Se llama tras crear (no editar) una transacción. Cuenta la acción y, la
  /// primera vez que se cumplen los umbrales, pide el diálogo nativo de
  /// valoración. Solo se pide una vez por instalación. Nunca lanza.
  Future<void> onTransactionCreated() async {
    if (!AppLinks.hasStoreListing) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(kRequestedKey) ?? false) return;

      final now = clock.now();
      final count = (prefs.getInt(kCountKey) ?? 0) + 1;
      await prefs.setInt(kCountKey, count);

      final firstSeenMs = prefs.getInt(kFirstSeenKey);
      if (firstSeenMs == null) {
        await prefs.setInt(kFirstSeenKey, now.millisecondsSinceEpoch);
        return;
      }
      final firstSeen = DateTime.fromMillisecondsSinceEpoch(firstSeenMs);
      if (count < promptAfterTransactions) return;
      if (now.difference(firstSeen) < const Duration(days: promptAfterDays)) {
        return;
      }
      if (!await _inAppReview.isAvailable()) return;

      // Se marca antes de pedirlo: si el plugin falla, no se reintenta en
      // cada transacción.
      await prefs.setBool(kRequestedKey, true);
      AnalyticsService.track(AnalyticsService.reviewPromptRequested);
      // La tarjeta de Play pausa la app y el future termina al cerrarse: sin
      // la marca, LockGate pediría biometría justo después de valorar.
      await ExternalActivityGuard.run(_inAppReview.requestReview);
    } catch (e) {
      AppLogger.log('[AppReview] onTransactionCreated error: $e');
    }
  }
}

final appReviewServiceProvider =
    Provider<AppReviewService>((ref) => AppReviewService());
