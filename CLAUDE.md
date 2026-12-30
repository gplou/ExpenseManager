# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Commands

> This project uses **FVM** (`fvm flutter` instead of `flutter`). `build_release.sh` already wraps it; use `fvm flutter` for manual commands.

**Run the app:**
```bash
fvm flutter run --dart-define-from-file=dart_defines.json
```

**Build:**
```bash
fvm flutter build apk --dart-define-from-file=dart_defines.json   # Android debug APK
bash build_release.sh                                              # Android release AAB
fvm flutter build ios --dart-define-from-file=dart_defines.json   # iOS
```

**Code generation** (required after modifying `@freezed` models or `@riverpod` providers):
```bash
dart run build_runner build --delete-conflicting-outputs
flutter gen-l10n   # regenerate localization from .arb files
```

**Tests:**
```bash
fvm flutter test                              # all tests
fvm flutter test test/features/transactions/  # single feature
fvm flutter test test/unit/some_test.dart     # single file
bash tool/coverage.sh                         # coverage report (lcov + per-file %)
```

**Lint:**
```bash
flutter analyze
```

## Environment Setup

All secrets are injected via `dart_defines.json` (not committed). Required keys:

```json
{
  "SUPABASE_URL": "...",
  "SUPABASE_ANON_KEY": "...",
  "GOOGLE_WEB_CLIENT_ID": "...",
  "REVENUECAT_ANDROID_KEY": "...",
  "REVENUECAT_IOS_KEY": "...",
  "POSTHOG_API_KEY": "..."
}
```

`AppConfig` (`lib/core/config/app_config.dart`) validates these at startup via `const String.fromEnvironment`.

## Architecture

### Layer Structure (per feature)

```
features/<feature>/
  data/         # repositories (Supabase, SQLite, RevenueCat)
  domain/       # @freezed models, repository contracts
  presentation/
    providers/  # Riverpod providers / AsyncNotifiers
    screens/
    widgets/
```

### State Management

Riverpod 3.x with code generation (`riverpod_annotation`):
- **Plain `Provider`** for repository singletons in `data/`
- **`@riverpod` function providers** for computed/derived state in `presentation/providers/`
- **`AsyncNotifier`** for async state with CRUD actions (e.g., `TransactionsNotifier`, `AuthNotifier`, `SubscriptionNotifier`)

Never put business logic in widgets. Widgets call notifier methods and watch providers.

### Data Layer

**Remote:** Supabase (PostgreSQL + Auth + Edge Functions). Each feature has a repository implementing a contract interface (`*_repository_contract.dart`).

**Local cache:** SQLite encrypted with SQLCipher (`sqflite_sqlcipher`). `LocalDatabase` (`lib/core/local_db/local_database.dart`) is a lazy-open singleton; the encryption key lives in `SecureStorageService`. Tables: `transactions`, `recurring_transactions`, `pending_operations`, `budgets` (schema v4).

**Offline sync:** `OfflineSyncService` runs in the background and drains `pending_operations`. `InitialSyncService` hydrates PRO users on first load. Conflict resolution is last-write-wins.

**Offline-aware pattern:** `OfflineAwareTransactionsRepository` wraps remote + local repos, falling back to SQLite when connectivity is absent.

### Error Handling

Sealed `AppFailure` hierarchy (`lib/core/errors/failures.dart`): `AuthFailure`, `NetworkFailure`, `ServerFailure`, `CacheFailure`, `ValidationFailure`, `RateLimitFailure`, `UnexpectedFailure`. Repositories return `AppFailure` subtypes — never throw raw exceptions. Presentation layer maps failures to localized UI messages.

### Navigation

GoRouter 17.x. All route names/paths are constants in `AppRoutes` (`lib/core/config/router.dart`) — never hardcode path strings inline. The router subscribes to Supabase `authStateChanges` via `_RouterRefreshNotifier` to re-evaluate redirects without rebuilding the router.

Deep links use the `expensemanager://` URI scheme (e.g., home widget actions).

### Subscription / Paywall

RevenueCat (`purchases_flutter`) manages entitlements. `SubscriptionNotifier` (`lib/features/subscription/subscription_provider.dart`) syncs RC with Supabase (promo codes, redemptions), caches status for 4 hours, and rate-limits promo attempts (3 failures → 30s cooldown). PRO gate: check the entitlement before enabling offline sync, chat, export, and removing ads.

