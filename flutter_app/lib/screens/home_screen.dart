import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/api_client.dart';
import '../core/theme.dart';
import '../providers/auth_provider.dart';
import 'movie_lobby_screen.dart';
import 'music_lobby_screen.dart';

class HomeScreen extends StatefulWidget {
  final void Function(int tabIndex) onSwitchTab;
  const HomeScreen({super.key, required this.onSwitchTab});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _codeCtrl = TextEditingController();
  List<Map<String, dynamic>> _activeLobbies = [];
  bool _loadingLobbies = false;
  bool _busyAction = false;

  @override
  void initState() {
    super.initState();
    _loadActiveLobbies();
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadActiveLobbies() async {
    setState(() => _loadingLobbies = true);
    final res = await ApiClient.instance.getActiveLobbies();
    if (mounted) {
      setState(() {
        _loadingLobbies = false;
        if (res.success && res.data is Map && res.data['lobbies'] is List) {
          _activeLobbies = List<Map<String, dynamic>>.from(
            (res.data['lobbies'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)),
          );
        }
      });
    }
  }

  Future<void> _createLobby(String type) async {
    setState(() => _busyAction = true);
    final res = await ApiClient.instance.createLobby(type);
    if (!mounted) return;
    setState(() => _busyAction = false);
    if (res.success && res.data is Map) {
      final code = res.data['code'].toString();
      final token = res.data['token'].toString();
      _openLobby(code, token, type);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res.message)));
    }
  }

  Future<void> _joinLobby([String? presetCode]) async {
    final code = (presetCode ?? _codeCtrl.text).trim().toUpperCase();
    if (code.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('کد لابی را وارد کنید')));
      return;
    }
    setState(() => _busyAction = true);
    final res = await ApiClient.instance.joinLobby(code);
    if (!mounted) return;
    setState(() => _busyAction = false);
    if (res.success && res.data is Map) {
      final token = res.data['token'].toString();
      final type = res.data['lobbyType']?.toString() ?? 'movie';
      _openLobby(code, token, type);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.message.isNotEmpty ? res.message : 'لابی یافت نشد'), backgroundColor: AppColors.crimson),
      );
    }
  }

  void _openLobby(String code, String token, String type) {
    Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (_) => type == 'music'
                ? MusicLobbyScreen(code: code, lobbyToken: token)
                : MovieLobbyScreen(code: code, lobbyToken: token),
          ),
        )
        .then((_) => _loadActiveLobbies());
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final userName = auth.user?['name']?.toString() ?? 'کاربر';
    final rank = auth.myRank?['rank'] as Map<String, dynamic>?;

    return RefreshIndicator(
      color: AppColors.gold,
      onRefresh: () async {
        await Future.wait([_loadActiveLobbies(), auth.refreshMeta()]);
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          // Header
          Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: AppColors.card,
                backgroundImage: AssetImage(auth.selectedAvatar),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('سلام، $userName 👋', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(
                      rank != null ? '${rank['icon'] ?? ''} رتبه: ${rank['name']} (${rank['totalHours']} ساعت)' : 'آماده تماشای گروهی!',
                      style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => widget.onSwitchTab(4),
                icon: const Icon(Icons.workspace_premium_rounded, color: AppColors.gold),
                tooltip: 'اشتراک‌ها',
              ),
            ],
          ),
          const SizedBox(height: 18),

          // Hero Card
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              gradient: const LinearGradient(
                begin: Alignment.topRight,
                end: Alignment.bottomLeft,
                colors: [Color(0xFF281F49), Color(0xFF141A29)],
              ),
              border: Border.all(color: AppColors.indigoSoft, width: 1.2),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(color: AppColors.goldSoft, borderRadius: BorderRadius.circular(20)),
                      child: const Text('سینمای آنلاین هم‌فیلم',
                          style: TextStyle(color: AppColors.gold, fontSize: 11, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text(
                  'فیلم و موزیک رو همزمان با دوستانت تجربه کن',
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, height: 1.4),
                ),
                const SizedBox(height: 6),
                const Text(
                  'لابی بساز، لینک یا فایل رو انتخاب کن، چت متنی و صوتی زنده داشته باش.',
                  style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: _busyAction ? null : () => _createLobby('movie'),
                        icon: const Icon(Icons.movie_creation_outlined, size: 20),
                        label: const Text('لابی فیلم'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: _busyAction ? null : () => _createLobby('music'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.indigo,
                          foregroundColor: Colors.white,
                        ),
                        icon: const Icon(Icons.music_note_rounded, size: 20),
                        label: const Text('لابی موزیک'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // Join by Code
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('ورود با کد لابی', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _codeCtrl,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          hintText: 'کد ۸ کاراکتری (مثلاً AB12CD34)',
                          prefixIcon: Icon(Icons.key_rounded),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    ElevatedButton(
                      onPressed: _busyAction ? null : () => _joinLobby(),
                      child: const Text('ورود'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),

          // Active Lobbies
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('لابی‌های فعال', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              TextButton.icon(
                onPressed: _loadActiveLobbies,
                icon: const Icon(Icons.refresh_rounded, size: 18, color: AppColors.gold),
                label: const Text('بروزرسانی', style: TextStyle(color: AppColors.gold)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_loadingLobbies)
            const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
          else if (_activeLobbies.isEmpty)
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.cardBorder),
              ),
              child: const Column(
                children: [
                  Icon(Icons.tv_off_rounded, size: 40, color: AppColors.textMuted),
                  SizedBox(height: 8),
                  Text('در حال حاضر لابی فعالی نیست', style: TextStyle(color: AppColors.textSecondary)),
                  SizedBox(height: 4),
                  Text('اولین لابی رو خودت بساز!', style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
                ],
              ),
            )
          else
            ..._activeLobbies.map((l) {
              final isMusic = l['lobbyType'] == 'music';
              final users = (l['users'] as List?) ?? [];
              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: isMusic ? AppColors.indigoSoft : AppColors.goldSoft,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      isMusic ? Icons.headphones_rounded : Icons.movie_rounded,
                      color: isMusic ? AppColors.indigo : AppColors.gold,
                    ),
                  ),
                  title: Text('لابی ${l['code']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text(
                    'میزبان: ${l['creater'] ?? 'کاربر'}  •  ${users.length} نفر آنلاین',
                    style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
                  ),
                  trailing: ElevatedButton(
                    onPressed: _busyAction ? null : () => _joinLobby(l['code'].toString()),
                    style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8)),
                    child: const Text('پیوستن'),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}
