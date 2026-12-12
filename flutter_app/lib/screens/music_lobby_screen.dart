import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart' as ja;
import 'package:provider/provider.dart';
import '../core/api_client.dart';
import '../core/config.dart';
import '../core/lobby_socket.dart';
import '../core/theme.dart';
import '../providers/auth_provider.dart';

class MusicLobbyScreen extends StatefulWidget {
  final String code;
  final String lobbyToken;
  const MusicLobbyScreen({super.key, required this.code, required this.lobbyToken});

  @override
  State<MusicLobbyScreen> createState() => _MusicLobbyScreenState();
}

class _MusicLobbyScreenState extends State<MusicLobbyScreen> with SingleTickerProviderStateMixin {
  late LobbySocket _socket;
  late TabController _tabs;
  final ja.AudioPlayer _audio = ja.AudioPlayer();
  final _chatCtrl = TextEditingController();

  List<Map<String, dynamic>> _tracks = [];
  bool _loadingTracks = true;
  String _selectedFilter = 'trending';

  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;
  bool _playing = false;
  bool _showStickers = false;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
    final auth = context.read<AuthProvider>();

    _socket = LobbySocket();
    _socket.onMusicMeta = _handleRemoteMusicMeta;
    _socket.onSyncPlayback = (url, mode, time, play) async {
      if (url.isNotEmpty) {
        await _loadAudio(url, seekSec: time, play: play);
      }
    };
    _socket.onPlayPause = (play, time) async {
      final diff = (_pos.inMilliseconds / 1000.0 - time).abs();
      if (diff > 1.8) {
        await _audio.seek(Duration(milliseconds: (time * 1000).round()));
      }
      if (play) {
        await _audio.play();
      } else {
        await _audio.pause();
      }
    };
    _socket.onSeek = (time) async {
      await _audio.seek(Duration(milliseconds: (time * 1000).round()));
    };
    _socket.onLobbyClosed = (reason) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(reason)));
      Navigator.pop(context);
    };

    _audio.positionStream.listen((p) {
      if (mounted) setState(() => _pos = p);
    });
    _audio.durationStream.listen((d) {
      if (mounted && d != null) setState(() => _dur = d);
    });
    _audio.playingStream.listen((p) {
      if (mounted) setState(() => _playing = p);
    });

    _socket.connect(
      lobbyToken: widget.lobbyToken,
      code: widget.code,
      type: 'music',
      alias: auth.user?['name']?.toString() ?? 'کاربر',
      icon: auth.selectedAvatar,
    );

    _fetchTracks('trending');
  }

  @override
  void dispose() {
    _audio.dispose();
    _tabs.dispose();
    _chatCtrl.dispose();
    _socket.dispose();
    super.dispose();
  }

  Future<void> _fetchTracks(String kind) async {
    setState(() {
      _selectedFilter = kind;
      _loadingTracks = true;
    });
    final res = await ApiClient.instance.getMusicList(kind);
    if (mounted) {
      setState(() {
        _loadingTracks = false;
        if (res.success && res.data is Map && res.data['musics'] is List) {
          _tracks = List<Map<String, dynamic>>.from(
            (res.data['musics'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)),
          );
        }
      });
    }
  }

  Future<void> _handleRemoteMusicMeta(Map<String, dynamic> meta) async {
    final url = meta['audioUrl']?.toString() ?? '';
    if (url.isNotEmpty) {
      await _loadAudio(url, seekSec: 0, play: true);
    }
  }

  Future<void> _loadAudio(String url, {double seekSec = 0, bool play = false}) async {
    try {
      await _audio.setUrl(url);
      if (seekSec > 0) {
        await _audio.seek(Duration(milliseconds: (seekSec * 1000).round()));
      }
      if (play) {
        await _audio.play();
      }
    } catch (_) {}
  }

  void _selectTrack(Map<String, dynamic> track) {
    final id = track['id']?.toString() ?? '';
    if (id.isNotEmpty) ApiClient.instance.playMusic(id);
    _socket.sendMusicMetadata(track);
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: _socket,
      child: Consumer<LobbySocket>(
        builder: (context, sock, _) {
          final meta = sock.musicMeta;
          final title = meta?['name']?.toString() ?? 'آهنگی انتخاب نشده';
          final artist = meta?['artistName']?.toString() ?? 'یک آهنگ از لیست انتخاب کنید';

          return Scaffold(
            appBar: AppBar(
              title: GestureDetector(
                onTap: () {
                  Clipboard.setData(ClipboardData(text: widget.code));
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('کد لابی کپی شد')));
                },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('لابی موزیک ${widget.code}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                    const SizedBox(width: 6),
                    const Icon(Icons.copy_rounded, size: 16, color: AppColors.gold),
                  ],
                ),
              ),
              actions: [
                IconButton(
                  onPressed: () => sock.toggleMic(),
                  icon: Icon(
                    sock.micEnabled ? Icons.mic_rounded : Icons.mic_off_rounded,
                    color: sock.micEnabled ? AppColors.emerald : AppColors.textSecondary,
                  ),
                ),
                if (sock.isCreator)
                  IconButton(
                    onPressed: () {
                      sock.closeLobby();
                      Navigator.pop(context);
                    },
                    icon: const Icon(Icons.power_settings_new_rounded, color: AppColors.crimson),
                  ),
              ],
            ),
            body: Column(
              children: [
                // Now Playing Card
                Container(
                  margin: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [Color(0xFF211C42), Color(0xFF141926)]),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AppColors.indigoSoft),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 54,
                            height: 54,
                            decoration: BoxDecoration(
                              color: AppColors.indigoSoft,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Icon(Icons.music_note_rounded, color: AppColors.gold, size: 30),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                                const SizedBox(height: 2),
                                Text(artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                              ],
                            ),
                          ),
                          IconButton.filled(
                            style: IconButton.styleFrom(backgroundColor: AppColors.gold, foregroundColor: Colors.black),
                            onPressed: () {
                              final willPlay = !_playing;
                              if (willPlay) {
                                _audio.play();
                              } else {
                                _audio.pause();
                              }
                              sock.sendPlayPause(willPlay, _pos.inMilliseconds / 1000.0);
                            },
                            icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Text(_fmt(_pos), style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
                          Expanded(
                            child: Slider(
                              value: _pos.inMilliseconds.toDouble().clamp(0, _dur.inMilliseconds.toDouble().clamp(1, double.infinity)),
                              max: _dur.inMilliseconds.toDouble().clamp(1, double.infinity),
                              activeColor: AppColors.gold,
                              onChangeEnd: (v) {
                                _audio.seek(Duration(milliseconds: v.round()));
                                sock.sendSeek(v / 1000.0);
                              },
                              onChanged: (v) => _audio.seek(Duration(milliseconds: v.round())),
                            ),
                          ),
                          Text(_fmt(_dur), style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
                        ],
                      ),
                    ],
                  ),
                ),

                Container(
                  color: AppColors.surface,
                  child: TabBar(
                    controller: _tabs,
                    indicatorColor: AppColors.gold,
                    labelColor: AppColors.gold,
                    unselectedLabelColor: AppColors.textSecondary,
                    tabs: [
                      const Tab(text: 'آهنگ‌ها'),
                      const Tab(text: 'گفتگو'),
                      Tab(text: 'اعضا (${sock.members.length})'),
                    ],
                  ),
                ),
                Expanded(
                  child: TabBarView(
                    controller: _tabs,
                    children: [
                      _buildCatalogTab(),
                      _buildChatTab(sock),
                      _buildMembersTab(sock),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildCatalogTab() {
    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              for (final f in [
                ['trending', 'پرطرفدار'],
                ['new-releases', 'جدیدترین'],
                ['random', 'تصادفی'],
                ['all', 'همه'],
              ])
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: ChoiceChip(
                    label: Text(f[1]),
                    selected: _selectedFilter == f[0],
                    selectedColor: AppColors.gold,
                    labelStyle: TextStyle(
                      color: _selectedFilter == f[0] ? Colors.black : AppColors.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                    onSelected: (_) => _fetchTracks(f[0]),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: _loadingTracks
              ? const Center(child: CircularProgressIndicator())
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: _tracks.length,
                  itemBuilder: (_, i) {
                    final t = _tracks[i];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: AppColors.indigoSoft,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(Icons.audiotrack_rounded, color: AppColors.indigo),
                        ),
                        title: Text(t['name']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(t['artistName']?.toString() ?? '',
                            style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                        trailing: IconButton(
                          icon: const Icon(Icons.play_circle_fill_rounded, color: AppColors.gold, size: 32),
                          onPressed: () => _selectTrack(t),
                        ),
                        onTap: () => _selectTrack(t),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildChatTab(LobbySocket sock) {
    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: sock.messages.length,
            itemBuilder: (_, i) {
              final m = sock.messages[i];
              if (m.isSystem) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(m.text, style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
                  ),
                );
              }
              final isMe = m.senderId == sock.mySocketId;
              return Align(
                alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: isMe ? AppColors.indigoSoft : AppColors.card,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: isMe ? AppColors.indigo : AppColors.cardBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(m.senderName, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.gold)),
                      if (m.sticker != null && m.sticker!.isNotEmpty)
                        Image.asset(m.sticker!, width: 90, height: 90, fit: BoxFit.contain),
                      if (m.text.isNotEmpty) Text(m.text, style: const TextStyle(fontSize: 13)),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        if (_showStickers)
          SizedBox(
            height: 140,
            child: GridView.builder(
              padding: const EdgeInsets.all(8),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 5, crossAxisSpacing: 8, mainAxisSpacing: 8),
              itemCount: AppConfig.stickers.length,
              itemBuilder: (_, i) => GestureDetector(
                onTap: () {
                  sock.sendChat('', sticker: AppConfig.stickers[i]);
                  setState(() => _showStickers = false);
                },
                child: Image.asset(AppConfig.stickers[i], fit: BoxFit.contain),
              ),
            ),
          ),
        Container(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
          color: AppColors.card,
          child: Row(
            children: [
              IconButton(
                onPressed: () => setState(() => _showStickers = !_showStickers),
                icon: Icon(Icons.emoji_emotions_outlined, color: _showStickers ? AppColors.gold : AppColors.textSecondary),
              ),
              Expanded(
                child: TextField(
                  controller: _chatCtrl,
                  decoration: const InputDecoration(hintText: 'پیام...', isDense: true),
                  onSubmitted: (_) {
                    if (_chatCtrl.text.trim().isNotEmpty) {
                      sock.sendChat(_chatCtrl.text);
                      _chatCtrl.clear();
                    }
                  },
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                style: IconButton.styleFrom(backgroundColor: AppColors.gold, foregroundColor: Colors.black),
                onPressed: () {
                  if (_chatCtrl.text.trim().isNotEmpty) {
                    sock.sendChat(_chatCtrl.text);
                    _chatCtrl.clear();
                  }
                },
                icon: const Icon(Icons.send_rounded),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMembersTab(LobbySocket sock) {
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: sock.members.length,
      itemBuilder: (_, i) {
        final m = sock.members[i];
        return Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            leading: CircleAvatar(
              backgroundImage: AssetImage(m.icon.startsWith('assets/') ? m.icon : AppConfig.avatars.first),
            ),
            title: Text(m.alias, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(m.micEnabled ? 'میکروفون باز' : 'میکروفون بسته',
                style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
            trailing: m.isCreator ? const Icon(Icons.workspace_premium_rounded, color: AppColors.gold) : null,
          ),
        );
      },
    );
  }
}
