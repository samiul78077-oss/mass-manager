import 'models.dart';
export 'models.dart';

/// Largest-remainder method: [total] পয়সা [weights] অনুপাতে ভাগ করে,
/// যাতে ভাগফলের যোগফল ঠিক [total]-এর সমান হয়। Tie হলে id অনুযায়ী (deterministic)।
Map<String, int> allocate(int total, Map<String, int> weights) {
  assert(total >= 0, 'total must be >= 0');
  final result = {for (final k in weights.keys) k: 0};
  final sumW = weights.values.fold<int>(0, (a, b) => a + b);
  if (sumW <= 0 || total <= 0) return result;

  final ids = weights.keys.toList()..sort();
  final rems = <String, int>{};
  var given = 0;
  for (final id in ids) {
    final prod = total * weights[id]!;
    result[id] = prod ~/ sumW;
    rems[id] = prod % sumW;
    given += result[id]!;
  }

  var left = total - given;
  ids.sort((a, b) {
    final c = rems[b]!.compareTo(rems[a]!);
    return c != 0 ? c : a.compareTo(b);
  });
  for (var i = 0; left > 0; i++, left--) {
    result[ids[i]] = result[ids[i]]! + 1;
  }
  return result;
}

/// Meal count থেকে weighted milli-meal। guest meal-ও এখানে count করুন।
int weightedMealsMilli({
  double breakfast = 0,
  double lunch = 0,
  double dinner = 0,
  double breakfastWeight = 0.5,
  double lunchWeight = 1,
  double dinnerWeight = 1,
}) {
  return (breakfast * breakfastWeight * 1000 +
          lunch * lunchWeight * 1000 +
          dinner * dinnerWeight * 1000)
      .round();
}

/// মাসের কত দিন member active ছিল (join ও leave দিন সহ)।
int activeDaysInMonth({
  required DateTime month,
  required DateTime joinDate,
  DateTime? leaveDate,
}) {
  final first = DateTime.utc(month.year, month.month, 1);
  final last = DateTime.utc(month.year, month.month + 1, 0);
  final join = DateTime.utc(joinDate.year, joinDate.month, joinDate.day);
  final start = join.isAfter(first) ? join : first;
  var end = last;
  if (leaveDate != null) {
    final leave = DateTime.utc(leaveDate.year, leaveDate.month, leaveDate.day);
    if (leave.isBefore(last)) end = leave;
  }
  if (end.isBefore(start)) return 0;
  return end.difference(start).inDays + 1;
}

MonthResult calculateMonth({
  required int mealExpensePaisa,
  required List<SharedExpense> sharedExpenses,
  required List<MemberInput> members,
}) {
  assert(members.map((m) => m.id).toSet().length == members.length,
      'duplicate member ids');
  final warnings = <String>[];

  // ---------- 1. Meal expense ----------
  final totalMeals = members.fold<int>(0, (a, m) => a + m.mealsMilli);
  Map<String, int> mealCost;
  if (totalMeals > 0) {
    mealCost = allocate(
        mealExpensePaisa, {for (final m in members) m.id: m.mealsMilli});
  } else if (mealExpensePaisa > 0) {
    // কেউ খায়নি কিন্তু বাজার হয়েছে: দিন অনুযায়ী ভাগ, আর warning
    warnings.add('zero_meals_with_expense: meal expense split by active days');
    mealCost = allocate(
        mealExpensePaisa, {for (final m in members) m.id: m.activeDays});
  } else {
    mealCost = {for (final m in members) m.id: 0};
  }

  // ---------- 2. Shared expenses (প্রতিটি আলাদা method-এ) ----------
  final shared = {for (final m in members) m.id: 0};
  final ids = members.map((m) => m.id).toSet();
  var sharedTotal = 0;

  for (final e in sharedExpenses) {
    sharedTotal += e.amountPaisa;
    Map<String, int> w;
    switch (e.method) {
      case SplitMethod.equal:
        w = {for (final m in members) m.id: m.activeDays > 0 ? 1 : 0};
        break;
      case SplitMethod.perDay:
        w = {for (final m in members) m.id: m.activeDays};
        break;
      case SplitMethod.custom:
        w = {
          for (final m in members)
            m.id: e.customMemberIds.contains(m.id) ? 1 : 0
        };
        break;
    }
    if (w.values.fold<int>(0, (a, b) => a + b) == 0) {
      warnings.add('no_eligible_members: expense split equally among all');
      w = {for (final id in ids) id: 1};
    }
    allocate(e.amountPaisa, w).forEach((id, v) => shared[id] = shared[id]! + v);
  }

  // ---------- 3. Result ----------
  final results = members
      .map((m) => MemberResult(
            memberId: m.id,
            mealsMilli: m.mealsMilli,
            mealCostPaisa: mealCost[m.id]!,
            sharedCostPaisa: shared[m.id]!,
            depositPaisa: m.depositPaisa,
            carriedForwardPaisa: m.carriedForwardPaisa,
          ))
      .toList();

  return MonthResult(
    members: results,
    totalMealsMilli: totalMeals,
    mealExpensePaisa: mealExpensePaisa,
    sharedExpensePaisa: sharedTotal,
    mealRatePaisa: totalMeals > 0 ? mealExpensePaisa * 1000 / totalMeals : 0,
    warnings: warnings,
  );
}
