import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/api_client.dart';
import '../core/theme.dart';
import '../providers/auth_provider.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> with SingleTickerProviderStateMixin {
  late TabController _tabs;
  final _phoneCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _otpCtrl = TextEditingController();

  bool _useOtp = false;
  bool _otpSent = false;
  String? _devOtpCode;
  bool _hidePass = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabs.dispose();
    _phoneCtrl.dispose();
    _passCtrl.dispose();
    _nameCtrl.dispose();
    _otpCtrl.dispose();
    super.dispose();
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: error ? AppColors.crimson : AppColors.card,
      ),
    );
  }

  Future<void> _submitLogin() async {
    final id = _phoneCtrl.text.trim();
    if (id.isEmpty) {
      _toast('شماره موبایل یا ایمیل را وارد کنید', error: true);
      return;
    }
    setState(() => _busy = true);
    final auth = context.read<AuthProvider>();

    if (_useOtp) {
      if (!_otpSent) {
        final res = await ApiClient.instance.sendOtp(id);
        setState(() => _busy = false);
        if (res.success) {
          setState(() {
            _otpSent = true;
            if (res.data is Map && res.data['dev_code'] != null) {
              _devOtpCode = res.data['dev_code'].toString();
            }
          });
          _toast('کد تایید ارسال شد');
        } else {
          _toast(res.message, error: true);
        }
      } else {
        final res = await auth.verifyOtp(id, _otpCtrl.text.trim());
        setState(() => _busy = false);
        if (!res.success) _toast(res.message, error: true);
      }
      return;
    }

    final pass = _passCtrl.text;
    if (pass.isEmpty) {
      setState(() => _busy = false);
      _toast('رمز عبور را وارد کنید', error: true);
      return;
    }
    final res = await auth.login(id, pass);
    if (mounted) setState(() => _busy = false);
    if (!res.success) _toast(res.message, error: true);
  }

  Future<void> _submitRegister() async {
    final phone = _phoneCtrl.text.trim();
    final pass = _passCtrl.text;
    final name = _nameCtrl.text.trim();
    if (phone.isEmpty || pass.length < 6) {
      _toast('شماره موبایل معتبر و رمز حداقل ۶ کاراکتر وارد کنید', error: true);
      return;
    }
    setState(() => _busy = true);
    final res = await context.read<AuthProvider>().register(phone, pass, name);
    if (mounted) setState(() => _busy = false);
    if (!res.success) _toast(res.message, error: true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF141B2D), AppColors.bg],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  children: [
                    Container(
                      width: 88,
                      height: 88,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.card,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: AppColors.goldSoft, width: 1.5),
                        boxShadow: const [
                          BoxShadow(color: Color(0x33F5B700), blurRadius: 24, spreadRadius: 2),
                        ],
                      ),
                      child: Image.asset('assets/images/logo.png', fit: BoxFit.contain),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'هم‌فیلم',
                      style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: AppColors.textPrimary),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'تماشای گروهی فیلم و گوش دادن همزمان به موزیک',
                      style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 28),
                    Container(
                      decoration: BoxDecoration(
                        color: AppColors.card,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: AppColors.cardBorder),
                      ),
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        children: [
                          Container(
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: TabBar(
                              controller: _tabs,
                              onTap: (_) => setState(() {}),
                              indicator: BoxDecoration(
                                color: AppColors.gold,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              indicatorSize: TabBarIndicatorSize.tab,
                              dividerColor: Colors.transparent,
                              labelColor: Colors.black,
                              unselectedLabelColor: AppColors.textSecondary,
                              labelStyle: const TextStyle(fontWeight: FontWeight.w700),
                              tabs: const [
                                Tab(text: 'ورود'),
                                Tab(text: 'ثبت‌نام'),
                              ],
                            ),
                          ),
                          const SizedBox(height: 20),
                          TextField(
                            controller: _phoneCtrl,
                            keyboardType: TextInputType.text,
                            decoration: const InputDecoration(
                              labelText: 'شماره موبایل (مثال: 09123456789)',
                              prefixIcon: Icon(Icons.phone_android_rounded),
                            ),
                          ),
                          const SizedBox(height: 14),
                          if (_tabs.index == 1) ...[
                            TextField(
                              controller: _nameCtrl,
                              decoration: const InputDecoration(
                                labelText: 'نام نمایشی (اختیاری)',
                                prefixIcon: Icon(Icons.person_outline_rounded),
                              ),
                            ),
                            const SizedBox(height: 14),
                          ],
                          if (_tabs.index == 0 && _useOtp) ...[
                            if (_otpSent) ...[
                              if (_devOtpCode != null)
                                Container(
                                  width: double.infinity,
                                  margin: const EdgeInsets.only(bottom: 12),
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: AppColors.indigoSoft,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: AppColors.indigo),
                                  ),
                                  child: Text(
                                    'کد تایید آزمایشی: $_devOtpCode',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                                  ),
                                ),
                              TextField(
                                controller: _otpCtrl,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'کد تایید ۶ رقمی',
                                  prefixIcon: Icon(Icons.pin_outlined),
                                ),
                              ),
                              const SizedBox(height: 14),
                            ],
                          ] else ...[
                            TextField(
                              controller: _passCtrl,
                              obscureText: _hidePass,
                              decoration: InputDecoration(
                                labelText: 'رمز عبور',
                                prefixIcon: const Icon(Icons.lock_outline_rounded),
                                suffixIcon: IconButton(
                                  icon: Icon(_hidePass ? Icons.visibility_off : Icons.visibility),
                                  onPressed: () => setState(() => _hidePass = !_hidePass),
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                          ],
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton(
                              onPressed: _busy ? null : (_tabs.index == 0 ? _submitLogin : _submitRegister),
                              child: _busy
                                  ? const SizedBox(
                                      height: 20,
                                      width: 20,
                                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                                    )
                                  : Text(
                                      _tabs.index == 1
                                          ? 'ساخت حساب کاربری'
                                          : (_useOtp ? (_otpSent ? 'تایید و ورود' : 'ارسال کد تایید') : 'ورود به هم‌فیلم'),
                                    ),
                            ),
                          ),
                          if (_tabs.index == 0) ...[
                            const SizedBox(height: 8),
                            TextButton(
                              onPressed: () => setState(() {
                                _useOtp = !_useOtp;
                                _otpSent = false;
                                _devOtpCode = null;
                              }),
                              child: Text(
                                _useOtp ? 'ورود با رمز عبور' : 'ورود سریع با کد یکبار مصرف (OTP)',
                                style: const TextStyle(color: AppColors.gold),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
