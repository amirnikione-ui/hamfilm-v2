import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart' as ja;
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../core/config.dart';
import '../core/lobby_socket.dart';
import '../core/theme.dart';
import '../providers/auth_provider.dart';

class MovieLobbyScreen extends StatefulWidget {
  final String code;
  final String lobbyToken;
  const MovieLobbyScreen({super.key, required this.code, required this.lobbyToken});

  @override
  State<MovieLobbyScreen> createState() => _MovieLobbyScreenState();
}

class _MovieLobbyScreenState extends State<MovieLobbyScreen> with SingleTickerProviderStateMixin {
  late LobbySocket _socket;
  late TabController _tabs;
  final _chatCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();

  VideoPlayerController? _videoCtrl;
  ja.AudioPlayer? _radioPlayer;
  WebViewController? _webCtrl;

  bool _videoLoading = false;
  bool _showStickers = false;
  bool _fullscreen = false;
  bool _suppressSyncEcho = false;
  String? _replyToId;
  String? _replyToName;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
    final auth = context.read<AuthProvider>();
    final alias = auth.user?['name']?.toString() ?? 'کاربر';
    final avatar = auth.selectedAvatar;

    _socket = LobbySocket();
    _socket.onSyncPlayback = _handleSyncPlayback;
    _socket.onPlayPause = _handleRemotePlayPause;
    _socket.onSeek = _handleRemoteSeek;
    _socket.onLobbyClosed = _handleLobbyClosed;

