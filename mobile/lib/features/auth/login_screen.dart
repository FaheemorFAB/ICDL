// login_screen.dart — Single Unified Credential Sign-In (Credentials Determine Role).

import 'package:material_ui/material_ui.dart';
import '../../core/constants/app_colors.dart';
import '../../core/services/supabase_service.dart';
import '../../core/widgets/editorial_ui.dart';
import '../../models/user_profile.dart';

class LoginScreen extends StatefulWidget {
  final Function(UserProfile user) onLoginSuccess;
  final bool isDarkMode;
  final VoidCallback onToggleTheme;
  final int initialTab;
  final VoidCallback? onBackToLanding;

  const LoginScreen({
    super.key,
    required this.onLoginSuccess,
    required this.isDarkMode,
    required this.onToggleTheme,
    this.initialTab = 0,
    this.onBackToLanding,
  });

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _idCtrl = TextEditingController();
  final _pwCtrl = TextEditingController();
  final _idFocus = FocusNode();
  final _pwFocus = FocusNode();

  bool _isLoading = false;
  bool _obscurePw = true;
  String? _errorMessage;

  @override
  void dispose() {
    _idCtrl.dispose();
    _pwCtrl.dispose();
    _idFocus.dispose();
    _pwFocus.dispose();
    super.dispose();
  }

