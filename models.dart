/// সব টাকা PAISA (int)-তে। ১ টাকা = ১০০ পয়সা।
/// সব meal MILLI-MEAL (int)-এ: ১ meal = ১০০০, ০.৫ meal = ৫০০।
/// কোথাও double দিয়ে টাকার হিসাব হয় না, তাই মোট সবসময় মিলবে।

class MemberInput {
  final String id;
  final int mealsMilli;          // weighted meals × 1000 (guest সহ)
  final int activeDays;          // এই মাসে কত দিন member ছিল
  final int depositPaisa;        // এই মাসের মোট deposit
  final int carriedForwardPaisa; // আগের মাস থেকে: + advance, - due

  const MemberInput({
    required this.id,
    required this.mealsMilli,
    required this.activeDays,
    this.depositPaisa = 0,
    this.carriedForwardPaisa = 0,
  });
}

enum SplitMethod { equal, perDay, custom }

class SharedExpense {
  final int amountPaisa;
  final SplitMethod method;
  final List<String> customMemberIds; // শুধু custom method-এর জন্য

  const SharedExpense({
    required this.amountPaisa,
    this.method = SplitMethod.perDay,
    this.customMemberIds = const [],
  });
}

class MemberResult {
  final String memberId;
  final int mealsMilli;
  final int mealCostPaisa;
  final int sharedCostPaisa;
  final int depositPaisa;
  final int carriedForwardPaisa;

  const MemberResult({
    required this.memberId,
    required this.mealsMilli,
    required this.mealCostPaisa,
    required this.sharedCostPaisa,
    required this.depositPaisa,
    required this.carriedForwardPaisa,
  });

  int get totalCostPaisa => mealCostPaisa + sharedCostPaisa;

  /// + হলে refund/advance, - হলে due
  int get balancePaisa => depositPaisa + carriedForwardPaisa - totalCostPaisa;
}

class MonthResult {
  final List<MemberResult> members;
  final int totalMealsMilli;
  final int mealExpensePaisa;
  final int sharedExpensePaisa;

  /// প্রতি ১ meal-এর rate (পয়সায়, fraction সহ)। শুধু দেখানোর জন্য।
  final double mealRatePaisa;
  final List<String> warnings;

  const MonthResult({
    required this.members,
    required this.totalMealsMilli,
    required this.mealExpensePaisa,
    required this.sharedExpensePaisa,
    required this.mealRatePaisa,
    required this.warnings,
  });

  double get mealRateTaka => mealRatePaisa / 100;
}