    _socket.connect(
      lobbyToken: widget.lobbyToken,
      code: widget.code,
      type: 'movie',
      alias: alias,
      icon: avatar,
    );
  }

  @override
  void dispose() {
    _videoCtrl?.dispose();
    _radioPlayer?.dispose();
    _tabs.dispose();
    _chatCtrl.dispose();
    _urlCtrl.dispose();
    _socket.dispose();
    if (_fullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    }
    super.dispose();
  }

  void _handleLobbyClosed(String reason) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(reason)));
    Navigator.of(context).pop();
  }

  Future<void> _handleSyncPlayback(String url, String mode, double time, bool play) async {
    if (!mounted) return;
    if (mode == 'webview' || mode == 'aparat') {
      await _disposeMedia();
      if (url.isNotEmpty) {
        final wc = WebViewController()
          ..setJavaScriptMode(JavaScriptMode.unrestricted)
          ..loadRequest(Uri.parse(url));
        setState(() => _webCtrl = wc);
      }
      return;
    }

    if (mode == 'radio') {
      await _disposeVideoAndWeb();
      if (url.isNotEmpty) {
        _radioPlayer ??= ja.AudioPlayer();
        try {
          await _radioPlayer!.setUrl(url);
          if (play) {
            await _radioPlayer!.play();
          } else {
            await _radioPlayer!.pause();
          }
        } catch (_) {}
      }
      setState(() {});
      return;
    }

    if (mode == 'link' && url.isNotEmpty) {
      await _initNetworkVideo(url, seekSec: time, play: play);
    }
  }

  Future<void> _initNetworkVideo(String url, {double seekSec = 0, bool play = false}) async {
    await _disposeMedia();
    setState(() => _videoLoading = true);
    try {
      final ctrl = VideoPlayerController.networkUrl(Uri.parse(url));
      await ctrl.initialize();
      if (seekSec > 0) {
        await ctrl.seekTo(Duration(milliseconds: (seekSec * 1000).round()));
      }
      if (play) await ctrl.play();
      ctrl.addListener(() {
        if (mounted) setState(() {});
      });
      if (mounted) {
        setState(() {
          _videoCtrl = ctrl;
          _videoLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _videoLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطا در بارگذاری ویدیو: $e'), backgroundColor: AppColors.crimson),
        );
      }
    }
  }

  Future<void> _pickSharedLocalVideo() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.video);
    if (res == null || res.files.single.path == null) return;
    final path = res.files.single.path!;
    final name = res.files.single.name;
    _socket.changeMode('shared', fileName: name);
    await _disposeMedia();
    setState(() => _videoLoading = true);
    try {
      final ctrl = VideoPlayerController.file(File(path));
      await ctrl.initialize();
      ctrl.addListener(() {
        if (mounted) setState(() {});
      });
      if (mounted) {
        setState(() {
          _videoCtrl = ctrl;
          _videoLoading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _videoLoading = false);
    }
  }

  Future<void> _disposeVideoAndWeb() async {
    final old = _videoCtrl;
    _videoCtrl = null;
    await old?.dispose();
    _webCtrl = null;
  }

  Future<void> _disposeMedia() async {
    await _disposeVideoAndWeb();
    await _radioPlayer?.stop();
    await _radioPlayer?.dispose();
    _radioPlayer = null;
  }

  Future<void> _handleRemotePlayPause(bool play, double time) async {
    if (_socket.mode == 'radio' && _radioPlayer != null) {
      if (play) {
        await _radioPlayer!.play();
      } else {
        await _radioPlayer!.pause();
      }
      return;
    }
    final ctrl = _videoCtrl;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    _suppressSyncEcho = true;
    final diff = (ctrl.value.position.inMilliseconds / 1000.0 - time).abs();
    if (diff > 1.8) {
      await ctrl.seekTo(Duration(milliseconds: (time * 1000).round()));
    }
    if (play && !ctrl.value.isPlaying) {
      await ctrl.play();
    } else if (!play && ctrl.value.isPlaying) {
      await ctrl.pause();
    }
    _suppressSyncEcho = false;
    if (mounted) setState(() {});
  }

  Future<void> _handleRemoteSeek(double time) async {
    final ctrl = _videoCtrl;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    _suppressSyncEcho = true;
    await ctrl.seekTo(Duration(milliseconds: (time * 1000).round()));
    _suppressSyncEcho = false;
  }

  void _togglePlayPause() {
    if (_socket.mode == 'radio' && _radioPlayer != null) {
      final play = !_radioPlayer!.playing;
      if (play) {
        _radioPlayer!.play();
      } else {
        _radioPlayer!.pause();
      }
      _socket.sendPlayPause(play, 0);
      setState(() {});
      return;
    }
    final ctrl = _videoCtrl;
    if (ctrl == null || !ctrl.value.isInitialized || _suppressSyncEcho) return;
    final willPlay = !ctrl.value.isPlaying;
    final pos = ctrl.value.position.inMilliseconds / 1000.0;
    if (willPlay) {
      ctrl.play();
    } else {
      ctrl.pause();
    }
    _socket.sendPlayPause(willPlay, pos);
    setState(() {});
  }

  void _toggleFullscreen() {
    setState(() => _fullscreen = !_fullscreen);
    if (_fullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    }
  }

  void _showSetUrlDialog() {
    _urlCtrl.text = _socket.currentUrl;
    String selectedMode = _socket.mode == 'shared' ? 'link' : _socket.mode;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          backgroundColor: AppColors.card,
          title: const Text('تنظیم منبع پخش'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: ['link', 'radio', 'webview'].contains(selectedMode) ? selectedMode : 'link',
                dropdownColor: AppColors.surface,
                decoration: const InputDecoration(labelText: 'حالت پخش'),
                items: const [
                  DropdownMenuItem(value: 'link', child: Text('لینک مستقیم ویدیو (MP4 / HLS)')),
                  DropdownMenuItem(value: 'webview', child: Text('صفحه وب / آپارات (WebView)')),
                  DropdownMenuItem(value: 'radio', child: Text('رادیو / استریم صوتی')),
                ],
                onChanged: (v) => setS(() => selectedMode = v ?? 'link'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _urlCtrl,
                decoration: const InputDecoration(
                  labelText: 'آدرس (URL)',
                  hintText: 'https://...',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('انصراف')),
            ElevatedButton(
              onPressed: () {
                final u = _urlCtrl.text.trim();
                if (u.isNotEmpty) {
                  _socket.changeVideoLink(u, linkType: selectedMode);
                }
                Navigator.pop(ctx);
              },
              child: const Text('پخش برای همه'),
            ),
          ],
        ),
      ),
    );
  }

  void _showAliasDialog() {
    final auth = context.read<AuthProvider>();
    final nameCtrl = TextEditingController(text: auth.user?['name']?.toString() ?? '');
    String chosen = auth.selectedAvatar;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          backgroundColor: AppColors.card,
          title: const Text('تغییر نام و آواتار'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'نام نمایشی در لابی'),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: AppConfig.avatars.map((a) {
                  final sel = a == chosen;
                  return GestureDetector(
                    onTap: () => setS(() => chosen = a),
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: sel ? AppColors.gold : Colors.transparent, width: 2),
                      ),
                      child: CircleAvatar(radius: 20, backgroundImage: AssetImage(a)),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('بستن')),
            ElevatedButton(
              onPressed: () {
                final n = nameCtrl.text.trim();
                if (n.isNotEmpty) {
                  auth.setAvatar(chosen);
                  _socket.updateAlias(n, chosen);
                }
                Navigator.pop(ctx);
              },
              child: const Text('ذخیره'),
            ),
          ],
        ),
      ),
    );
  }

  String _fmtDur(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (d.inHours > 0) return '${d.inHours}:$m:$s';
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: _socket,
      child: Consumer<LobbySocket>(
        builder: (context, sock, _) {
          final playerWidget = _buildPlayerArea(sock);
          if (_fullscreen) {
            return Scaffold(backgroundColor: Colors.black, body: playerWidget);
          }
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
                    Text('لابی ${widget.code}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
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
                  tooltip: 'میکروفون صوتی',
                ),
                if (sock.isCreator)
                  IconButton(
                    onPressed: () {
                      sock.closeLobby();
                      Navigator.pop(context);
                    },
                    icon: const Icon(Icons.power_settings_new_rounded, color: AppColors.crimson),
                    tooltip: 'بستن لابی',
                  ),
              ],
            ),
            body: Column(
              children: [
                AspectRatio(aspectRatio: 16 / 9, child: playerWidget),
                _buildToolbar(sock),
                Container(
                  color: AppColors.surface,
                  child: TabBar(
                    controller: _tabs,
                    indicatorColor: AppColors.gold,
                    labelColor: AppColors.gold,
                    unselectedLabelColor: AppColors.textSecondary,
                    tabs: [
                      const Tab(text: 'گفتگو'),
                      Tab(text: 'اعضا (${sock.members.length})'),
                    ],
                  ),
                ),
                Expanded(
                  child: TabBarView(
                    controller: _tabs,
                    children: [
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

  Widget _buildPlayerArea(LobbySocket sock) {
    if (_videoLoading) {
      return Container(
        color: Colors.black,
        child: const Center(child: CircularProgressIndicator(color: AppColors.gold)),
      );
    }
    if (sock.mode == 'webview' && _webCtrl != null) {
      return Stack(
        children: [
          WebViewWidget(controller: _webCtrl!),
          Positioned(
            top: 8,
            left: 8,
            child: IconButton(
              style: IconButton.styleFrom(backgroundColor: Colors.black54),
              onPressed: _toggleFullscreen,
              icon: Icon(_fullscreen ? Icons.fullscreen_exit : Icons.fullscreen, color: Colors.white),
            ),
          ),
        ],
      );
    }
    if (sock.mode == 'radio') {
      return Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(colors: [Color(0xFF1A1535), Color(0xFF0A0D14)]),
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.radio_rounded, size: 52, color: AppColors.gold),
              const SizedBox(height: 10),
              Text(sock.currentUrl.isEmpty ? 'لینک رادیو تنظیم نشده' : 'در حال پخش رادیو زنده',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              if (sock.currentUrl.isNotEmpty)
                ElevatedButton.icon(
                  onPressed: _togglePlayPause,
                  icon: Icon(_radioPlayer?.playing == true ? Icons.pause : Icons.play_arrow),
                  label: Text(_radioPlayer?.playing == true ? 'توقف' : 'پخش'),
                ),
            ],
          ),
        ),
      );
    }
    if (_videoCtrl != null && _videoCtrl!.value.isInitialized) {
      final pos = _videoCtrl!.value.position;
      final dur = _videoCtrl!.value.duration;
      final playing = _videoCtrl!.value.isPlaying;
      return Container(
        color: Colors.black,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Center(
              child: AspectRatio(
                aspectRatio: _videoCtrl!.value.aspectRatio,
                child: VideoPlayer(_videoCtrl!),
              ),
            ),
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Colors.black87, Colors.transparent],
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: _togglePlayPause,
                      icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: AppColors.gold),
                    ),
                    Text(_fmtDur(pos), style: const TextStyle(fontSize: 11, color: Colors.white)),
                    Expanded(
                      child: Slider(
                        value: pos.inMilliseconds.toDouble().clamp(0, dur.inMilliseconds.toDouble().clamp(1, double.infinity)),
                        max: dur.inMilliseconds.toDouble().clamp(1, double.infinity),
                        activeColor: AppColors.gold,
                        inactiveColor: Colors.white24,
                        onChangeEnd: (v) {
                          final sec = v / 1000.0;
                          _videoCtrl!.seekTo(Duration(milliseconds: v.round()));
                          _socket.sendSeek(sec);
                        },
                        onChanged: (v) {
                          _videoCtrl!.seekTo(Duration(milliseconds: v.round()));
                        },
                      ),
                    ),
                    Text(_fmtDur(dur), style: const TextStyle(fontSize: 11, color: Colors.white70)),
                    IconButton(
                      onPressed: _toggleFullscreen,
                      icon: Icon(_fullscreen ? Icons.fullscreen_exit : Icons.fullscreen, color: Colors.white),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      color: const Color(0xFF0E131E),
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.ondemand_video_rounded, size: 48, color: AppColors.textMuted),
            const SizedBox(height: 8),
            const Text('ویدیویی انتخاب نشده است', style: TextStyle(color: AppColors.textSecondary)),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ElevatedButton.icon(
                  onPressed: _showSetUrlDialog,
                  icon: const Icon(Icons.link_rounded, size: 18),
                  label: const Text('تنظیم لینک'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: _pickSharedLocalVideo,
                  icon: const Icon(Icons.folder_open_rounded, size: 18),
                  label: const Text('فایل گوشی'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildToolbar(LobbySocket sock) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      color: AppColors.card,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            ActionChip(
              avatar: const Icon(Icons.link_rounded, size: 16, color: AppColors.gold),
              label: const Text('لینک / وب'),
              onPressed: _showSetUrlDialog,
            ),
            const SizedBox(width: 8),
            ActionChip(
              avatar: const Icon(Icons.folder_open_rounded, size: 16, color: AppColors.indigo),
              label: const Text('فایل مشترک'),
              onPressed: _pickSharedLocalVideo,
            ),
            const SizedBox(width: 8),
            ActionChip(
              avatar: Icon(
                sock.isReady ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
                size: 16,
                color: sock.isReady ? AppColors.emerald : AppColors.textSecondary,
              ),
              label: Text('آماده (${sock.readyCount}/${sock.totalCount})'),
              onPressed: sock.isReady ? null : () => sock.sendReady(),
            ),
            const SizedBox(width: 8),
            ActionChip(
              avatar: const Icon(Icons.face_retouching_natural, size: 16, color: AppColors.gold),
              label: const Text('پروفایل من'),
              onPressed: _showAliasDialog,
            ),
          ],
        ),
      ),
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
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(12)),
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
                  constraints: const BoxConstraints(maxWidth: 280),
                  decoration: BoxDecoration(
                    color: isMe ? AppColors.indigoSoft : AppColors.card,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: isMe ? AppColors.indigo : AppColors.cardBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        m.toId != null ? '${m.senderName} (خصوصی)' : m.senderName,
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.gold),
                      ),
                      if (m.sticker != null && m.sticker!.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Image.asset(m.sticker!, width: 96, height: 96, fit: BoxFit.contain),
                      ],
                      if (m.text.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(m.text, style: const TextStyle(fontSize: 13)),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        if (_showStickers)
          SizedBox(
            height: 150,
            child: Container(
              color: AppColors.surface,
              padding: const EdgeInsets.all(8),
              child: GridView.builder(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 5, crossAxisSpacing: 8, mainAxisSpacing: 8),
                itemCount: AppConfig.stickers.length,
                itemBuilder: (_, i) {
                  final st = AppConfig.stickers[i];
                  return GestureDetector(
                    onTap: () {
                      sock.sendChat('', sticker: st, to: _replyToId);
                      setState(() => _showStickers = false);
                    },
                    child: Image.asset(st, fit: BoxFit.contain),
                  );
                },
              ),
            ),
          ),
        if (_replyToName != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            color: AppColors.surface,
            child: Row(
              children: [
                Text('پیام خصوصی به: $_replyToName', style: const TextStyle(fontSize: 12, color: AppColors.gold)),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: () => setState(() {
                    _replyToId = null;
                    _replyToName = null;
                  }),
                ),
              ],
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
                  decoration: const InputDecoration(hintText: 'پیام بنویسید...', isDense: true),
                  onSubmitted: (_) => _sendChatMsg(sock),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                style: IconButton.styleFrom(backgroundColor: AppColors.gold, foregroundColor: Colors.black),
                onPressed: () => _sendChatMsg(sock),
                icon: const Icon(Icons.send_rounded),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _sendChatMsg(LobbySocket sock) {
    final t = _chatCtrl.text.trim();
    if (t.isEmpty) return;
    sock.sendChat(t, to: _replyToId);
    _chatCtrl.clear();
  }

  Widget _buildMembersTab(LobbySocket sock) {
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: sock.members.length,
      itemBuilder: (_, i) {
        final m = sock.members[i];
        final hasAvatar = m.icon.startsWith('assets/');
        return Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            leading: CircleAvatar(
              backgroundImage: hasAvatar ? AssetImage(m.icon) : AssetImage(AppConfig.avatars.first),
            ),
            title: Row(
              children: [
                Text(m.alias, style: const TextStyle(fontWeight: FontWeight.w700)),
                if (m.isCreator) ...[
                  const SizedBox(width: 6),
                  const Icon(Icons.workspace_premium_rounded, size: 16, color: AppColors.gold),
                ],
              ],
            ),
            subtitle: Text(
              '${m.ready ? "آماده" : "در انتظار"} • ${m.micEnabled ? "میکروفون باز" : "میکروفون بسته"}',
              style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (m.socketId != sock.mySocketId)
                  IconButton(
                    icon: const Icon(Icons.chat_bubble_outline, size: 18, color: AppColors.indigo),
                    tooltip: 'پیام خصوصی',
                    onPressed: () {
                      setState(() {
                        _replyToId = m.socketId;
                        _replyToName = m.alias;
                      });
                      _tabs.animateTo(0);
                    },
                  ),
                if (sock.isCreator && m.socketId != sock.mySocketId)
                  IconButton(
                    icon: const Icon(Icons.person_remove_rounded, size: 18, color: AppColors.crimson),
                    tooltip: 'اخراج',
                    onPressed: () => sock.kickUser(m.socketId),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
