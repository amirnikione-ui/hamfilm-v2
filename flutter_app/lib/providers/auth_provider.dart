import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/api_client.dart';
import '../core/config.dart';

class AuthProvider extends ChangeNotifier {
  bool loading = true;
  bool authenticated = false;

  Map<String, dynamic>? user;
  Map<String, dynamic>? myPlan;
  Map<String, dynamic>? myRank;
  String selectedAvatar = AppConfig.avatars.first;

  Future<void> init() async {
    loading = true;
    notifyListeners();
    await ApiClient.instance.init();
    final prefs = await SharedPreferences.getInstance();
    selectedAvatar = prefs.getString('user_avatar') ?? AppConfig.avatars.first;

    if (ApiClient.instance.isLoggedIn) {
      final res = await ApiClient.instance.getUser();
      if (res.success && res.data is Map) {
        user = Map<String, dynamic>.from(res.data);
        authenticated = true;
        await refreshMeta();
      } else {
        await ApiClient.instance.setToken(null);
        authenticated = false;
      }
    }
    loading = false;
    notifyListeners();
  }

  Future<void> refreshMeta() async {
    final planRes = await ApiClient.instance.getMyPlan();
    if (planRes.success && planRes.data is Map) {
      myPlan = Map<String, dynamic>.from(planRes.data);
    } else {
      myPlan = null;
    }
    final rankRes = await ApiClient.instance.getMyRank();
    if (rankRes.success && rankRes.data is Map) {
      myRank = Map<String, dynamic>.from(rankRes.data);
    }
    notifyListeners();
  }

  Future<void> setAvatar(String path) async {
    selectedAvatar = path;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('user_avatar', path);
    notifyListeners();
  }

  Future<ApiResult<dynamic>> login(String identity, String password) async {
    final res = await ApiClient.instance.login(identity: identity, password: password);
    if (res.success) {
      final u = await ApiClient.instance.getUser();
      if (u.success && u.data is Map) {
        user = Map<String, dynamic>.from(u.data);
        authenticated = true;
        await refreshMeta();
        notifyListeners();
      }
    }
    return res;
  }

  Future<ApiResult<dynamic>> register(String phone, String password, String? name) async {
    final res = await ApiClient.instance.register(phone: phone, password: password, name: name);
    if (res.success) {
      final u = await ApiClient.instance.getUser();
      if (u.success && u.data is Map) {
        user = Map<String, dynamic>.from(u.data);
        authenticated = true;
        await refreshMeta();
        notifyListeners();
      }
    }
    return res;
  }

  Future<ApiResult<dynamic>> verifyOtp(String identity, String code) async {
    final res = await ApiClient.instance.verifyOtp(identity: identity, code: code);
    if (res.success) {
      final u = await ApiClient.instance.getUser();
      if (u.success && u.data is Map) {
        user = Map<String, dynamic>.from(u.data);
        authenticated = true;
        await refreshMeta();
        notifyListeners();
      }
    }
    return res;
  }

  Future<bool> updateName(String name) async {
    final res = await ApiClient.instance.updateUserName(name);
    if (res.success) {
      user = {...?user, 'name': name};
      notifyListeners();
      return true;
    }
    return false;
  }

  Future<void> logout() async {
    await ApiClient.instance.setToken(null);
    user = null;
    myPlan = null;
    myRank = null;
    authenticated = false;
    notifyListeners();
  }
}
