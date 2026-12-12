import 'dart:async';
import 'dart:convert';
import 'package:audioplayers/audioplayers.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'api_client.dart';
import 'config.dart';

class LobbyMember {
  final String socketId;
  final String realId;
  final String alias;
  final String icon;
  final bool isCreator;
  final bool micEnabled;
  final bool ready;

  LobbyMember({
    required this.socketId,
    required this.realId,
    required this.alias,
    required this.icon,
    required this.isCreator,
    required this.micEnabled,
    required this.ready,
  });

  factory LobbyMember.fromJson(Map<String, dynamic> j) {
    return LobbyMember(
      socketId: j['user_id']?.toString() ?? '',
      realId: j['real_id']?.toString() ?? '',
      alias: j['alias']?.toString() ?? j['username']?.toString() ?? 'کاربر',
      icon: j['icon']?.toString() ?? '',
      isCreator: j['is_creator'] == true,
      micEnabled: j['mic_enabled'] == true,
      ready: j['ready'] == true,
    );
  }
}

class ChatMessage {
  final String id;
  final String senderId;
  final String senderName;
  final String senderIcon;
  final String text;
  final String? sticker;
  final String? toId;
  final bool isSystem;
  final DateTime time;

  ChatMessage({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.senderIcon,
    required this.text,
    this.sticker,
    this.toId,
    this.isSystem = false,
    required this.time,
  });
}

class LobbySocket extends ChangeNotifier {
  static const _voiceMethod = MethodChannel('com.hamfilm.app/voice_audio');
  static const _micEvents = EventChannel('com.hamfilm.app/voice_mic_stream');

  WebSocketChannel? _channel;
  StreamSubscription? _wsSub;
  StreamSubscription? _micSub;
  Timer? _pingTimer;
  Timer? _heartbeatTimer;

  final AudioPlayer _sfxPlayer = AudioPlayer();
  final AesGcm _aes = AesGcm.with256bits();
  SecretKey? _voiceKey;
  int _voiceSeq = 0;
  int _session = 0;

  bool connected = false;
  bool joined = false;
  bool closed = false;
  String? errorMsg;

  String lobbyCode = '';
  String lobbyType = 'movie';
  String mySocketId = '';
  bool isCreator = false;
  bool micEnabled = false;
  bool isReady = false;
  int readyCount = 0;
  int totalCount = 0;

  // Playback state
  String mode = 'link'; // link | radio | webview | shared | music
  String currentUrl = '';
  String sharedFileName = '';
  bool isPlaying = false;
  double currentTime = 0;
  Map<String, dynamic>? musicMeta;

  List<LobbyMember> members = [];
  final List<ChatMessage> messages = [];

  // Playback callbacks for video/audio player widgets
  void Function(String url, String mode, double time, bool play)? onSyncPlayback;
  void Function(bool play, double time)? onPlayPause;
  void Function(double time)? onSeek;
  void Function(Map<String, dynamic> meta)? onMusicMeta;
  void Function(String reason)? onLobbyClosed;

