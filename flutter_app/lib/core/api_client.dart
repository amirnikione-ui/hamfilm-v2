import 'dart:convert';
import 'dart:math';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'config.dart';

class ApiResult<T> {
  final bool success;
  final String message;
  final T? data;
  ApiResult({required this.success, required this.message, this.data});
}

class ApiClient {
  static final ApiClient instance = ApiClient._();
  ApiClient._();

  String? _token;
  String? _deviceId;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _token = prefs.getString('auth_token');
    _deviceId = prefs.getString('device_id');
    if (_deviceId == null || _deviceId!.isEmpty) {
      final rand = Random();
      _deviceId = 'dev_${DateTime.now().millisecondsSinceEpoch}_${rand.nextInt(99999)}';
      await prefs.setString('device_id', _deviceId!);
    }
  }

  String? get token => _token;
  bool get isLoggedIn => _token != null && _token!.isNotEmpty;

  Future<void> setToken(String? token) async {
    _token = token;
    final prefs = await SharedPreferences.getInstance();
    if (token == null || token.isEmpty) {
      await prefs.remove('auth_token');
    } else {
      await prefs.setString('auth_token', token);
    }
  }

  Map<String, String> _headers() {
    final h = <String, String>{
      'Content-Type': 'application/json',
      'X-Device-ID': _deviceId ?? 'unknown',
    };
    if (_token != null && _token!.isNotEmpty) {
      h['Authorization'] = 'Bearer $_token';
    }
    return h;
  }

  Future<ApiResult<dynamic>> _request(String method, String path, {Map<String, dynamic>? body}) async {
    try {
      final uri = Uri.parse('${AppConfig.baseUrl}$path');
      late http.Response res;
      if (method == 'GET') {
        res = await http.get(uri, headers: _headers()).timeout(const Duration(seconds: 15));
      } else if (method == 'PUT') {
        res = await http
            .put(uri, headers: _headers(), body: jsonEncode(body ?? {}))
            .timeout(const Duration(seconds: 15));
      } else {
        res = await http
            .post(uri, headers: _headers(), body: jsonEncode(body ?? {}))
            .timeout(const Duration(seconds: 15));
      }
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map<String, dynamic>) {
        if (decoded.containsKey('status')) {
          final ok = decoded['status'] == 'success' || decoded['status'] == 'ok';
          return ApiResult(
            success: ok,
            message: decoded['message']?.toString() ?? '',
            data: decoded['data'],
          );
        }
        if (decoded.containsKey('success')) {
          return ApiResult(
            success: decoded['success'] == true,
            message: '',
            data: decoded,
          );
        }
      }
      return ApiResult(success: res.statusCode < 400, message: '', data: decoded);
    } catch (e) {
      return ApiResult(success: false, message: 'خطا در ارتباط با سرور: $e');
    }
  }

  // ---------- Auth ----------
  Future<ApiResult<dynamic>> register({
    required String phone,
    required String password,
    String? name,
  }) async {
    final res = await _request('POST', '/api/v1/register', body: {
      'phone_number': phone,
      'password': password,
      if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
    });
    if (res.success && res.data is Map && res.data['token'] != null) {
      await setToken(res.data['token'].toString());
    }
    return res;
  }

  Future<ApiResult<dynamic>> login({required String identity, required String password}) async {
    final res = await _request('POST', '/api/v1/login', body: {
      'email': identity,
      'password': password,
    });
    if (res.success && res.data is String) {
      await setToken(res.data);
    }
    return res;
  }

  Future<ApiResult<dynamic>> sendOtp(String identity) =>
      _request('POST', '/api/v1/login/send-otp', body: {'identity': identity});

  Future<ApiResult<dynamic>> verifyOtp({required String identity, required String code}) async {
    final res = await _request('POST', '/api/v1/login/verify-otp', body: {
      'identity': identity,
      'otp_code': code,
    });
    if (res.success && res.data is String) {
      await setToken(res.data);
    }
    return res;
  }

  Future<ApiResult<dynamic>> getUser() => _request('GET', '/api/v1/user');
  Future<ApiResult<dynamic>> updateUserName(String name) => _request('PUT', '/api/v1/user', body: {'name': name});
  Future<ApiResult<dynamic>> sendHeartbeat() => _request('POST', '/api/v1/stats/heartbeat');

  // ---------- Plans ----------
  Future<ApiResult<dynamic>> getPlans() => _request('GET', '/api/v1/plans');
  Future<ApiResult<dynamic>> getMyPlan() => _request('GET', '/api/v1/user/plan');
  Future<ApiResult<dynamic>> verifyPlan() => _request('POST', '/api/v1/verify-plan');
  Future<ApiResult<dynamic>> purchasePlan(String planId) =>
      _request('POST', '/api/v1/plans/purchase', body: {'planId': planId});

  // ---------- Lobby ----------
  Future<ApiResult<dynamic>> createLobby(String lobbyType) =>
      _request('POST', '/api/v1/lobby/create-token', body: {'lobbyType': lobbyType});

  Future<ApiResult<dynamic>> joinLobby(String code) =>
      _request('POST', '/api/v1/lobby/join-token', body: {'code': code.trim().toUpperCase()});

  Future<ApiResult<dynamic>> getActiveLobbies() => _request('GET', '/api/v1/lobby/active');

  // ---------- Ranking ----------
  Future<ApiResult<dynamic>> getRanking() => _request('GET', '/api/v1/ranking');
  Future<ApiResult<dynamic>> getMyRank() => _request('GET', '/api/v1/ranking/me');

  // ---------- Music ----------
  Future<ApiResult<dynamic>> getMusicList(String kind, {String? categoryId, String? search}) {
    final q = search != null && search.isNotEmpty ? '?search=${Uri.encodeComponent(search)}' : '';
    if (kind == 'category' && categoryId != null) {
      return _request('GET', '/api/v1/lobby/music/category/$categoryId$q');
    }
    return _request('GET', '/api/v1/lobby/music/$kind$q');
  }

  Future<ApiResult<dynamic>> getMusicCategories() => _request('GET', '/api/v1/lobby/music-categories');
  Future<ApiResult<dynamic>> getPopularArtists() => _request('GET', '/api/v1/lobby/artists/popular');
  Future<ApiResult<dynamic>> getArtists({String? search}) {
    final q = search != null && search.isNotEmpty ? '?search=${Uri.encodeComponent(search)}' : '';
    return _request('GET', '/api/v1/lobby/artists$q');
  }

  Future<ApiResult<dynamic>> getArtistDetail(String id) => _request('GET', '/api/v1/lobby/artist/$id');
  Future<ApiResult<dynamic>> playMusic(String id) => _request('POST', '/api/v1/lobby/music/$id/play');
  Future<ApiResult<dynamic>> getFollowStatus(String artistId) =>
      _request('GET', '/api/v1/lobby/artist/$artistId/follow-status');
  Future<ApiResult<dynamic>> followArtist(String artistId) =>
      _request('POST', '/api/v1/lobby/artist/$artistId/follow');
  Future<ApiResult<dynamic>> unfollowArtist(String artistId) =>
      _request('POST', '/api/v1/lobby/artist/$artistId/unfollow');
}
