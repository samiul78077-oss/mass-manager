import 'dart:math';
import 'package:mess_calc/mess_calculator.dart';
import 'package:test/test.dart';

MemberResult r(MonthResult res, String id) =>
    res.members.firstWhere((m) => m.memberId == id);

void main() {
  group('allocate', () {
    test('sum always equals total (100 / 3)', () {
      final a = allocate(100, {'a': 1000, 'b': 1000, 'c': 1000});
      expect(a, {'a': 34, 'b': 33, 'c': 33});
      expect(a.values.reduce((x, y) => x + y), 100);
    });
    test('zero weights -> all zero', () {
      expect(allocate(500, {'a': 0, 'b': 0}), {'a': 0, 'b': 0});
    });
    test('zero total -> all zero', () {
      expect(allocate(0, {'a': 5, 'b': 7}), {'a': 0, 'b': 0});
    });
  });

  group('helpers', () {
    test('weighted meals (0.5 / 1 / 1)', () {
      expect(weightedMealsMilli(breakfast: 10, lunch: 30, dinner: 28), 63000);
    });
    test('active days: joined mid-month', () {
      expect(
          activeDaysInMonth(
              month: DateTime(2026, 12, 1), joinDate: DateTime(2026, 12, 11)),
          21);
    });
    test('active days: left mid-month', () {
      expect(
          activeDaysInMonth(
              month: DateTime(2026, 12, 1),
              joinDate: DateTime(2026, 1, 5),
              leaveDate: DateTime(2026, 12, 10)),
          10);
    });
    test('active days: joins after the month / leap February', () {
      expect(
          activeDaysInMonth(
              month: DateTime(2026, 12, 1), joinDate: DateTime(2027, 1, 3)),
          0);
      expect(
          activeDaysInMonth(
              month: DateTime(2028, 2, 1), joinDate: DateTime(2020, 1, 1)),
          29);
    });
  });

  group('calculateMonth', () {
    test('basic month: rate ৳100, balances correct', () {
      final res = calculateMonth(
        mealExpensePaisa: 600000, // ৳6000
        sharedExpenses: [const SharedExpense(amountPaisa: 300000)], // ৳3000
        members: const [
          MemberInput(id: 'A', mealsMilli: 30000, activeDays: 30, depositPaisa: 500000),
          MemberInput(id: 'B', mealsMilli: 20000, activeDays: 30, depositPaisa: 300000),
          MemberInput(id: 'C', mealsMilli: 10000, activeDays: 30, depositPaisa: 100000),
        ],
      );
      expect(res.mealRateTaka, 100.0);
      expect(r(res, 'A').mealCostPaisa, 300000);
      expect(r(res, 'A').sharedCostPaisa, 100000);
      expect(r(res, 'A').balancePaisa, 100000);  // refund ৳1000
      expect(r(res, 'B').balancePaisa, 0);
      expect(r(res, 'C').balancePaisa, -100000); // due ৳1000
      expect(res.warnings, isEmpty);
    });

    test('member leaves mid-month: shared cost prorated by days', () {
      final res = calculateMonth(
        mealExpensePaisa: 0,
        sharedExpenses: [const SharedExpense(amountPaisa: 300000)],
        members: const [
          MemberInput(id: 'A', mealsMilli: 0, activeDays: 30),
          MemberInput(id: 'B', mealsMilli: 0, activeDays: 15),
        ],
      );
      expect(r(res, 'A').sharedCostPaisa, 200000);
      expect(r(res, 'B').sharedCostPaisa, 100000);
    });

    test('zero meals but bazar exists: split by days + warning, no crash', () {
      final res = calculateMonth(
        mealExpensePaisa: 90000,
        sharedExpenses: const [],
        members: const [
          MemberInput(id: 'A', mealsMilli: 0, activeDays: 30),
          MemberInput(id: 'B', mealsMilli: 0, activeDays: 30),
        ],
      );
      expect(res.mealRatePaisa, 0);
      expect(r(res, 'A').mealCostPaisa, 45000);
      expect(r(res, 'B').mealCostPaisa, 45000);
      expect(res.warnings, isNotEmpty);
    });

    test('everything zero: no crash', () {
      final res = calculateMonth(
        mealExpensePaisa: 0,
        sharedExpenses: const [],
        members: const [MemberInput(id: 'A', mealsMilli: 0, activeDays: 0)],
      );
      expect(r(res, 'A').balancePaisa, 0);
      expect(res.warnings, isEmpty);
    });

    test('custom split: only selected members pay', () {
      final res = calculateMonth(
        mealExpensePaisa: 0,
        sharedExpenses: const [
          SharedExpense(
              amountPaisa: 10000,
              method: SplitMethod.custom,
              customMemberIds: ['A', 'B'])
        ],
        members: const [
          MemberInput(id: 'A', mealsMilli: 0, activeDays: 30),
          MemberInput(id: 'B', mealsMilli: 0, activeDays: 30),
          MemberInput(id: 'C', mealsMilli: 0, activeDays: 30),
        ],
      );
      expect(r(res, 'A').sharedCostPaisa, 5000);
      expect(r(res, 'B').sharedCostPaisa, 5000);
      expect(r(res, 'C').sharedCostPaisa, 0);
    });

    test('equal split ignores members with 0 active days', () {
      final res = calculateMonth(
        mealExpensePaisa: 0,
        sharedExpenses: const [
          SharedExpense(amountPaisa: 1000, method: SplitMethod.equal)
        ],
        members: const [
          MemberInput(id: 'A', mealsMilli: 0, activeDays: 30),
          MemberInput(id: 'B', mealsMilli: 0, activeDays: 0),
        ],
      );
      expect(r(res, 'A').sharedCostPaisa, 1000);
      expect(r(res, 'B').sharedCostPaisa, 0);
    });

    test('carry forward: previous due is included in balance', () {
      final res = calculateMonth(
        mealExpensePaisa: 0,
        sharedExpenses: const [],
        members: const [
          MemberInput(
              id: 'A', mealsMilli: 0, activeDays: 30,
              depositPaisa: 2000, carriedForwardPaisa: -5000),
        ],
      );
      expect(r(res, 'A').balancePaisa, -3000);
    });

    test('INVARIANT: allocated totals always match expenses (500 random months)', () {
      final rng = Random(42);
      for (var i = 0; i < 500; i++) {
        final n = 1 + rng.nextInt(8);
        final members = List.generate(
          n,
          (k) => MemberInput(
            id: 'm$k',
            mealsMilli: rng.nextInt(60) * 500 + 500,
            activeDays: 1 + rng.nextInt(31),
          ),
        );
        final mealExp = rng.nextInt(2000000);
        final sharedExps = List.generate(
          1 + rng.nextInt(4),
          (_) => SharedExpense(
            amountPaisa: rng.nextInt(500000),
            method: SplitMethod.values[rng.nextInt(2)], // equal / perDay
          ),
        );
        final res = calculateMonth(
            mealExpensePaisa: mealExp,
            sharedExpenses: sharedExps,
            members: members);

        expect(res.members.fold<int>(0, (a, m) => a + m.mealCostPaisa), mealExp);
        expect(res.members.fold<int>(0, (a, m) => a + m.sharedCostPaisa),
            sharedExps.fold<int>(0, (a, e) => a + e.amountPaisa));
      }
    });
  });
}