  Future<void> connect({
    required String lobbyToken,
    required String code,
    required String type,
    required String alias,
    required String icon,
  }) async {
    lobbyCode = code;
    lobbyType = type;
    closed = false;
    errorMsg = null;

    final uri = Uri.parse('${AppConfig.wsUrl}?token=${Uri.encodeComponent(lobbyToken)}');
    _channel = WebSocketChannel.connect(uri);

    _wsSub = _channel!.stream.listen(
      (raw) => _handleMessage(raw, lobbyToken, alias, icon),
      onError: (e) {
        connected = false;
        errorMsg = 'خطا در اتصال وب‌سوکت';
        notifyListeners();
      },
      onDone: () {
        connected = false;
        notifyListeners();
      },
    );

    connected = true;
    notifyListeners();

    // Send join immediately (backend also supports pre-verified query token)
    _send({'type': 'basemsg-join-to-lobby', 'data': lobbyToken});
    _send({'type': 'basemsg-get-voice-token'});

    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      _send({'type': 'ping'});
    });

    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      ApiClient.instance.sendHeartbeat();
    });
  }

  void _send(Map<String, dynamic> obj) {
    try {
      _channel?.sink.add(jsonEncode(obj));
    } catch (_) {}
  }

  Future<void> _handleMessage(dynamic raw, String lobbyToken, String alias, String icon) async {
    if (raw is Uint8List || raw is List<int>) {
      final bytes = raw is Uint8List ? raw : Uint8List.fromList(List<int>.from(raw));
      await _handleVoiceBinary(bytes);
      return;
    }

    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw.toString()) as Map<String, dynamic>;
    } catch (_) {
      return;
    }

    final type = msg['type']?.toString() ?? '';
    final data = msg['data'];

    switch (type) {
      case 'verify-result':
        if (msg['state'] == 1 && !joined) {
          _send({'type': 'basemsg-join-to-lobby', 'data': lobbyToken});
        }
        break;

      case 'basemsg-join-to-lobby':
        if (msg['state'] == 1 && data is Map) {
          joined = true;
          mySocketId = data['unit_socket_id']?.toString() ?? '';
          isCreator = data['is_creator'] == true;
          _session = (data['session'] as num?)?.toInt() ?? 1;
          _send({
            'type': 'basemsg-alias',
            'data': {'name': alias, 'icon': icon}
          });
          _addSystemMessage('به لابی $lobbyCode متصل شدید');
          notifyListeners();
        } else {
          errorMsg = msg['msg']?.toString() ?? 'خطا در ورود به لابی';
          notifyListeners();
        }
        break;

      case 'basemsg-new-connection':
        if (data is Map && mySocketId.isEmpty) {
          mySocketId = data['unit_socket_id']?.toString() ?? '';
        }
        break;

      case 'basemsg-lobby-users':
        if (data is List) {
          members = data
              .whereType<Map>()
              .map((e) => LobbyMember.fromJson(Map<String, dynamic>.from(e)))
              .toList();
          totalCount = members.length;
          readyCount = members.where((m) => m.ready).length;
          notifyListeners();
        }
        break;

      case 'basemsg-playback-sync':
        if (data is Map) {
          currentUrl = data['vlink']?.toString() ?? '';
          mode = data['mode']?.toString() ?? 'link';
          isPlaying = data['playing'] == 'play';
          currentTime = (data['currentTime'] as num?)?.toDouble() ?? 0;
          sharedFileName = data['sharedFileName']?.toString() ?? '';
          onSyncPlayback?.call(currentUrl, mode, currentTime, isPlaying);
          notifyListeners();
        }
        break;

      case 'basemsg-change-vlink':
        if (data is Map) {
          currentUrl = (data['nlink'] ?? data['url'] ?? '').toString();
          mode = (data['type'] ?? 'link').toString();
          currentTime = (data['vcurrenttime'] as num?)?.toDouble() ?? 0;
          isPlaying = false;
          isReady = false;
          onSyncPlayback?.call(currentUrl, mode, currentTime, false);
          _addSystemMessage('ویدیو/لینک جدید تنظیم شد');
          notifyListeners();
        }
        break;

      case 'basemsg-change-mode':
        if (data is Map) {
          mode = data['mode']?.toString() ?? 'link';
          if (data['url'] != null && data['url'].toString().isNotEmpty) {
            currentUrl = data['url'].toString();
          }
          if (data['fileName'] != null) {
            sharedFileName = data['fileName'].toString();
          }
          isPlaying = false;
          currentTime = 0;
          isReady = false;
          onSyncPlayback?.call(currentUrl, mode, 0, false);
          notifyListeners();
        }
        break;

      case 'basemsg-play-pause':
        final play = data == 'play' || (data is Map && data['isPlaying'] == true);
        final ct = (msg['currentTime'] as num?)?.toDouble() ?? currentTime;
        isPlaying = play;
        currentTime = ct;
        onPlayPause?.call(play, ct);
        notifyListeners();
        break;

      case 'basemsg-click-bar':
        if (data is Map) {
          final ct = (data['currentTime'] as num?)?.toDouble() ?? 0;
          currentTime = ct;
          onSeek?.call(ct);
          notifyListeners();
        }
        break;

      case 'basemsg-music-metadata':
        if (data is Map) {
          final map = Map<String, dynamic>.from(data);
          musicMeta = map;
          mode = 'music';
          if (map['audioUrl'] != null) currentUrl = map['audioUrl'].toString();
          onMusicMeta?.call(map);
          notifyListeners();
        }
        break;

      case 'basemsg-chat':
        if (data is Map) {
          final senderId = msg['user_id']?.toString() ?? '';
          final sender = members.where((m) => m.socketId == senderId).firstOrNull;
          final text = data['text']?.toString() ?? '';
          final sticker = data['sticker']?.toString();
          final to = data['to']?.toString();
          messages.add(ChatMessage(
            id: '${DateTime.now().microsecondsSinceEpoch}_$senderId',
            senderId: senderId,
            senderName: sender?.alias ?? 'کاربر',
            senderIcon: sender?.icon ?? '',
            text: text,
            sticker: sticker,
            toId: to,
            time: DateTime.now(),
          ));
          if (senderId != mySocketId) {
            _playNotif();
          }
          notifyListeners();
        }
        break;

      case 'basemsg-ready-status':
        if (data is Map) {
          readyCount = (data['ready_count'] as num?)?.toInt() ?? 0;
          totalCount = (data['total_count'] as num?)?.toInt() ?? 0;
          notifyListeners();
        }
        break;

      case 'basemsg-all-ready':
        _addSystemMessage('همه اعضا آماده پخش هستند!');
        break;

      case 'basemsg-voice-token':
        if (data is Map && data['key'] != null) {
          final keyBytes = base64Decode(data['key'].toString());
          _voiceKey = SecretKey(keyBytes);
          await _voiceMethod.invokeMethod('startPlayer').catchError((_) {});
        }
        break;

      case 'basemsg-mic-status':
        notifyListeners();
        break;

      case 'basemsg-exit-lobby':
        _playNotif();
        break;

      case 'basemsg-close-lobby':
        closed = true;
        final reason = msg['msg']?.toString() == 'kicked' ? 'شما از لابی اخراج شدید' : 'لابی توسط میزبان بسته شد';
        onLobbyClosed?.call(reason);
        notifyListeners();
        break;
    }
  }

  void _addSystemMessage(String text) {
    messages.add(ChatMessage(
      id: '${DateTime.now().microsecondsSinceEpoch}_sys',
      senderId: 'system',
      senderName: 'سیستم',
      senderIcon: '',
      text: text,
      isSystem: true,
      time: DateTime.now(),
    ));
    notifyListeners();
  }

  void _playNotif() {
    _sfxPlayer.play(AssetSource('audio/notification_sound.mp3')).catchError((_) {});
  }

  // ---------- Actions ----------
  void sendChat(String text, {String? sticker, String? to}) {
    if (text.trim().isEmpty && sticker == null) return;
    _send({
      'type': 'basemsg-chat',
      'data': {
        'text': text.trim(),
        if (to != null) 'to': to,
        if (sticker != null) 'sticker': sticker,
      },
    });
  }

  void updateAlias(String name, String icon) {
    _send({
      'type': 'basemsg-alias',
      'data': {'name': name, 'icon': icon}
    });
  }

  void changeVideoLink(String url, {String linkType = 'link'}) {
    _send({
      'type': 'basemsg-change-vlink',
      'data': {'nlink': url, 'type': linkType, 'vcurrenttime': 0}
    });
  }

  void changeMode(String newMode, {String? url, String? fileName}) {
    _send({
      'type': 'basemsg-change-mode',
      'data': {
        'mode': newMode,
        if (url != null) 'url': url,
        if (fileName != null) 'fileName': fileName,
      }
    });
  }

  void sendPlayPause(bool play, double time) {
    isPlaying = play;
    currentTime = time;
    _send({
      'type': 'basemsg-play-pause',
      'data': play ? 'play' : 'pause',
      'currentTime': time,
    });
    notifyListeners();
  }

  void sendSeek(double time) {
    currentTime = time;
    _send({
      'type': 'basemsg-click-bar',
      'data': {'currentTime': time}
    });
  }

  void sendMusicMetadata(Map<String, dynamic> meta) {
    musicMeta = meta;
    _send({'type': 'basemsg-music-metadata', 'data': meta});
  }

  void sendReady() {
    isReady = true;
    _send({'type': 'basemsg-player-ready'});
    notifyListeners();
  }

  void kickUser(String socketId) {
    _send({
      'type': 'basemsg-kick-user',
      'data': {'user_id': socketId}
    });
  }

  void closeLobby() {
    _send({'type': 'basemsg-close-lobby'});
  }

  Future<void> toggleMic() async {
    if (!micEnabled) {
      final status = await Permission.microphone.request();
      if (!status.isGranted) {
        errorMsg = 'دسترسی میکروفون داده نشد';
        notifyListeners();
        return;
      }
      if (_voiceKey == null) {
        _send({'type': 'basemsg-get-voice-token'});
      }
      final started = await _voiceMethod.invokeMethod<bool>('startMic').catchError((_) => false);
      if (started == true) {
        micEnabled = true;
        _micSub?.cancel();
        _micSub = _micEvents.receiveBroadcastStream().listen((event) {
          if (event is Uint8List) {
            _sendVoiceFrame(event);
          } else if (event is List<int>) {
            _sendVoiceFrame(Uint8List.fromList(event));
          }
        });
        _send({
          'type': 'basemsg-mic-status',
          'data': {'enabled': true}
        });
      }
    } else {
      await _stopMicInternal();
    }
    notifyListeners();
  }

  Future<void> _stopMicInternal() async {
    micEnabled = false;
    await _micSub?.cancel();
    _micSub = null;
    await _voiceMethod.invokeMethod('stopMic').catchError((_) {});
    _send({
      'type': 'basemsg-mic-status',
      'data': {'enabled': false}
    });
  }

  Future<void> _sendVoiceFrame(Uint8List pcm) async {
    if (!micEnabled || _voiceKey == null || _channel == null) return;
    try {
      final nonce = _aes.newNonce();
      final box = await _aes.encrypt(pcm, secretKey: _voiceKey!, nonce: nonce);
      final payloadLen = nonce.length + box.cipherText.length + box.mac.bytes.length;
      final out = Uint8List(7 + payloadLen);
      final bd = ByteData.view(out.buffer);
      out[0] = 0x10;
      bd.setUint32(1, _session, Endian.big);
      bd.setUint16(5, (_voiceSeq++) & 0xFFFF, Endian.big);
      int offset = 7;
      out.setRange(offset, offset + nonce.length, nonce);
      offset += nonce.length;
      out.setRange(offset, offset + box.cipherText.length, box.cipherText);
      offset += box.cipherText.length;
      out.setRange(offset, offset + box.mac.bytes.length, box.mac.bytes);
      _channel?.sink.add(out);
    } catch (_) {}
  }

  Future<void> _handleVoiceBinary(Uint8List bytes) async {
    if (_voiceKey == null || bytes.length < 7 + 12 + 16) return;
    if (bytes[0] != 0x10) return;
    try {
      final nonce = bytes.sublist(7, 19);
      final macStart = bytes.length - 16;
      final cipherText = bytes.sublist(19, macStart);
      final mac = Mac(bytes.sublist(macStart));
      final box = SecretBox(cipherText, nonce: nonce, mac: mac);
      final clear = await _aes.decrypt(box, secretKey: _voiceKey!);
      await _voiceMethod.invokeMethod('playPcm', {'data': Uint8List.fromList(clear)}).catchError((_) {});
    } catch (_) {}
  }

  Future<void> disconnect() async {
    _pingTimer?.cancel();
    _heartbeatTimer?.cancel();
    await _stopMicInternal();
    await _voiceMethod.invokeMethod('stopPlayer').catchError((_) {});
    _send({'type': 'basemsg-exit-lobby'});
    await _wsSub?.cancel();
    await _channel?.sink.close();
    _channel = null;
  }

  @override
  void dispose() {
    disconnect();
    _sfxPlayer.dispose();
    super.dispose();
  }
}
