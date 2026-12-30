import 'dart:async';

import 'package:posthog_flutter/posthog_flutter.dart';
import 'package:expense_manager/core/utils/app_logger.dart';

/// Thin wrapper around PostHog. All methods are fire-and-forget safe:
/// any PostHog error is caught and logged, never surfaced to the user.
class AnalyticsService {
  AnalyticsService._();

  // ── Event name constants ───────────────────────────────────────────────────

  static const String subscriptionStarted = 'subscription_started';
  static const String subscriptionRestored = 'subscription_restored';
  static const String freeTrialStarted = 'free_trial_started';
  static const String promoCodeRedeemed = 'promo_code_redeemed';
  static const String purchaseError = 'purchase_error';
  static const String purchaseCancelled = 'purchase_cancelled';
  static const String appOpened = 'app_opened';

  static const String transactionCreated = 'transaction_created';
  static const String transactionDeleted = 'transaction_deleted';
  static const String periodChanged = 'period_changed';
  static const String categoryFilterApplied = 'category_filter_applied';
  static const String voiceUsed = 'voice_used';
  static const String photoUsed = 'photo_used';
  static const String exportExcel = 'export_excel';
  static const String onboardingCompleted = 'onboarding_completed';
  static const String transactionsSearched = 'transactions_searched';
  static const String appLockToggled = 'app_lock_toggled';

  static const String budgetCreated = 'budget_created';
  static const String budgetEdited = 'budget_edited';
  static const String budgetDeleted = 'budget_deleted';
  static const String budgetLimitHit = 'budget_limit_hit';

  static const String backupExported = 'backup_exported';
  static const String backupImported = 'backup_imported';
  static const String recurringRemindersToggled = 'recurring_reminders_toggled';

  static const String rateAppTapped = 'rate_app_tapped';
  static const String shareAppTapped = 'share_app_tapped';
  static const String feedbackTapped = 'feedback_tapped';
  static const String reviewPromptRequested = 'review_prompt_requested';

  // ── Identity ───────────────────────────────────────────────────────────────

  /// Call after login. Sets `is_pro` as a live property so it is always
  /// up-to-date in PostHog person profiles. Fire-and-forget: returns `void`
  /// so callers don't need to await or wrap in `unawaited`.
  static void identify(
    String userId, {
    bool isPro = false,
  }) {
    unawaited(() async {
      try {
        await Posthog().identify(
          userId: userId,
          userProperties: {'is_pro': isPro},
        );
      } catch (e) {
        AppLogger.log('[Analytics] identify error: $e');
      }
    }());
  }

  /// Call after logout to disassociate subsequent events from the user.
  static void reset() {
    unawaited(() async {
      try {
        await Posthog().reset();
      } catch (e) {
        AppLogger.log('[Analytics] reset error: $e');
      }
    }());
  }

  // ── Screen tracking ────────────────────────────────────────────────────────

  /// Registra una vista de pantalla. Fire-and-forget.
  ///
  /// [AnalyticsRouteObserver] cubre las navegaciones push/replace, pero
  /// cambiar de pestaña en la barra inferior no es ninguna de las dos: el
  /// shell mantiene las ramas vivas en un `IndexedStack` y solo cambia el
  /// índice. Esas pantallas tienen que anunciarse por aquí.
  static void screen(String name) {
    unawaited(() async {
      try {
        await Posthog().screen(screenName: name);
      } catch (e) {
        AppLogger.log('[Analytics] screen($name) error: $e');
      }
    }());
  }

  // ── Event tracking ─────────────────────────────────────────────────────────

  /// Track any named event with optional properties. Fire-and-forget.
  static void track(
    String event, [
    Map<String, Object>? properties,
  ]) {
    unawaited(() async {
      try {
        await Posthog().capture(
          eventName: event,
          properties: properties,
        );
      } catch (e) {
        AppLogger.log('[Analytics] track($event) error: $e');
      }
    }());
  }
}
