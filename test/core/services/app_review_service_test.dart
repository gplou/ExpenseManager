import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:expense_manager/core/services/app_review_service.dart';

import '../../helpers/clock_helper.dart';
import '../../helpers/mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockInAppReview inAppReview;
  late AppReviewService service;
  final day0 = DateTime(2026, 12, 1, 10);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    inAppReview = MockInAppReview();
    when(() => inAppReview.isAvailable()).thenAnswer((_) async => true);
    when(() => inAppReview.requestReview()).thenAnswer((_) async {});
    when(() => inAppReview.openStoreListing()).thenAnswer((_) async {});
    service = AppReviewService(inAppReview);
  });

  Future<void> createTransactions(int n, DateTime at) =>
      withFixedClockAsync(at, () async {
        for (var i = 0; i < n; i++) {
          await service.onTransactionCreated();
        }
      });

  group('onTransactionCreated', () {
    test('does not prompt before the transaction threshold', () async {
      await createTransactions(1, day0);
      await createTransactions(
        AppReviewService.promptAfterTransactions - 2,
        day0.add(const Duration(days: 10)),
      );

      verifyNever(() => inAppReview.requestReview());
    });

    test('does not prompt before the minimum days have passed', () async {
      await createTransactions(
        AppReviewService.promptAfterTransactions + 3,
        day0.add(const Duration(days: AppReviewService.promptAfterDays - 1)),
      );

      verifyNever(() => inAppReview.requestReview());
    });

    test('prompts once both thresholds are met, and only once', () async {
      await createTransactions(1, day0);
      final later = day0.add(const Duration(days: AppReviewService.promptAfterDays));
      await createTransactions(AppReviewService.promptAfterTransactions - 1, later);

      verify(() => inAppReview.requestReview()).called(1);

      await createTransactions(10, later.add(const Duration(days: 30)));
      verifyNever(() => inAppReview.requestReview());
    });

    test('does not prompt (nor burn the one-time flag) when unavailable',
        () async {
      when(() => inAppReview.isAvailable()).thenAnswer((_) async => false);
      await createTransactions(1, day0);
      await createTransactions(
        AppReviewService.promptAfterTransactions,
        day0.add(const Duration(days: 5)),
      );

      verifyNever(() => inAppReview.requestReview());
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(AppReviewService.kRequestedKey), isNull);
    });

    test('swallows plugin errors', () async {
      when(() => inAppReview.requestReview()).thenThrow(Exception('boom'));
      await createTransactions(1, day0);
      await expectLater(
        createTransactions(
          AppReviewService.promptAfterTransactions,
          day0.add(const Duration(days: 5)),
        ),
        completes,
      );
    });

    test('is a no-op on iOS (no App Store listing yet)', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      await createTransactions(1, day0);
      await createTransactions(10, day0.add(const Duration(days: 10)));

      verifyNever(() => inAppReview.isAvailable());
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(AppReviewService.kCountKey), isNull);
    });
  });

  group('openStoreListing', () {
    test('returns true when the store opens', () async {
      expect(await service.openStoreListing(), isTrue);
    });

    test('returns false instead of throwing on failure', () async {
      when(() => inAppReview.openStoreListing()).thenThrow(Exception('x'));
      expect(await service.openStoreListing(), isFalse);
    });
  });
}
