// main.dart — Application entry point with Green & White Theme, Dark Mode & OAuth listener.

import 'dart:async';
import 'package:flutter/foundation.dart'
    show FlutterError, PlatformDispatcher, TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'core/constants/app_colors.dart';
import 'core/services/supabase_service.dart';
import 'core/widgets/editorial_ui.dart';
import 'features/admin/admin_home_screen.dart';
import 'features/auth/login_screen.dart';
import 'features/landing/landing_screen.dart';
import 'features/teacher/teacher_home_screen.dart';
import 'models/user_profile.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    debugPrint('[FlutterError] ${details.exceptionAsString()}');
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('[PlatformError] $error');
    return true;
  };

  runApp(IcdlAttendanceApp(bootstrapFuture: _bootstrapAppServices()));
}

class AppBootstrapResult {
  final UserProfile? cachedUser;
  final ThemeMode themeMode;
  const AppBootstrapResult({this.cachedUser, this.themeMode = ThemeMode.system});
}

Future<AppBootstrapResult> _bootstrapAppServices() async {
  try {
    await SupabaseService.initialize().timeout(const Duration(seconds: 4));
  } catch (_) {}

  await AppColors.loadSavedPreferences();

  ThemeMode initialTheme = ThemeMode.system;
  try {
    final prefs = await SharedPreferences.getInstance().timeout(const Duration(seconds: 2));
    final saved = prefs.getString('icdl_theme_mode');
    if (saved == 'dark') {
      initialTheme = ThemeMode.dark;
    } else if (saved == 'light') {
      initialTheme = ThemeMode.light;
    }
  } catch (_) {}

  UserProfile? cachedUser;
  try {
    cachedUser = await SupabaseService().getCachedUser().timeout(const Duration(seconds: 2));
  } catch (_) {}

  return AppBootstrapResult(cachedUser: cachedUser, themeMode: initialTheme);
}

class IcdlAttendanceApp extends StatefulWidget {
  final UserProfile? initialUser;
  final ThemeMode initialThemeMode;
  final bool? showLandingPageOverride;
  final Future<AppBootstrapResult>? bootstrapFuture;
  const IcdlAttendanceApp({
    super.key,
    this.initialUser,
    this.initialThemeMode = ThemeMode.system,
    this.showLandingPageOverride,
    this.bootstrapFuture,
  });

  @override
  State<IcdlAttendanceApp> createState() => _IcdlAttendanceAppState();
}

class _IcdlAttendanceAppState extends State<IcdlAttendanceApp> {
  UserProfile? _currentUser;
  late ThemeMode _themeMode;
  StreamSubscription<AuthState>? _authSubscription;
  bool _isCheckingInitialAuth = true;
  bool _isSplashTimeElapsed = false;
  bool _showLoginScreen = false;
  int _loginInitialTab = 0;

  bool get _useLandingPage => widget.showLandingPageOverride ?? kIsWeb;

  @override
  void initState() {
    super.initState();
    _currentUser = widget.initialUser;
    _themeMode = widget.initialThemeMode;
    _startSplashTimer();
    _runBootstrapOrSetupAuth();
  }

  Future<void> _runBootstrapOrSetupAuth() async {
    if (widget.bootstrapFuture != null) {
      try {
        final result = await widget.bootstrapFuture!;
        if (!mounted) return;
        setState(() {
          if (result.cachedUser != null) {
            _currentUser = result.cachedUser;
          }
          _themeMode = result.themeMode;
        });
      } catch (_) {}
    }
    if (mounted) {
      _setupAuthListener();
    }
  }

  void _startSplashTimer() {
    // On Web, the HTML editorial loader handles boot cleanly without a second splash delay.
    if (kIsWeb) {
      _isSplashTimeElapsed = true;
      _isCheckingInitialAuth = false;
      return;
    }
    Future.delayed(const Duration(milliseconds: 800), () {
      if (mounted) {
        setState(() => _isSplashTimeElapsed = true);
      }
    });
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    super.dispose();
  }

