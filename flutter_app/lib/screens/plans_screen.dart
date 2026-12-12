import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/api_client.dart';
import '../core/theme.dart';
import '../providers/auth_provider.dart';

class PlansScreen extends StatefulWidget {
  const PlansScreen({super.key});

  @override
  State<PlansScreen> createState() => _PlansScreenState();
}

class _PlansScreenState extends State<PlansScreen> {
  List<Map<String, dynamic>> _plans = [];
  bool _loading = true;
  bool _buying = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final res = await ApiClient.instance.getPlans();
    if (mounted) {
      setState(() {
        _loading = false;
        if (res.success && res.data is List) {
          _plans = List<Map<String, dynamic>>.from(
            (res.data as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)),
          );
        }
      });
    }
  }

  Future<void> _activate(String planId) async {
    setState(() => _buying = true);
    final res = await ApiClient.instance.purchasePlan(planId);
    if (!mounted) return;
    await context.read<AuthProvider>().refreshMeta();
    if (!mounted) return;
    setState(() => _buying = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.message.isNotEmpty ? res.message : 'اشتراک فعال شد'),
        backgroundColor: res.success ? AppColors.emerald : AppColors.crimson,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final myPlan = context.watch<AuthProvider>().myPlan;
    if (_loading) return const Center(child: CircularProgressIndicator());

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (myPlan != null)
            Container(
              margin: const EdgeInsets.only(bottom: 18),
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: [Color(0xFF133B2E), Color(0xFF141926)]),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.emerald),
              ),
              child: Row(
                children: [
                  const Icon(Icons.verified_rounded, color: AppColors.emerald, size: 36),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('اشتراک فعال: ${myPlan['name']}',
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                        Text(
                          '${myPlan['durationDays']} روز باقی‌مانده • تا ${myPlan['users']} نفر همزمان',
                          style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          const Text('انتخاب پلن اشتراک', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          ..._plans.map((p) {
            final features = (p['features'] as List?) ?? [];
            final isGold = p['type'] == 'gold';
            return Container(
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: isGold ? AppColors.gold : AppColors.cardBorder, width: isGold ? 1.5 : 1),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(p['name']?.toString() ?? '',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                            color: isGold ? AppColors.gold : AppColors.textPrimary,
                          )),
                      Text('${p['priceFormatted']} تومان',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.emerald)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(p['description']?.toString() ?? '',
                      style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                  const SizedBox(height: 12),
                  ...features.map((f) => Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          children: [
                            const Icon(Icons.check_circle_outline, size: 16, color: AppColors.gold),
                            const SizedBox(width: 8),
                            Text(f.toString(), style: const TextStyle(fontSize: 13)),
                          ],
                        ),
                      )),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: _buying ? null : () => _activate(p['id'].toString()),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: isGold ? AppColors.gold : AppColors.indigo,
                        foregroundColor: isGold ? Colors.black : Colors.white,
                      ),
                      child: const Text('فعال‌سازی اشتراک'),
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }
}
