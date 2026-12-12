import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart' as ja;
import '../core/api_client.dart';
import '../core/theme.dart';

class MusicExploreScreen extends StatefulWidget {
  const MusicExploreScreen({super.key});

  @override
  State<MusicExploreScreen> createState() => _MusicExploreScreenState();
}

class _MusicExploreScreenState extends State<MusicExploreScreen> {
  final ja.AudioPlayer _previewPlayer = ja.AudioPlayer();
  final _searchCtrl = TextEditingController();

  List<Map<String, dynamic>> _categories = [];
  List<Map<String, dynamic>> _artists = [];
  List<Map<String, dynamic>> _tracks = [];
  String? _playingId;
  bool _loading = true;
  String _selectedCat = '';

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  @override
  void dispose() {
    _previewPlayer.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() => _loading = true);
    final catRes = await ApiClient.instance.getMusicCategories();
    final artRes = await ApiClient.instance.getPopularArtists();
    final trRes = await ApiClient.instance.getMusicList('all');
    if (mounted) {
      setState(() {
        _loading = false;
        if (catRes.success && catRes.data is Map && catRes.data['categories'] is List) {
          _categories = List<Map<String, dynamic>>.from(
            (catRes.data['categories'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)),
          );
        }
        if (artRes.success && artRes.data is Map && artRes.data['artists'] is List) {
          _artists = List<Map<String, dynamic>>.from(
            (artRes.data['artists'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)),
          );
        }
        if (trRes.success && trRes.data is Map && trRes.data['musics'] is List) {
          _tracks = List<Map<String, dynamic>>.from(
            (trRes.data['musics'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)),
          );
        }
      });
    }
  }

  Future<void> _filterTracks({String? catId, String? search}) async {
    setState(() => _selectedCat = catId ?? '');
    final res = catId != null && catId.isNotEmpty
        ? await ApiClient.instance.getMusicList('category', categoryId: catId)
        : await ApiClient.instance.getMusicList('all', search: search);
    if (mounted && res.success && res.data is Map && res.data['musics'] is List) {
      setState(() {
        _tracks = List<Map<String, dynamic>>.from(
          (res.data['musics'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)),
        );
      });
    }
  }

  Future<void> _togglePreview(Map<String, dynamic> track) async {
    final id = track['id'].toString();
    final url = track['audioUrl']?.toString() ?? '';
    if (url.isEmpty) return;
    if (_playingId == id) {
      await _previewPlayer.pause();
      setState(() => _playingId = null);
    } else {
      setState(() => _playingId = id);
      ApiClient.instance.playMusic(id);
      await _previewPlayer.setUrl(url);
      await _previewPlayer.play();
    }
  }

  void _openArtist(Map<String, dynamic> artist) async {
    final id = artist['id'].toString();
    final detail = await ApiClient.instance.getArtistDetail(id);
    final follow = await ApiClient.instance.getFollowStatus(id);
    if (!mounted) return;
    bool isFollowing = follow.data is Map && follow.data['isFollowing'] == true;
    final tracks = (detail.data is Map && detail.data['tracks'] is List)
        ? List<Map<String, dynamic>>.from(
            (detail.data['tracks'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)),
          )
        : <Map<String, dynamic>>[];

    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.card,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 26,
                    backgroundColor: AppColors.indigoSoft,
                    child: const Icon(Icons.person_rounded, color: AppColors.gold, size: 28),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(artist['name']?.toString() ?? '',
                            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                        Text(artist['bio']?.toString() ?? '',
                            style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                      ],
                    ),
                  ),
                  ElevatedButton(
                    onPressed: () async {
                      if (isFollowing) {
                        await ApiClient.instance.unfollowArtist(id);
                      } else {
                        await ApiClient.instance.followArtist(id);
                      }
                      setS(() => isFollowing = !isFollowing);
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: isFollowing ? AppColors.surface : AppColors.gold,
                      foregroundColor: isFollowing ? AppColors.textPrimary : Colors.black,
                    ),
                    child: Text(isFollowing ? 'دنبال شده' : 'دنبال کردن'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Text('آهنگ‌ها', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              ...tracks.map((t) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.music_note_rounded, color: AppColors.indigo),
                    title: Text(t['name']?.toString() ?? ''),
                    trailing: IconButton(
                      icon: Icon(_playingId == t['id'] ? Icons.pause_circle : Icons.play_circle, color: AppColors.gold),
                      onPressed: () => _togglePreview(t),
                    ),
                  )),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    return RefreshIndicator(
      onRefresh: _loadAll,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: 'جستجوی آهنگ یا خواننده...',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: IconButton(
                icon: const Icon(Icons.clear),
                onPressed: () {
                  _searchCtrl.clear();
                  _filterTracks();
                },
              ),
            ),
            onSubmitted: (v) => _filterTracks(search: v),
          ),
          const SizedBox(height: 16),
          const Text('دسته‌بندی‌ها', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: ChoiceChip(
                    label: const Text('همه'),
                    selected: _selectedCat.isEmpty,
                    selectedColor: AppColors.gold,
                    labelStyle: TextStyle(color: _selectedCat.isEmpty ? Colors.black : AppColors.textPrimary),
                    onSelected: (_) => _filterTracks(catId: ''),
                  ),
                ),
                ..._categories.map((c) => Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: ChoiceChip(
                        label: Text(c['name']?.toString() ?? ''),
                        selected: _selectedCat == c['id'],
                        selectedColor: AppColors.gold,
                        labelStyle: TextStyle(color: _selectedCat == c['id'] ? Colors.black : AppColors.textPrimary),
                        onSelected: (_) => _filterTracks(catId: c['id'].toString()),
                      ),
                    )),
              ],
            ),
          ),
          const SizedBox(height: 18),
          const Text('هنرمندان محبوب', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          SizedBox(
            height: 92,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: _artists.length,
              itemBuilder: (_, i) {
                final a = _artists[i];
                return GestureDetector(
                  onTap: () => _openArtist(a),
                  child: Container(
                    width: 84,
                    margin: const EdgeInsets.only(left: 10),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.card,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppColors.cardBorder),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const CircleAvatar(
                          radius: 20,
                          backgroundColor: AppColors.indigoSoft,
                          child: Icon(Icons.mic_external_on_rounded, color: AppColors.gold, size: 20),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          a['name']?.toString() ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 18),
          const Text('کاتالوگ موزیک', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          ..._tracks.map((t) {
            final isPlaying = _playingId == t['id'];
            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: isPlaying ? AppColors.goldSoft : AppColors.indigoSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    isPlaying ? Icons.graphic_eq_rounded : Icons.music_note_rounded,
                    color: isPlaying ? AppColors.gold : AppColors.indigo,
                  ),
                ),
                title: Text(t['name']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('${t['artistName'] ?? ''} • ${t['playCount'] ?? 0} پخش',
                    style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                trailing: IconButton(
                  icon: Icon(isPlaying ? Icons.pause_circle_filled : Icons.play_circle_fill, color: AppColors.gold, size: 32),
                  onPressed: () => _togglePreview(t),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}