  void _setupAuthListener() {
    try {
      final client = Supabase.instance.client;

      final initialSession = client.auth.currentSession;
      if (initialSession != null && !initialSession.isExpired) {
        _loadUserProfile(initialSession.user.id);
      } else {
        SupabaseService().clearCachedUser();
        _currentUser = null;
        setState(() => _isCheckingInitialAuth = false);
      }

      // Listen for OAuth callbacks and verified JWT session state changes
      _authSubscription = client.auth.onAuthStateChange.listen((data) {
        final session = data.session;
        if (session != null) {
          _loadUserProfile(session.user.id);
        } else {
          if (data.event == AuthChangeEvent.signedOut) {
            SupabaseService().clearCachedUser();
            if (mounted) {
              setState(() {
                _currentUser = null;
                _isCheckingInitialAuth = false;
              });
            }
          }
        }
      });
    } catch (_) {
      if (mounted) setState(() => _isCheckingInitialAuth = false);
    }
  }

  Future<void> _loadUserProfile(String userId) async {
    final profile = await SupabaseService().fetchCurrentUserProfile(userId);
    if (profile != null) {
      await SupabaseService().saveCachedUser(profile);
      if (mounted) {
        setState(() {
          _currentUser = profile;
          _isCheckingInitialAuth = false;
        });
      }
    } else {
      if (mounted) {
        setState(() => _isCheckingInitialAuth = false);
      }
    }
  }

  void _onLoginSuccess(UserProfile user) {
    SupabaseService().saveCachedUser(user);
    setState(() {
      _currentUser = user;
    });
  }

  void _onLogout() {
    SupabaseService().logout();
    setState(() {
      _currentUser = null;
      _showLoginScreen = false;
    });
  }

  bool _isEffectiveDark(BuildContext context) {
    if (_themeMode == ThemeMode.dark) return true;
    if (_themeMode == ThemeMode.light) return false;
    return MediaQuery.maybePlatformBrightnessOf(context) == Brightness.dark;
  }

