import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/api_client.dart';
import '../core/theme.dart';
import '../providers/auth_provider.dart';

class RankingScreen extends StatefulWidget {
  const RankingScreen({super.key});

  @override
  State<RankingScreen> createState() => _RankingScreenState();
}

class _RankingScreenState extends State<RankingScreen> {
  List<Map<String, dynamic>> _leaderboard = [];
  List<Map<String, dynamic>> _tiers = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final res = await ApiClient.instance.getRanking();
    if (mounted) {
      setState(() {
        _loading = false;
        if (res.success && res.data is Map) {
          _leaderboard = List<Map<String, dynamic>>.from(
            ((res.data['leaderboard'] as List?) ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)),
          );
          _tiers = List<Map<String, dynamic>>.from(
            ((res.data['allRanks'] as List?) ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)),
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final myRank = context.watch<AuthProvider>().myRank;
    final rank = myRank?['rank'] as Map<String, dynamic>?;

    if (_loading) return const Center(child: CircularProgressIndicator());

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (rank != null)
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: [Color(0xFF282046), Color(0xFF141926)]),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.goldSoft),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(rank['icon']?.toString() ?? '🏆', style: const TextStyle(fontSize: 32)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('رتبه فعلی شما: ${rank['name']}',
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                            Text(
                              'جایگاه #${myRank?['position'] ?? 1} • ${rank['totalHours']} ساعت تماشا',
                              style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: ((rank['progress'] as num?)?.toDouble() ?? 0) / 100.0,
                      minHeight: 8,
                      backgroundColor: AppColors.surface,
                      color: AppColors.gold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    rank['isMaxRank'] == true
                        ? 'به بالاترین سطح رسیده‌اید!'
                        : '${rank['hoursToNext']} ساعت تا سطح ${rank['nextRank']}',
                    style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 20),
          const Text('سطوح رتبه‌بندی', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _tiers.map((t) {
                return Container(
                  margin: const EdgeInsets.only(left: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppColors.card,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.cardBorder),
                  ),
                  child: Column(
                    children: [
                      Text(t['icon']?.toString() ?? '⭐', style: const TextStyle(fontSize: 22)),
                      const SizedBox(height: 4),
                      Text(t['name']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                      Text('${t['minHours']}+ ساعت', style: const TextStyle(fontSize: 10, color: AppColors.textSecondary)),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 20),
          const Text('جدول برترین‌ها', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          if (_leaderboard.isEmpty)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Center(child: Text('هنوز کاربری در جدول نیست', style: TextStyle(color: AppColors.textSecondary))),
            )
          else
            ..._leaderboard.map((u) => Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: AppColors.surface,
                      child: Text('#${u['position']}', style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.gold)),
                    ),
                    title: Text(u['displayName']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${u['rankIcon'] ?? ''} ${u['rankName'] ?? ''}',
                        style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                    trailing: Text('${u['totalHours']} ساعت', style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                )),
        ],
      ),
    );
  }
}
