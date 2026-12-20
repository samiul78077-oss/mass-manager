import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'i18n.dart';

final supabaseProvider = Provider<SupabaseClient>((_) => Supabase.instance.client);
final langProvider = StateProvider<String>((_) => 'bn');
final themeModeProvider = StateProvider<ThemeMode>((_) => ThemeMode.system);

extension Tr on WidgetRef {
  String t(String key) => S.t(watch(langProvider), key);
  String get lang => watch(langProvider);
}

final authStateProvider = StreamProvider<AuthState>(
    (ref) => ref.watch(supabaseProvider).auth.onAuthStateChange);

/// আমি যে mess-এ আছি (একটি row = একটি mess-এ আমার membership)
class MessInfo {
  final String messId, name, inviteCode, memberId, role, displayName;
  const MessInfo({
    required this.messId,
    required this.name,
    required this.inviteCode,
    required this.memberId,
    required this.role,
    required this.displayName,
  });

  bool get isManager => role == 'manager';

  factory MessInfo.fromRow(Map<String, dynamic> r) {
    final m = r['messes'] as Map<String, dynamic>;
    return MessInfo(
      messId: m['id'] as String,
      name: m['name'] as String,
      inviteCode: m['invite_code'] as String,
      memberId: r['id'] as String,
      role: r['role'] as String,
      displayName: r['display_name'] as String,
    );
  }
}

final myMessesProvider = FutureProvider.autoDispose<List<MessInfo>>((ref) async {
  ref.watch(authStateProvider);
  final sb = ref.watch(supabaseProvider);
  final uid = sb.auth.currentUser?.id;
  if (uid == null) return [];
  final rows = await sb
      .from('members')
      .select('id, role, display_name, messes(id, name, invite_code)')
      .eq('user_id', uid)
      .eq('is_active', true);
  return rows.map<MessInfo>((r) => MessInfo.fromRow(r)).toList();
});

// ---------- মাসের হিসাব (server-এর calculate_month() থেকে) ----------

class MemberCalc {
  final String memberId, name;
  final int mealsMilli, activeDays, mealCost, shared, deposit, carried, balance;
  const MemberCalc({
    required this.memberId,
    required this.name,
    required this.mealsMilli,
    required this.activeDays,
    required this.mealCost,
    required this.shared,
    required this.deposit,
    required this.carried,
    required this.balance,
  });

  factory MemberCalc.fromJson(Map<String, dynamic> j) => MemberCalc(
        memberId: j['member_id'] as String,
        name: j['display_name'] as String,
        mealsMilli: (j['meals_milli'] as num).toInt(),
        activeDays: (j['active_days'] as num).toInt(),
        mealCost: (j['meal_cost_paisa'] as num).toInt(),
        shared: (j['shared_cost_paisa'] as num).toInt(),
        deposit: (j['deposit_paisa'] as num).toInt(),
        carried: (j['carried_forward_paisa'] as num).toInt(),
        balance: (j['balance_paisa'] as num).toInt(),
      );
}

class MonthCalc {
  final bool isLocked;
  final int totalMealsMilli, mealExpense, sharedExpense;
  final double mealRatePaisa;
  final List<String> warnings;
  final List<MemberCalc> members;
  const MonthCalc({
    required this.isLocked,
    required this.totalMealsMilli,
    required this.mealExpense,
    required this.sharedExpense,
    required this.mealRatePaisa,
    required this.warnings,
    required this.members,
  });

  int get totalExpense => mealExpense + sharedExpense;

  factory MonthCalc.fromJson(Map<String, dynamic> j) {
    final s = j['summary'] as Map<String, dynamic>;
    return MonthCalc(
      isLocked: s['is_locked'] as bool,
      totalMealsMilli: (s['total_meals_milli'] as num).toInt(),
      mealExpense: (s['meal_expense_paisa'] as num).toInt(),
      sharedExpense: (s['shared_expense_paisa'] as num).toInt(),
      mealRatePaisa: (s['meal_rate_paisa'] as num).toDouble(),
      warnings: (s['warnings'] as List).cast<String>(),
      members: (j['members'] as List)
          .map((e) => MemberCalc.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

final monthProvider = StateProvider<DateTime>((_) {
  final n = DateTime.now();
  return DateTime(n.year, n.month);
});

typedef CalcKey = ({String messId, DateTime month});

final calcProvider =
    FutureProvider.autoDispose.family<MonthCalc, CalcKey>((ref, key) async {
  final sb = ref.watch(supabaseProvider);
  final m = '${key.month.year.toString().padLeft(4, '0')}-${key.month.month.toString().padLeft(2, '0')}-01';
  final res = await sb.rpc('calculate_month', params: {'p_mess': key.messId, 'p_month': m});
  return MonthCalc.fromJson(Map<String, dynamic>.from(res as Map));
});