  void _toggleTheme(BuildContext context) {
    final currentlyDark = _isEffectiveDark(context);
    final nextMode = currentlyDark ? ThemeMode.light : ThemeMode.dark;
    setState(() {
      _themeMode = nextMode;
    });
    SharedPreferences.getInstance()
        .then((prefs) => prefs.setString('icdl_theme_mode', nextMode == ThemeMode.dark ? 'dark' : 'light'))
        .catchError((_) => false);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        AppColors.themeNotifier,
        AppColors.fontNotifier,
      ]),
      builder: (context, _) {
        final effectiveDark = _isEffectiveDark(context);
        final activeFont = AppColors.activeFont;
        return MaterialApp(
          title: 'ICDL',
          debugShowCheckedModeBanner: false,
          scrollBehavior: const _EditorialScrollBehavior(),
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: 0.9,
            maxScaleFactor: 1.35,
            child: child ?? const SizedBox.shrink(),
          ),
          themeMode: _themeMode,

          // -------------------------------------------------------------------
          // LIGHT THEME
          // -------------------------------------------------------------------
          theme: ThemeData(
            useMaterial3: true,
            brightness: Brightness.light,
            fontFamily: activeFont.bodyFont,
            fontFamilyFallback: activeFont.bodyFallback,
            scaffoldBackgroundColor: AppColors.lightBackground,
            colorScheme: ColorScheme.light(
              primary: AppColors.emeraldDark,
              onPrimary: Colors.white,
              primaryContainer: AppColors.mintSoft,
              onPrimaryContainer: AppColors.forestGreen,
              secondary: AppColors.emerald,
              onSecondary: Colors.white,
              surface: AppColors.lightSurface,
              onSurface: AppColors.lightTextPrimary,
            ),
            appBarTheme: AppBarTheme(
              backgroundColor: Colors.transparent,
              foregroundColor: AppColors.lightTextPrimary,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              centerTitle: false,
            ),
            cardTheme: CardThemeData(
              color: AppColors.lightCard,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
                side: BorderSide(color: AppColors.lightBorder, width: 1.0),
              ),
            ),
            textTheme: TextTheme(
              bodyLarge: TextStyle(fontSize: 16, height: 1.5, color: AppColors.lightTextPrimary, fontWeight: FontWeight.w500),
              bodyMedium: TextStyle(fontSize: 15, height: 1.48, color: AppColors.lightTextPrimary, fontWeight: FontWeight.w500),
              bodySmall: TextStyle(fontSize: 13.5, height: 1.45, color: AppColors.lightTextSecondary, fontWeight: FontWeight.w500),
              titleLarge: TextStyle(fontSize: 20, color: AppColors.lightTextPrimary, fontWeight: FontWeight.w700),
              titleMedium: TextStyle(fontSize: 16, color: AppColors.lightTextPrimary, fontWeight: FontWeight.w700),
              titleSmall: TextStyle(fontSize: 14, color: AppColors.lightTextSecondary, fontWeight: FontWeight.w600),
            ),
            elevatedButtonTheme: ElevatedButtonThemeData(
              style: ElevatedButton.styleFrom(
                elevation: 0,
                minimumSize: const Size(40, 44),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
              ),
            ),
            outlinedButtonTheme: OutlinedButtonThemeData(
              style: OutlinedButton.styleFrom(
                backgroundColor: AppColors.lightCardMuted,
                foregroundColor: AppColors.lightTextPrimary,
                side: BorderSide.none,
                minimumSize: const Size(40, 44),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
              ),
            ),
            textButtonTheme: TextButtonThemeData(
              style: TextButton.styleFrom(
                minimumSize: const Size(40, 40),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
              ),
            ),
            iconButtonTheme: IconButtonThemeData(
              style: IconButton.styleFrom(
                minimumSize: const Size(40, 40),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
              ),
            ),
            chipTheme: ChipThemeData(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
            ),
            dialogTheme: DialogThemeData(
              backgroundColor: AppColors.lightCard,
              surfaceTintColor: Colors.transparent,
              insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
                side: BorderSide(color: AppColors.lightBorder),
              ),
            ),
            dividerColor: AppColors.lightBorder,
          ),

          // -------------------------------------------------------------------
          // DARK THEME
          // -------------------------------------------------------------------
          darkTheme: ThemeData(
            useMaterial3: true,
            brightness: Brightness.dark,
            fontFamily: activeFont.bodyFont,
            fontFamilyFallback: activeFont.bodyFallback,
            scaffoldBackgroundColor: AppColors.darkBackground,
            colorScheme: ColorScheme.dark(
              primary: AppColors.darkPrimary,
              onPrimary: AppColors.goldDarkText,
              primaryContainer: AppColors.darkEmeraldSoft,
              onPrimaryContainer: Colors.white,
              secondary: AppColors.emeraldLight,
              onSecondary: Colors.white,
              surface: AppColors.darkSurface,
              onSurface: AppColors.darkTextPrimary,
            ),
            appBarTheme: AppBarTheme(
              backgroundColor: Colors.transparent,
              foregroundColor: AppColors.darkTextPrimary,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              centerTitle: false,
            ),
            cardTheme: CardThemeData(
              color: AppColors.darkCard,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
                side: BorderSide(color: AppColors.darkBorder, width: 1.0),
              ),
            ),
            textTheme: TextTheme(
              bodyLarge: TextStyle(fontSize: 16, height: 1.5, color: AppColors.darkTextPrimary, fontWeight: FontWeight.w500),
              bodyMedium: TextStyle(fontSize: 15, height: 1.48, color: AppColors.darkTextPrimary, fontWeight: FontWeight.w500),
              bodySmall: TextStyle(fontSize: 13.5, height: 1.45, color: AppColors.darkTextSecondary, fontWeight: FontWeight.w500),
              titleLarge: TextStyle(fontSize: 20, color: AppColors.darkTextPrimary, fontWeight: FontWeight.w700),
              titleMedium: TextStyle(fontSize: 16, color: AppColors.darkTextPrimary, fontWeight: FontWeight.w700),
              titleSmall: TextStyle(fontSize: 14, color: AppColors.darkTextSecondary, fontWeight: FontWeight.w600),
            ),
            elevatedButtonTheme: ElevatedButtonThemeData(
              style: ElevatedButton.styleFrom(
                elevation: 0,
                minimumSize: const Size(40, 44),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
              ),
            ),
            outlinedButtonTheme: OutlinedButtonThemeData(
              style: OutlinedButton.styleFrom(
                backgroundColor: AppColors.darkCardMuted,
                foregroundColor: AppColors.darkTextPrimary,
                side: BorderSide.none,
                minimumSize: const Size(40, 44),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
              ),
            ),
            textButtonTheme: TextButtonThemeData(
              style: TextButton.styleFrom(
                minimumSize: const Size(40, 40),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
              ),
            ),
            iconButtonTheme: IconButtonThemeData(
              style: IconButton.styleFrom(
                minimumSize: const Size(40, 40),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
              ),
            ),
            chipTheme: ChipThemeData(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
            ),
            dialogTheme: DialogThemeData(
              backgroundColor: AppColors.darkCard,
              surfaceTintColor: Colors.transparent,
              insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
                side: BorderSide(color: AppColors.darkBorder),
              ),
            ),
            dividerColor: AppColors.darkBorder,
          ),

          home: (!_isSplashTimeElapsed || (_currentUser == null && _isCheckingInitialAuth))
              ? _SplashScreen(isDark: effectiveDark)
              : Builder(
                  builder: (appCtx) => EditorialPageTransitionSwitcher(
                    duration: const Duration(milliseconds: 180),
                    child: _buildCurrentScreen(appCtx),
                  ),
                ),
        );
      },
    );
  }

  Widget _buildCurrentScreen(BuildContext context) {
    final user = _currentUser;
    final isDark = _isEffectiveDark(context);

    if (user == null) {
      if (_useLandingPage && !_showLoginScreen) {
        return LandingScreen(
          key: const ValueKey('landing-page'),
          onOpenLogin: ({int initialTab = 0}) => setState(() {
            _loginInitialTab = initialTab;
            _showLoginScreen = true;
          }),
          isDarkMode: isDark,
          onToggleTheme: () => _toggleTheme(context),
        );
      }
      return LoginScreen(
        key: const ValueKey('login-page'),
        onLoginSuccess: _onLoginSuccess,
        isDarkMode: isDark,
        onToggleTheme: () => _toggleTheme(context),
        initialTab: _loginInitialTab,
        onBackToLanding: _useLandingPage
            ? () => setState(() => _showLoginScreen = false)
            : null,
      );
    }

    switch (user.role) {
      case UserRole.superAdmin:
        return AdminHomeScreen(
          key: ValueKey('admin-page-${user.id}'),
          admin: user,
          onLogout: _onLogout,
          isDarkMode: isDark,
          onToggleTheme: () => _toggleTheme(context),
        );
      case UserRole.manager:
      case UserRole.teacher:
        return TeacherHomeScreen(
          key: ValueKey('teacher-page-${user.id}'),
          teacher: user,
          onLogout: _onLogout,
          isDarkMode: isDark,
          onToggleTheme: () => _toggleTheme(context),
        );
    }
  }
}

class _EditorialScrollBehavior extends MaterialScrollBehavior {
  const _EditorialScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
      };

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    if (kIsWeb) {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        return const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
      }
      return const ClampingScrollPhysics();
    }
    return super.getScrollPhysics(context);
  }
}

// ---------------------------------------------------------------------------
// SPLASH / START SCREEN — Editorial Minimalist Start Screen
// ---------------------------------------------------------------------------
class _SplashScreen extends StatelessWidget {
  final bool isDark;
  const _SplashScreen({required this.isDark});

  @override
  Widget build(BuildContext context) {
    final bg = isDark ? AppColors.darkBackground : AppColors.lightBackground;
    final border = isDark ? AppColors.darkBorder : AppColors.lightBorder;
    final text = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
    final primary = isDark ? AppColors.darkPrimary : AppColors.lightPrimary;

    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'ICDL',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: text,
                      letterSpacing: 0.4,
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: 132,
                    child: LinearProgressIndicator(
                      minHeight: 2,
                      color: primary,
                      backgroundColor: border,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
