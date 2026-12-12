import 'package:flutter/material.dart';
import '../core/theme.dart';
import 'home_screen.dart';
import 'music_explore_screen.dart';
import 'plans_screen.dart';
import 'profile_screen.dart';
import 'ranking_screen.dart';

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(onSwitchTab: (i) => setState(() => _index = i)),
      const MusicExploreScreen(),
      const RankingScreen(),
      const PlansScreen(),
      const ProfileScreen(),
    ];

    final titles = ['هم‌فیلم', 'موزیک', 'رتبه‌بندی', 'اشتراک‌ها', 'پروفایل'];

    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset('assets/images/logo.png', height: 26),
            const SizedBox(width: 8),
            Text(titles[_index]),
          ],
        ),
      ),
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: NavigationBar(
        backgroundColor: AppColors.surface,
        indicatorColor: AppColors.goldSoft,
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home_rounded, color: AppColors.gold), label: 'خانه'),
          NavigationDestination(icon: Icon(Icons.music_note_outlined), selectedIcon: Icon(Icons.music_note_rounded, color: AppColors.gold), label: 'موزیک'),
          NavigationDestination(icon: Icon(Icons.emoji_events_outlined), selectedIcon: Icon(Icons.emoji_events_rounded, color: AppColors.gold), label: 'رتبه‌بندی'),
          NavigationDestination(icon: Icon(Icons.workspace_premium_outlined), selectedIcon: Icon(Icons.workspace_premium_rounded, color: AppColors.gold), label: 'اشتراک'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person_rounded, color: AppColors.gold), label: 'پروفایل'),
        ],
      ),
    );
  }
}
