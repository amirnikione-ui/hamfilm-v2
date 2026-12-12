import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/config.dart';
import '../core/theme.dart';
import '../providers/auth_provider.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  void _editName(BuildContext context, AuthProvider auth) {
    final ctrl = TextEditingController(text: auth.user?['name']?.toString() ?? '');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text('ویرایش نام'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(labelText: 'نام نمایشی'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('انصراف')),
          ElevatedButton(
            onPressed: () async {
              final n = ctrl.text.trim();
              if (n.isNotEmpty) {
                await auth.updateName(n);
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('ذخیره'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final user = auth.user ?? {};
    final plan = auth.myPlan;
    final rank = auth.myRank?['rank'] as Map<String, dynamic>?;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Center(
          child: Column(
            children: [
              CircleAvatar(
                radius: 44,
                backgroundColor: AppColors.card,
                backgroundImage: AssetImage(auth.selectedAvatar),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(user['name']?.toString() ?? 'کاربر',
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
                  IconButton(
                    icon: const Icon(Icons.edit_rounded, size: 18, color: AppColors.gold),
                    onPressed: () => _editName(context, auth),
                  ),
                ],
              ),
              Text(user['phone']?.toString() ?? user['username']?.toString() ?? '',
                  style: const TextStyle(color: AppColors.textSecondary)),
            ],
          ),
        ),
        const SizedBox(height: 20),
        const Text('انتخاب آواتار', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: AppConfig.avatars.map((a) {
            final sel = auth.selectedAvatar == a;
            return GestureDetector(
              onTap: () => auth.setAvatar(a),
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: sel ? AppColors.gold : AppColors.cardBorder, width: 2),
                ),
                child: CircleAvatar(radius: 24, backgroundImage: AssetImage(a)),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 24),
        Card(
          child: ListTile(
            leading: const Icon(Icons.workspace_premium_rounded, color: AppColors.gold),
            title: const Text('اشتراک من'),
            subtitle: Text(plan != null ? '${plan['name']} (${plan['durationDays']} روز)' : 'اشتراک فعالی ندارید'),
          ),
        ),
        const SizedBox(height: 8),
        Card(
          child: ListTile(
            leading: Text(rank?['icon']?.toString() ?? '🏆', style: const TextStyle(fontSize: 24)),
            title: const Text('رتبه کاربری'),
            subtitle: Text(rank != null ? '${rank['name']} • ${rank['totalHours']} ساعت' : 'تازه‌کار'),
          ),
        ),
        const SizedBox(height: 24),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.crimson,
            side: const BorderSide(color: AppColors.crimson),
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: () => auth.logout(),
          icon: const Icon(Icons.logout_rounded),
          label: const Text('خروج از حساب کاربری', style: TextStyle(fontWeight: FontWeight.w700)),
        ),
      ],
    );
  }
}