### AI Features

The financial chat and voice transaction capture are AI-backed. Both go through a Supabase Edge Function that proxies to **Gemini 2.5 Flash Lite** (`GOOGLE_AI_KEY` set as a Supabase secret — not in `dart_defines.json`).

- **Financial chat:** `ChatRepository` → Edge Function `chat-transactions`
- **Voice parsing:** `VoiceTransactionParser` (`lib/features/transactions/data/`) → Edge Function `parse-voice-transaction`. No on-device speech-to-text: `VoiceInputGateway` (`AudioRecorderGateway`, wraps `package:record`) records raw 16kHz mono WAV, and the audio bytes are sent straight to Gemini along with the device's local date (so relative phrases like "ayer" resolve against the user's calendar day, not the server's UTC clock), which transcribes **and** extracts amount/type/category/subcategory/description/date/recurrence in one call. `ParsedVoiceTransaction.fromAiJson` parses every field defensively (Gemini has no `responseSchema`) and clamps `category` back to "Otros" if it's the *other* type's built-in category (e.g. income-only "Regalo" on an expense).
- **`VoiceCaptureNotifier`** (`presentation/providers/voice_capture_provider.dart`) is the single owner of the shared recorder: it guards against starting or stopping two captures at once (there's only one microphone), does the stop → read → size-check → parse → temp-file-cleanup sequence once for both entry points (in-screen mic button and the home-widget `QuickCaptureHost` overlay), and exposes `cancelIfRecording()` for `dispose()` hooks — safe to call unconditionally since it no-ops unless a recording is actually active. Each caller owns its own 20s max-duration `Timer` (`VoiceCaptureNotifier.maxDuration`) so its UI updates correctly on auto-stop. `start()` also takes an optional `onSilenceTimeout` callback — when given, the notifier subscribes to `VoiceInputGateway.onAmplitudeChanged` and fires it once `silenceTimeout` (2s) passes without a sample above `_silenceThresholdDb` (-35 dBFS), auto-stopping a recording once the user goes quiet instead of waiting for the full 20s cap; both entry points pass it, wired the same way as the max-duration timer (the callback calls `stopAndProcess()`).
- Rate limiting: `AiRateLimiter` (`lib/core/utils/ai_rate_limiter.dart`) allows max 7 calls/minute, shared between chat and voice (each also has its own separate server-side bucket). Client timeouts are set above the edge function's own 25s Gemini-call abort (chat: 30s, voice: 30s) so the server's own result/timeout wins the race instead of the client discarding a call that might still succeed.
- Edge functions share `supabase/functions/_shared/` (`http.ts`, `auth.ts`, `rate_limit.ts`, `gemini.ts`) for CORS, auth+PRO gating, rate-limit checks, and the Gemini fetch — don't reimplement these inline in a new function.

Photo/receipt transaction capture is **not** AI — it parses entirely on-device (no network call, no PRO-tier API cost), trading some accuracy for privacy and zero marginal cost:

- **Image parsing:** `ImageTransactionParser` runs on-device OCR via `ReceiptOcrGateway` (`lib/core/services/receipt_ocr_gateway.dart`, wraps `google_mlkit_text_recognition`) on the picked receipt photo, then applies `lib/features/transactions/data/local_nlp/` heuristics (`ReceiptAmountFinder` for the total, `CategoryMatcher` for the category from the recognized text).
- Both voice and photo remain gated behind the PRO entitlement.

### Backend security invariants

Hardened in `supabase/migrations/20261110000002_security_hardening.sql` — keep these when adding tables/functions:

- **Clients only write their own data tables** (`transactions`, `recurring_transactions`, `budgets`, `subcategories`, `custom_categories`) through owner-only RLS. `subscriptions`, `promo_code_redemptions`, `promo_codes`, `rate_limits` and `chat_user_context_cache` are written exclusively by SECURITY DEFINER RPCs or the service role; `anon` has no table privileges at all. A new table needs RLS **and** explicit minimal grants.
- **`chat_user_context_cache` is service-role only.** `chat-transactions` reads/writes it with `getServiceClient()` (`_shared/auth.ts`), always scoped by the `user.id` from `requireUser`, and validates `cache_name` against `CACHE_NAME_RE` before interpolating it into a Gemini URL. Never interpolate client-writable values into a URL that is sent with `GOOGLE_AI_KEY`.
- **`increment_rate_limit` only accepts whitelisted endpoints** and minute-aligned windows within the last hour — a new rate-limited endpoint must be added to the list inside the function.
- **RPCs that consume a rate-limit bucket must not `RAISE` on user-caused failures**: the exception rolls back the counter. `redeem_promo_code` returns the error JSON with `set_config('response.status', '400', true)` instead, which PostgREST commits and the client still receives as a `PostgrestException`.
- User text columns have length CHECKs (description ≤ 1000, category/subcategory/name ≤ 100, currency ≤ 10) and `amount > 0`. `BackupService` enforces the same caps on import; keep them in sync.
- Per-user row caps (`supabase/migrations/20261110000003_row_quotas.sql`): statement-level `enforce_user_row_quota` triggers on the user data tables (50 000 transactions, 1 000 recurring, 500 budgets, 2 000 subcategories, 500 custom categories). Abuse brake, not a product limit — a new user-writable table should get one too.
- Edge functions deployed in the project must exist in `supabase/functions/` — anything else is unreviewed attack surface and should be deleted from the project.

### Motion (micro-animations)

Shared kit in `lib/core/widgets/motion/` (import `motion.dart`): `MotionTokens` (durations/curves + `reduced(context)` for the OS "reduce motion" setting — every widget in the kit jumps to its end state then), `PressableScale` (press-down + spring release, uses a `Listener` so it never steals the child's taps), `AnimatedAmount` (count-up; `countUpOnMount`, `pulseOnChange`), `AnimatedProgressBar` (fills from 0, tweens value + colour; still a `LinearProgressIndicator` underneath), `FadeSlideIn` (staggered entrance via `Interval`, no Timers), `HighlightPulse` (one-shot pop + glow on `trigger` change), `AudioLevelWaveform` (driven by `VoiceCaptureNotifier.inputLevel`) and `RouteCoverScope` (mounted by `AppShell`: tabs live in nested navigators and can't see sheets opened on the root one, so `AnimatedAmount`/`AnimatedProgressBar`/`HighlightPulse` ask `RouteCoverScope.isCovered` and hold a change made under a sheet — e.g. the dashboard total updating on save — until the sheet closes, then animate where the user can see it). Rule: **no infinitely repeating animations in idle/listening states** — tests use `pumpAndSettle`; the waveform only moves when real amplitude samples arrive. Where it's used: dashboard hero/cells count-up + pop when a transaction is added, staggered recent list, budget bars fill/turn amber/red with a pulse on crossing 80%/100% (+ amber/red alert snackbar), bottom-nav FAB/tab press feedback, voice/photo `CaptureStatusPanel` (in `AddTransactionScreen` and the `QuickCaptureHost` overlay), AI-fill roll-up of the amount + staggered pill highlight, keypad save key turning green ✓ (`submitSucceeded`) before the sheet closes, the analysis donut sweep-in, and the chat's word-by-word `RevealText` for the newest assistant reply (full text laid out from frame one, rest transparent, so neither the bubble nor the scroll jumps; tap to show all). Timings are tuned for UX, not to match the marketing video: content must never feel delayed (entrances ≤300 ms, counters ~650 ms, the dashboard 'pop' only when a value changes within the same period — `pulseScope` — not on a period switch).

### Currency

The global currency setting (`currencyProvider`) is **display-only**: switching it changes the displayed symbol but never converts historical amounts. Every creation path (form, voice/image parsing, recurring materialization) stamps the current global currency into `transaction.currency`.

### Localization

4 locales: Spanish (`es`), English (`en`), French (`fr`), German (`de`). Source files are `.arb` in `lib/l10n/`. Run `flutter gen-l10n` to regenerate `AppLocalizations`. Category keys are stored in Spanish in the DB; translation happens at the presentation layer via `TransactionCategories`.

### Logging

Use `AppLogger.log(...)` (`lib/core/utils/app_logger.dart`) — never `debugPrint` directly (`debugPrint` prints in release builds too). `AppLogger` is silent in release and can optionally attach a Sentry breadcrumb (`sentryBreadcrumb: true`). The only exceptions are `app_logger.dart` itself and `sentry_service.dart` internals (guarded with `kDebugMode`), to avoid the logger depending on itself.

### Analytics

`AnalyticsService` (`lib/core/services/analytics_service.dart`) is a thin static wrapper over PostHog. All methods are fire-and-forget (errors are swallowed). `AnalyticsRouteObserver` (`lib/core/services/analytics_route_observer.dart`) wires GoRouter navigation to PostHog screen events automatically. Never call PostHog directly — always go through `AnalyticsService`.

### Ads

Google Mobile Ads (`google_mobile_ads: ^8.0.0`) with `app_tracking_transparency` for iOS ATT prompt. Ads are gated behind the PRO entitlement — PRO users see no ads.

### Budgets

Monthly per-category budgets (`lib/features/budgets/`). One budget per (user, category), period fixed to 'monthly' in v1, currency display-only like transactions. Repository selection mirrors transactions: FREE → `LocalBudgetsRepository` (SQLite only), PRO → `MirroredBudgetsRepository` (Supabase cloud-first, best-effort SQLite mirror, **no offline sync queue** — low-frequency CRUD fails fast). FREE gate: `kFreeBudgetLimit` (1) enforced in `BudgetsNotifier` via `FreeLimitFailure` → UI shows upgrade dialog with CTA to `/pro`. `budgetProgressProvider` computes current-month spend per category (own repo query; watches `allTransactionsProvider` only as a refresh signal). 80%/100% alerts fire once per budget+month (`BudgetAlerts`, SharedPreferences flags) from `BudgetsSection` in the dashboard.

### Home Widget

The Android 2×2 widget (`QuadWidgetProvider.kt` + `home_widget_quad.xml`) shows a month spent/balance strip plus 4 action buttons (deep links `expensemanager://widget/<action>`). `homeWidgetDataSyncProvider` (watched in MyApp) publishes **pre-formatted strings** for the current month via `HomeWidgetGateway.saveWidgetData` (keys `month_spent`/`balance`) after every CRUD/sync and clears them on logout — the native side never formats currency/numbers. Always go through `HomeWidgetGateway`, not `HomeWidget.*` directly. iOS widget: Swift source + Xcode setup guide live in `ios/ExpenseManagerWidget/` (target not created yet).

### Backup / Import

`BackupService` (`lib/features/transactions/data/backup_service.dart`): JSON full backup (transactions + recurring) and simple CSV, shared via share_plus. Import (settings) only accepts the app's own formats (v1), dedups by (day, amount, category, description) and strips ids before insert (repos assign fresh ids — avoids silent PK REPLACE on re-import). UI flow lives in `backup_flow.dart` (file_picker → parse → preview dialog → insert via `transactionsRepositoryProvider`).

### Recurring Reminders (local notifications)

`NotificationService` (`lib/core/services/notification_service.dart`) wraps flutter_local_notifications (lazy init, timezone via flutter_timezone, `inexactAllowWhileIdle` — no exact-alarm permission). `RecurringRemindersNotifier` (`recurring_reminders_provider.dart`) owns the settings toggle (default off; enabling requests the runtime permission) and `resync()` reprograms everything from the repo — called on startup (`recurringRemindersBootstrapProvider` in MyApp), after `saveWithRecurrence`/`delete` and after the recurring catch-up. Reminders fire the day before `next_occurrence` at 9:00; no BOOT_COMPLETED dependency. `resync()` never throws. Android requires core library desugaring (already enabled in `build.gradle.kts` — don't remove it).

### App Lock (biometric)

`LockGate` (`lib/core/widgets/lock_gate.dart`) is mounted in `MaterialApp.router`'s `builder` (above the Navigator) and shows an opaque overlay on launch and on resume when the lock is enabled (`appLockProvider`, SharedPreferences). Biometric/device-credential prompts go through `BiometricAuthService` (`lib/core/services/biometric_auth_service.dart`) — never call `local_auth` directly (the service is what tests override). Android requires `FlutterFragmentActivity` (already set in `MainActivity.kt`) — don't revert it to `FlutterActivity`.

### Branding (icono / splash / tienda)

Las fuentes del icono viven en `assets/branding/` (SVG maestro + PNG; **no** se empaquetan en la app — solo `assets/images/` está en `pubspec.yaml`). `flutter_launcher_icons.yaml` y `flutter_native_splash.yaml` apuntan ahí; tras cambiar un PNG, regenerar con `dart run flutter_launcher_icons` y `dart run flutter_native_splash:create`. El foreground/monochrome adaptativo va dimensionado para el `inset` del 16% que aplica el generador. El material de Play Store (icono 512, gráfico de cabecera 1024×500) **no** está en el repo: `.gitignore` excluye las imágenes salvo las que la app necesita; se genera a partir de `app_icon.png`/`splash.svg` y se guarda solo en local.

### Tutorial

`lib/features/tutorial/` contains an in-app tutorial overlay system (`TutorialOverlay`, `TutorialNotifier`, `TutorialStep`). Tutorial state is driven by `tutorial_notifier.dart` and keyed by `tutorial_keys.dart`.

### Rate / Share / Feedback

Settings has rate, share, send-feedback and view-tutorial rows. `AppReviewService` (`lib/core/services/app_review_service.dart`) wraps `in_app_review` (tests override `appReviewServiceProvider`) and holds `AppLinks` (Play Store URL, support email). Rate and share are Android-only (`AppLinks.hasStoreListing`) until the app is on the App Store. The automatic review prompt (`onTransactionCreated`, called from `AddTransactionScreen` after creating, not editing, a transaction) fires **once per install** after 5 new transactions and ≥3 days since the first one. Play policy: never ask "do you like the app?" before or around it (no review gating). Feedback goes through `mailto:` (`support_actions.dart`); falls back to copying the address.

### Code Generation Files

`*.freezed.dart` and `*.g.dart` are generated — do not edit manually. Run `build_runner` after any changes to `@freezed` data classes or `@riverpod` annotated providers/notifiers.

### Testing

Full conventions live in `test/README.md`. Key points for new tests:

- **Mocks** are centralised in `test/helpers/mocks.dart`. Add new mocks there rather than declaring one-off mocks inside test files. Call `registerCommonFallbacks()` once in `setUpAll` when using `any()` with `DateTime`/`Duration`/`Package`/maps.
- **Riverpod**: build containers with `makeContainer([overrides])` from `helpers/provider_container_helper.dart` — it auto-disposes. Override the repository provider, not the notifier.
- **SQLite**: `await useInMemoryDatabase()` in `setUp` (from `helpers/local_db_helper.dart`) opens an in-memory DB, creates the schema, and registers tear-down.
- **Supabase Edge Functions**: stub `SupabaseClient.functions.invoke(...)` via `stubFunctionInvoke()` + `okFunctionResponse()` from `helpers/supabase_function_helper.dart`. `voice_transaction_parser` and `chat_repository` go through this path (`image_transaction_parser` doesn't — it's on-device OCR).
- **Time**: production code should depend on `package:clock` and call `clock.now()` (not `DateTime.now()`). Tests pin time with `withFixedClock()` / `withFakeAsyncAndClock()` from `helpers/clock_helper.dart`.
- **Widget tests**: use `pumpWithProviders` / `pumpScreen` from `helpers/pump_app.dart` for `ProviderScope` + `MaterialApp` + l10n preloaded.

Don't hit the real network, RevenueCat, or platform channels from `test/` — those belong in `integration_test/` (E2E flows on a device/emulator against the real backend with a dedicated FREE test user; see `integration_test/README.md`). E2E flows find widgets via `TestKeys` (`lib/core/constants/test_keys.dart`) — keep those keys attached when refactoring the tagged widgets. CI runs them on an Android emulator on release tags (`.github/workflows/e2e.yml`).

**Manual "live-driven" QA plan**: `tool/qa/plan/` is a separate, non-automated test plan meant for Claude Code to execute by driving the real app on an emulator via `adb` (screenshots + taps), not by writing `integration_test` code. Start at `tool/qa/plan/00_mecanica_y_entorno.md` when asked to run it.