  Future<void> _handleLogin() async {
    final id = _idCtrl.text.trim();
    final pw = _pwCtrl.text;
    if (id.isEmpty) {
      setState(() => _errorMessage = 'Enter your ID or email.');
      return;
    }
    if (pw.isEmpty) {
      setState(() => _errorMessage = 'Enter your password.');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      // Single login: credentials determine whether user is Admin, Manager, or Teacher.
      final user = await SupabaseService().loginWithCredentials(
        identifier: id,
        password: pw,
      );
      if (mounted) widget.onLoginSuccess(user);
    } catch (e) {
      if (mounted) {
        setState(() => _errorMessage = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDarkMode;
    final bg = isDark ? AppColors.darkBackground : AppColors.lightBackground;
    final cardBg = isDark ? AppColors.darkCard : AppColors.lightCard;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final brand = isDark ? AppColors.darkPrimary : AppColors.emeraldDark;
    final textMain = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final textSub = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: widget.onBackToLanding != null
            ? IconButton(
                icon: Icon(Icons.arrow_back_rounded, color: textMain, size: 20),
                tooltip: 'Back to Home',
                onPressed: widget.onBackToLanding,
              )
            : null,
        actions: [
          IconButton(
            icon: Icon(
              Icons.palette_outlined,
              color: textSub,
              size: 20,
            ),
            tooltip: 'Themes & Fonts',
            onPressed: () => openAppearanceCustomizerSheet(
              context,
              isDarkMode: isDark,
              onToggleLightDark: widget.onToggleTheme,
            ),
          ),
          IconButton(
            icon: Icon(
              isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              color: textSub,
              size: 20,
            ),
            tooltip: isDark ? 'Switch to Light Mode' : 'Switch to Dark Mode',
            onPressed: widget.onToggleTheme,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: IslamicLatticeBackground(
        isDark: isDark,
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isDesktop = constraints.maxWidth >= 900;

              final formSection = Center(
                child: SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  padding: EdgeInsets.symmetric(
                    horizontal: isDesktop ? 40 : 22,
                    vertical: 24,
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 400),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        EditorialEntrance(
                          index: 0,
                          child: Column(
                            crossAxisAlignment: isDesktop
                                ? CrossAxisAlignment.start
                                : CrossAxisAlignment.center,
                            children: [
                              Container(
                                width: 56,
                                height: 56,
                                padding: const EdgeInsets.all(2.5),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(8),
                                  color: EditorialTokens.gold(isDark),
                                  border: Border.all(
                                    color: EditorialTokens.gold(isDark).withValues(alpha: 0.7),
                                  ),
                                ),
                                child: Container(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(6),
                                    color: Colors.white,
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: Image.asset(
                                    'assets/images/logo.png',
                                    fit: BoxFit.cover,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                              Text(
                                'ICDL Attendance Portal',
                                textAlign: isDesktop ? TextAlign.left : TextAlign.center,
                                style: EditorialTokens.serifDisplay(
                                  fontSize: 26,
                                  color: textMain,
                                  letterSpacing: -0.3,
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                'Sign in with your assigned credentials',
                                textAlign: isDesktop ? TextAlign.left : TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                  color: textSub,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 24),
                        EditorialEntrance(
                          index: 1,
                          child: Container(
                            padding: const EdgeInsets.all(24),
                            decoration: BoxDecoration(
                              color: cardBg,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (_errorMessage != null) ...[
                                  _buildErrorBanner(_errorMessage!, isDark),
                                  const SizedBox(height: 16),
                                ],
                                _buildField(
                                  label: 'ID or Email',
                                  hint: 'ADMIN-001, T-1001, M-1001 or email',
                                  ctrl: _idCtrl,
                                  focus: _idFocus,
                                  nextFocus: _pwFocus,
                                  icon: Icons.badge_outlined,
                                  isDark: isDark,
                                  brand: brand,
                                  border: border,
                                  textMain: textMain,
                                  textSub: textSub,
                                ),
                                const SizedBox(height: 14),
                                _buildField(
                                  label: 'Password',
                                  hint: '••••••••',
                                  ctrl: _pwCtrl,
                                  focus: _pwFocus,
                                  icon: Icons.lock_outline_rounded,
                                  isDark: isDark,
                                  brand: brand,
                                  border: border,
                                  textMain: textMain,
                                  textSub: textSub,
                                  obscure: _obscurePw,
                                  textAction: TextInputAction.done,
                                  onSubmit: (_) => _handleLogin(),
                                  suffix: IconButton(
                                    icon: Icon(
                                      _obscurePw
                                          ? Icons.visibility_outlined
                                          : Icons.visibility_off_outlined,
                                      size: 18,
                                      color: textSub,
                                    ),
                                    onPressed: () => setState(() => _obscurePw = !_obscurePw),
                                  ),
                                ),
                                const SizedBox(height: 20),
                                EditorialPressScale(
                                  onTap: _isLoading ? null : _handleLogin,
                                  child: SizedBox(
                                    height: 48,
                                    child: ElevatedButton(
                                      onPressed: _isLoading ? null : _handleLogin,
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: EditorialTokens.primary(isDark),
                                        foregroundColor: EditorialTokens.ctaFg(isDark),
                                        elevation: 0,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                      ),
                                      child: _isLoading
                                          ? SizedBox(
                                              width: 20,
                                              height: 20,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: EditorialTokens.ctaFg(isDark),
                                              ),
                                            )
                                          : const Text(
                                              'Sign In',
                                              style: TextStyle(
                                                fontSize: 14.5,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );

              if (!isDesktop) {
                return formSection;
              }

              final panelBg = AppColors.heroPanelBg(isDark);
              final panelBorder = isDark
                  ? AppColors.darkBorder
                  : AppColors.lightPrimary.withValues(alpha: 0.45);

              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    flex: 5,
                    child: Container(
                      margin: const EdgeInsets.fromLTRB(28, 8, 0, 28),
                      decoration: BoxDecoration(
                        color: panelBg,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: panelBorder),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: IslamicLatticeBackground(
                        isDark: true,
                        child: Padding(
                          padding: const EdgeInsets.all(44),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(
                                    color: EditorialTokens.gold(true).withValues(alpha: 0.45),
                                  ),
                                ),
                                child: Text(
                                  'ICDL PORTAL',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 1.3,
                                    color: EditorialTokens.gold(true),
                                  ),
                                ),
                              ),
                              const Spacer(),
                              Text(
                                'Shift Attendance,\nDesigned for\nEveryday Clarity.',
                                style: EditorialTokens.serifDisplay(
                                  fontSize: 38,
                                  color: const Color(0xFFF4F5F0),
                                  height: 1.10,
                                  letterSpacing: -0.5,
                                ),
                              ),
                              const SizedBox(height: 22),
                              _panelAssuranceRow(Icons.my_location_outlined, 'Fajr · Asr · Maghrib 10m GPS check-in'),
                              const SizedBox(height: 10),
                              _panelAssuranceRow(Icons.verified_user_outlined, 'Admin, Manager & Teacher access'),
                              const SizedBox(height: 10),
                              _panelAssuranceRow(Icons.table_chart_outlined, 'Closed-app alerts & Excel (.xls) exports'),
                              const Spacer(),
                              Text(
                                'ICDL · Academic Governance System',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: Colors.white.withValues(alpha: 0.72),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(flex: 6, child: formSection),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _panelAssuranceRow(IconData icon, String label) {
    return Row(
      children: [
        Icon(icon, size: 16, color: EditorialTokens.gold(true)),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              color: Colors.white.withValues(alpha: 0.88),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildErrorBanner(String msg, bool isDark) {
    final bg = isDark ? const Color(0xFF2B1215) : const Color(0xFFFEF2F2);
    final border = isDark ? const Color(0xFF7F1D1D) : const Color(0xFFFCA5A5);
    final fg = isDark ? const Color(0xFFFCA5A5) : const Color(0xFF991B1B);
    final iconCol = isDark ? AppColors.absentDark : const Color(0xFFDC2626);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: border),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, color: iconCol, size: 17),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              msg,
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: fg),
            ),
          ),
          GestureDetector(
            onTap: () => setState(() => _errorMessage = null),
            child: Icon(Icons.close_rounded, size: 16, color: fg),
          ),
        ],
      ),
    );
  }

  Widget _buildField({
    required String label,
    required String hint,
    required TextEditingController ctrl,
    required FocusNode focus,
    required IconData icon,
    required bool isDark,
    required Color brand,
    required Color border,
    required Color textMain,
    required Color textSub,
    FocusNode? nextFocus,
    bool obscure = false,
    TextInputAction textAction = TextInputAction.next,
    Widget? suffix,
    ValueChanged<String>? onSubmit,
  }) {
    final fill = isDark ? AppColors.darkBackground : AppColors.lightBackground;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: textSub),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: ctrl,
          focusNode: focus,
          obscureText: obscure,
          textInputAction: textAction,
          onSubmitted: onSubmit ??
              (_) {
                if (nextFocus != null) FocusScope.of(context).requestFocus(nextFocus);
              },
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: textMain),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(fontSize: 15, color: textSub.withValues(alpha: 0.55)),
            prefixIcon: Icon(icon, size: 18, color: brand),
            suffixIcon: suffix,
            filled: true,
            fillColor: fill,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: BorderSide(color: border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: BorderSide(color: border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: BorderSide(color: brand, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }
}
