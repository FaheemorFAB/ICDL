// supabase_service.dart — Pure Production Supabase Integration.
// High-precision geofencing, dynamic subjects management, and native Supabase authentication.

import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/user_profile.dart';
import '../constants/campus_time.dart';
import '../../models/attendance_record.dart';
import '../../models/campus.dart';
import '../../models/subject.dart';
import '../../models/timetable_entry.dart';
import '../../models/class_attendance_record.dart';
import 'notification_service.dart';

const List<String> kDefaultSubjects = [
  'Al-Qur\'an & Tajweed',
  'Hadith & Sunnah',
  'Arabic Language & Grammar',
];

class SupabaseService {
  static final SupabaseService _instance = SupabaseService._internal();
  factory SupabaseService() => _instance;
  SupabaseService._internal();

  static const String _supabaseUrl = 'https://jgmjlxwufolvrltaqqpe.supabase.co';
  static const String _supabaseKey = 'sb_publishable_Far7rv22_Q0QazL1XwR_HA_J1XkZhGf';

  static bool _isInitialized = false;

  static Future<void> initialize() async {
    if (_isInitialized) return;
    try {
      await Supabase.initialize(url: _supabaseUrl, publishableKey: _supabaseKey);
      _isInitialized = true;
      debugPrint('[Supabase] Initialized with $_supabaseUrl');
    } catch (e) {
      debugPrint('[Supabase] Initialization error: $e');
    }
  }

  SupabaseClient? get _client {
    if (!_isInitialized) return null;
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  /// Exposes the initialized Supabase client for live subscriptions.
  SupabaseClient? get client => _client;

  UserProfile? _currentUser;
  UserProfile? get currentUser => _currentUser;
  bool get isLoggedIn => _currentUser != null;

  String _generateUuid() {
    final r = math.Random.secure();
    String hex(int count) =>
        List.generate(count, (_) => r.nextInt(16).toRadixString(16)).join();
    final variant = (8 + r.nextInt(4)).toRadixString(16);
    return '${hex(8)}-${hex(4)}-4${hex(3)}-$variant${hex(3)}-${hex(12)}';
  }

  // ---------------------------------------------------------------------------
  // AUTHENTICATION (SUPABASE NATIVE)
  // ---------------------------------------------------------------------------

  static const String _kCachedUserKey = 'icdl_cached_user_profile';

  Future<void> saveCachedUser(UserProfile user) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kCachedUserKey, jsonEncode(user.toJson()));
    } catch (e) {
      debugPrint('[Cache] Error saving user: $e');
    }
  }

  Future<UserProfile?> getCachedUser() async {
    try {
      final session = _client?.auth.currentSession;
      if (session == null || session.isExpired) {
        await clearCachedUser();
        return null;
      }
      final prefs = await SharedPreferences.getInstance();
      final str = prefs.getString(_kCachedUserKey);
      if (str != null && str.isNotEmpty) {
        final Map<String, dynamic> json = jsonDecode(str);
        final profile = UserProfile.fromJson(json);
        if (profile.id == session.user.id && profile.isActive) {
          _currentUser = profile;
          return profile;
        }
      }
      await clearCachedUser();
    } catch (e) {
      debugPrint('[Cache] Error reading user: $e');
    }
    return null;
  }

  Future<void> clearCachedUser() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kCachedUserKey);
    } catch (_) {}
  }

  /// Login strictly via Issued ID (e.g. ADMIN-001, T-1001) or Email + verified Password.
  /// When [expectedRole] is provided, blocks cross-portal login (e.g. Admin via Teacher tab).
  Future<UserProfile> loginWithCredentials({
    required String identifier,
    required String password,
    UserRole? expectedRole,
  }) async {
    final clean = identifier.trim();
    final rawPw = password;
    final trimmedPw = password.trim();
    if (_client == null) {
      throw Exception('Server connection unavailable. Please check your internet connection.');
    }
    if (clean.isEmpty ||
        clean.length > 120 ||
        !RegExp(r'^[A-Za-z0-9._@+\-]+$').hasMatch(clean)) {
      throw Exception('Invalid ID or email format.');
    }
    if (trimmedPw.isEmpty) {
      throw Exception('Password is required.');
    }

    try {
      String authEmail = clean.toLowerCase();

      // If identifier is an Issued ID (e.g. ADMIN-001 or T-1001), resolve to auth email
      if (!clean.contains('@')) {
        final up = clean.toUpperCase();
        if (up == 'ADMIN-001' || up == 'SUPERADMIN' || up == 'ADMIN') {
          authEmail = 'admin@icdl.org';
        } else if (up == 'T-1001' || up == 'TEACHER') {
          authEmail = 'teacher@icdl.org';
        } else {
          final resolved = await _client!.rpc(
            'resolve_identifier_login',
            params: {'p_identifier': up},
          );
          if (resolved != null && resolved.toString().contains('@')) {
            authEmail = resolved.toString().trim().toLowerCase();
          } else {
            throw Exception('Invalid credentials. Please verify your ID/Email and password.');
          }
        }
      }

      AuthResponse? authResponse;
      AuthException? firstAuthError;
      final List<String> userEnteredPasswords = [
        rawPw,
        if (trimmedPw != rawPw) trimmedPw,
      ];

      for (final pw in userEnteredPasswords) {
        try {
          authResponse = await _client!.auth.signInWithPassword(
            email: authEmail,
            password: pw,
          );
          if (authResponse.user != null) break;
        } on AuthException catch (e) {
          firstAuthError ??= e;
        }
      }

      final user = authResponse?.user;
      if (user == null) {
        if (firstAuthError != null) throw firstAuthError;
        throw Exception('Invalid credentials. Please verify your ID/Email and password.');
      }

      final profileData = await _client!
          .from('profiles')
          .select()
          .eq('id', user.id)
          .maybeSingle();

      if (profileData == null) {
        await _client!.auth.signOut();
        throw Exception('Account profile not found. Please contact administrator.');
      }

      final profile = UserProfile.fromJson(profileData);
      if (!profile.isActive) {
        await _client!.auth.signOut();
        throw Exception('Your account is inactive. Please contact administrator.');
      }

      if (expectedRole != null && profile.role != expectedRole) {
        await _client!.auth.signOut();
        await clearCachedUser();
        _currentUser = null;
        throw Exception(
          expectedRole == UserRole.superAdmin
              ? 'Access denied. Only Super Admin accounts can sign in here.'
              : 'This account belongs to Super Admin.',
        );
      }

      _currentUser = profile;
      await saveCachedUser(profile);
      return profile;
    } on AuthException catch (e) {
      throw Exception(_mapAuthError(e.message));
    } catch (e) {
      if (e is Exception) rethrow;
      throw Exception('Login failed. Please check your credentials and try again.');
    }
  }

  /// Direct Teacher Sign Up using Supabase Auth.
  Future<UserProfile> registerTeacher({
    required String email,
    required String password,
    required String fullName,
    String? department,
    String? issuedId,
  }) async {
    if (_client == null) throw Exception('No server connection');

    final cleanEmail = email.trim().toLowerCase();
    final cleanName = fullName.trim();
    final cleanDept = (department ?? 'Islamic Studies').trim();
    final cleanId = issuedId?.trim() ?? 'T-${DateTime.now().millisecondsSinceEpoch.toString().substring(8)}';

    try {
      final res = await _client!.auth.signUp(
        email: cleanEmail,
        password: password,
        data: {
          'full_name': cleanName,
          'issued_id': cleanId,
          'department': cleanDept,
          'role': 'teacher',
        },
      );

      if (res.user == null) {
        throw Exception('Unable to create account. Please try again.');
      }

      final profile = UserProfile(
        id: res.user!.id,
        email: cleanEmail,
        issuedId: cleanId,
        fullName: cleanName,
        role: UserRole.teacher,
        department: cleanDept,
        assignedClasses: const [],
      );

      if (res.session != null) {
        _currentUser = profile;
      }

      return profile;
    } on AuthException catch (e) {
      throw Exception(_mapAuthError(e.message));
    } catch (e) {
      if (e is Exception) rethrow;
      throw Exception('Registration failed: $e');
    }
  }

  /// Fetches and caches the user's institutional profile from database by Auth UUID or Issued ID.
  Future<UserProfile?> fetchCurrentUserProfile(String userId) async {
    if (_client == null) return null;
    try {
      final cleanId = userId.trim();
      final isUuid = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(cleanId);
      final data = await (isUuid
          ? _client!.from('profiles').select().eq('id', cleanId).maybeSingle()
          : _client!.from('profiles').select().eq('issued_id', cleanId.toUpperCase()).maybeSingle());

      if (data != null) {
        _currentUser = UserProfile.fromJson(data);
        await saveCachedUser(_currentUser!);
        return _currentUser;
      }
    } catch (e) {
      debugPrint('[Auth] Error fetching profile: $e');
    }
    return null;
  }

  Future<void> logout() async {
    _currentUser = null;
    await NotificationService().stopAll();
    await clearCachedUser();
    try {
      await _client?.auth.signOut();
    } catch (_) {}
  }

  String _mapAuthError(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('invalid login') || lower.contains('invalid credentials')) {
      return 'Invalid credentials. Please verify your ID/Email and password.';
    }
    if (lower.contains('email not confirmed')) {
      return 'Account email confirmation is pending. Super Admin must run supabase_schema.sql in Supabase SQL Editor.';
    }
    if (lower.contains('already registered') || lower.contains('user already exists')) {
      return 'An account with this email already exists. Please sign in instead.';
    }
    if (lower.contains('rate limit')) {
      return 'Too many attempts. Please wait a few moments and try again.';
    }
    return 'Authentication failed. Please verify your credentials and try again.';
  }

  // ---------------------------------------------------------------------------
  // SUBJECTS & MODULES MANAGEMENT (DYNAMIC CRUD BY SUPER ADMIN)
  // ---------------------------------------------------------------------------

  Future<List<Subject>> getSubjects() async {
    if (_client != null) {
      try {
        final List<dynamic> data = await _client!
            .from('subjects')
            .select()
            .order('name');

        if (data.isNotEmpty) {
          return data.map((json) => Subject.fromJson(json)).toList();
        }
      } catch (e) {
        debugPrint('[Subjects] Remote fetch note: $e');
      }
    }

    // Default fallback list
    return kDefaultSubjects.map((name) => Subject(
      id: name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '-'),
      name: name,
      department: 'Islamic Studies',
      isActive: true,
    )).toList();
  }

  Future<Subject> createSubject({
    required String name,
    String? code,
    String? department,
    String? description,
  }) async {
    if (_client == null) throw Exception('No server connection');

    final cleanName = name.trim();
    if (cleanName.isEmpty) throw Exception('Subject name cannot be empty');

    final payload = {
      'name': cleanName,
      'code': code?.trim().toUpperCase(),
      'department': department?.trim(),
      'description': description?.trim(),
      'is_active': true,
    };

    final data = await _client!
        .from('subjects')
        .insert(payload)
        .select()
        .single();

    return Subject.fromJson(data);
  }

  Future<void> updateSubject({
    required String id,
    required String name,
    String? code,
    String? department,
    String? description,
    bool? isActive,
  }) async {
    if (_client == null) throw Exception('No server connection');

    final updates = <String, dynamic>{
      'name': name.trim(),
      'code': code?.trim().toUpperCase(),
      'department': department?.trim(),
      'description': description?.trim(),
      'updated_at': CampusTime.utcIsoNow(),
    };
    if (isActive != null) updates['is_active'] = isActive;

    final isUuid = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(id);
    if (isUuid) {
      await _client!.from('subjects').update(updates).eq('id', id);
    } else {
      updates['is_active'] = isActive ?? true;
      await _client!.from('subjects').upsert(updates, onConflict: 'name');
    }
  }

  Future<void> deleteSubject(String id) async {
    if (_client == null) throw Exception('No server connection');
    final isUuid = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(id);
    if (isUuid) {
      await _client!.from('subjects').delete().eq('id', id);
    }
  }

  // ---------------------------------------------------------------------------
  // CAMPUS MANAGEMENT
  // ---------------------------------------------------------------------------

  Future<Campus> getActiveCampus() async {
    if (_client != null) {
      try {
        final data = await _client!
            .from('campuses')
            .select()
            .eq('is_active', true)
            .order('created_at', ascending: false)
            .limit(1)
            .maybeSingle();

        if (data != null) {
          return Campus.fromJson(data);
        }
      } catch (e) {
        debugPrint('[Campus] Remote fetch error: $e');
      }
    }
    return Campus.defaultCampus;
  }

  Future<void> updateCampusCoordinates({
    required String campusId,
    required double latitude,
    required double longitude,
    String? name,
    String? address,
    double radiusMeters = 100.0,
  }) async {
    if (_client == null) throw Exception('No server connection');

    final updates = <String, dynamic>{
      'latitude': latitude,
      'longitude': longitude,
      'radius_meters': radiusMeters,
      'updated_at': CampusTime.utcIsoNow(),
    };
    if (name != null && name.isNotEmpty) updates['name'] = name;
    if (address != null && address.isNotEmpty) updates['address'] = address;

    await _client!.from('campuses').update(updates).eq('id', campusId);
  }

  // ---------------------------------------------------------------------------
  // TEACHER DIRECTORY & CLASS ASSIGNMENT (MANAGED BY SUPER ADMIN)
  // ---------------------------------------------------------------------------

  Future<List<UserProfile>> getTeachersList() async {
    if (_client == null) throw Exception('No server connection');

    try {
      final List<dynamic> data = await _client!
          .from('profiles')
          .select()
          .inFilter('role', ['teacher', 'manager'])
          .order('full_name');

      return data.map((json) => UserProfile.fromJson(json)).toList();
    } catch (e) {
      debugPrint('[Teachers] Error: $e');
      return [];
    }
  }

  /// Super Admin creates a Teacher or Manager with direct credentials, badge role, and assigned subjects.
  Future<void> adminCreateTeacher({
    required String email,
    required String password,
    required String fullName,
    required String issuedId,
    required String department,
    required List<String> assignedClasses,
    UserRole role = UserRole.teacher,
  }) async {
    final admin = _currentUser;
    if (admin == null || admin.role != UserRole.superAdmin) {
      throw Exception('Only Super Admin can register faculty.');
    }
    if (_client == null) throw Exception('No server connection');

    final cleanEmail = email.trim().toLowerCase();
    final cleanPw = password.trim();
    final cleanName = fullName.trim();
    final cleanId = issuedId.trim().toUpperCase();
    final cleanDept = department.trim();
    final targetRole = role == UserRole.manager ? UserRole.manager : UserRole.teacher;

    if (cleanName.isEmpty || cleanId.isEmpty || cleanEmail.isEmpty) {
      throw Exception('Name, ID, and Email are required.');
    }
    if (cleanPw.length < 8) {
      throw Exception('Password must be at least 8 characters long.');
    }

    dynamic rpcRes;
    try {
      rpcRes = await _client!.rpc('admin_create_teacher', params: {
        'p_email': cleanEmail,
        'p_password': cleanPw,
        'p_full_name': cleanName,
        'p_issued_id': cleanId,
        'p_department': cleanDept,
        'p_assigned_classes': assignedClasses,
        'p_role': targetRole.value,
      });
    } catch (e) {
      if (e.toString().toLowerCase().contains('pgrst202') &&
          e.toString().toLowerCase().contains('p_role')) {
        rpcRes = await _client!.rpc('admin_create_teacher', params: {
          'p_email': cleanEmail,
          'p_password': cleanPw,
          'p_full_name': cleanName,
          'p_issued_id': cleanId,
          'p_department': cleanDept,
          'p_assigned_classes': assignedClasses,
        });
      } else {
        rethrow;
      }
    }

    if (rpcRes is Map && rpcRes['success'] == false) {
      throw Exception(rpcRes['message'] ?? 'Failed to create staff account.');
    }
    if (rpcRes is Map && rpcRes['user_id'] != null && targetRole == UserRole.manager) {
      try {
        await _client!.from('profiles').update({
          'role': targetRole.value,
        }).eq('id', rpcRes['user_id'].toString());
      } catch (_) {}
    }
  }

  Future<void> assignTeacherClasses({
    required String teacherId,
    required List<String> classes,
  }) async {
    if (_client == null) throw Exception('No server connection');

    final cleanId = teacherId.trim();
    final isUuid = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(cleanId);
    final targetCol = isUuid ? 'id' : 'issued_id';
    final targetVal = isUuid ? cleanId : cleanId.toUpperCase();

    await _client!.from('profiles').update({
      'assigned_classes': classes,
      'updated_at': CampusTime.utcIsoNow(),
    }).eq(targetCol, targetVal);

    if (_currentUser?.id == cleanId || _currentUser?.issuedId == cleanId.toUpperCase()) {
      _currentUser = _currentUser!.copyWith(assignedClasses: classes);
      await saveCachedUser(_currentUser!);
    }
  }

  Future<void> adminUpdateTeacher({
    required String teacherId,
    required String fullName,
    required String issuedId,
    required String department,
    required List<String> assignedClasses,
    UserRole? role,
  }) async {
    if (_client == null) throw Exception('No server connection');

    final cleanId = teacherId.trim();
    final isUuid = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(cleanId);
    final targetCol = isUuid ? 'id' : 'issued_id';
    final targetVal = isUuid ? cleanId : cleanId.toUpperCase();

    final updates = <String, dynamic>{
      'full_name': fullName.trim(),
      'issued_id': issuedId.trim().toUpperCase(),
      'department': department.trim(),
      'assigned_classes': assignedClasses,
      'updated_at': CampusTime.utcIsoNow(),
      if (role == UserRole.teacher || role == UserRole.manager) 'role': role!.value,
    };

    await _client!.from('profiles').update(updates).eq(targetCol, targetVal);

    if (_currentUser?.id == cleanId || _currentUser?.issuedId == cleanId.toUpperCase()) {
      _currentUser = _currentUser!.copyWith(
        fullName: fullName.trim(),
        issuedId: issuedId.trim().toUpperCase(),
        department: department.trim(),
        assignedClasses: assignedClasses,
        role: role,
      );
      await saveCachedUser(_currentUser!);
    }
  }

  /// Super Admin resets a faculty member's password via the admin_create_teacher RPC
  /// (which bcrypt-hashes and updates encrypted_password in auth.users).
  Future<void> adminResetFacultyPassword({
    required String teacherEmail,
    required String newPassword,
  }) async {
    if (_client == null) throw Exception('No server connection');
    final cleanPw = newPassword.trim();
    if (cleanPw.length < 8) throw Exception('Password must be at least 8 characters.');

    // The admin_create_teacher RPC handles both create & update —
    // when the email already exists it updates the password only.
    final rpcRes = await _client!.rpc('admin_create_teacher', params: {
      'p_email': teacherEmail.trim().toLowerCase(),
      'p_password': cleanPw,
      'p_full_name': '',        // ignored on update path
      'p_issued_id': '',        // ignored on update path
      'p_department': '',       // ignored on update path
      'p_assigned_classes': <String>[],
    });

    if (rpcRes is Map && rpcRes['success'] == false) {
      throw Exception(rpcRes['message'] ?? 'Failed to reset password.');
    }
  }

  Future<void> adminDeleteTeacher(String teacherId) async {
    if (_client == null) throw Exception('No server connection');
    try {
      final rpcRes = await _client!.rpc('admin_delete_teacher', params: {
        'p_teacher_id': teacherId,
      });
      if (rpcRes is Map && rpcRes['success'] == false) {
        throw Exception(rpcRes['message'] ?? 'Failed to delete teacher.');
      }
      return;
    } catch (e) {
      if (e.toString().toLowerCase().contains('admin_delete_teacher') ||
          e.toString().contains('PGRST202')) {
        await _client!.from('profiles').delete().eq('id', teacherId);
        return;
      }
      rethrow;
    }
  }

  // ---------------------------------------------------------------------------
  // TEACHER ATTENDANCE (10M GEOFENCED CHECK-IN & LEAVE)
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> teacherCheckIn({
    required String campusId,
    required double latitude,
    required double longitude,
    double? accuracyMeters,
  }) async {
    final teacher = _currentUser;
    if (teacher == null) throw Exception('No active user session');
    if (_client == null) throw Exception('No server connection');

    // Enforce Admin Override lock & existing marked status before server verification
    final existingToday = await getTeacherTodayStatus(teacher.id);
    if (existingToday != null && existingToday.isLockedByAdmin) {
      return {
        'success': false,
        'code': 'locked',
        'locked': true,
        'message':
            'Attendance for today is locked by Super Admin (${existingToday.status.label}).',
      };
    }
    if (existingToday != null && existingToday.status == AttendanceStatus.present) {
      return {
        'success': false,
        'code': 'already_marked',
        'already_marked': true,
        'message': 'Already marked today',
      };
    }

    if (_client!.auth.currentSession == null || _client!.auth.currentSession!.isExpired) {
      try {
        await _client!.auth.refreshSession();
      } catch (_) {}
    }

    if (_client!.auth.currentSession == null) {
      return {
        'success': false,
        'code': 'error',
        'message': 'Session expired. Please sign out and sign in again.',
      };
    }

    try {
      final campus = await getActiveCampus();
      final rpcRes = await _client!.rpc('teacher_self_checkin', params: {
        'p_campus_id': campus.id.isNotEmpty ? campus.id : campusId,
        'p_lat': latitude,
        'p_lng': longitude,
      });
      if (rpcRes is Map) {
        final raw = Map<String, dynamic>.from(rpcRes);
        final rpcSuccess = raw['success'] == true;
        final isLocked = raw['locked'] == true;
        final serverMsg = (raw['message'] as String? ?? '').toLowerCase();

        if (rpcSuccess) {
          return {
            'success': true,
            'code': 'ok',
            'attendance_id': raw['attendance_id'],
          };
        }
        if (isLocked || serverMsg.contains('locked')) {
          return {
            'success': false,
            'code': 'locked',
            'locked': true,
            'message': 'Attendance for today is locked.',
          };
        }
        if (serverMsg.contains('outside campus') || serverMsg.contains('boundary') || serverMsg.contains('proximity')) {
          return {
            'success': false,
            'code': 'not_on_campus',
          };
        }
        if (serverMsg.contains('invalid gps') || serverMsg.contains('location')) {
          return {
            'success': false,
            'code': 'location_unavailable',
          };
        }
        return {
          'success': false,
          'code': 'error',
        };
      }
      return {
        'success': false,
        'code': 'error',
      };
    } catch (e) {
      final errStr = e.toString().toLowerCase();
      if (errStr.contains('locked by super admin')) {
        return {
          'success': false,
          'code': 'locked',
          'locked': true,
        };
      }
      if (errStr.contains('socket') ||
          errStr.contains('network') ||
          errStr.contains('clientexception') ||
          errStr.contains('failed host') ||
          errStr.contains('timeout') ||
          errStr.contains('connection')) {
        return {
          'success': false,
          'code': 'network_error',
        };
      }
      return {
        'success': false,
        'code': 'error',
      };
    }
  }

  // ---------------------------------------------------------------------------
  // PER-CLASS SHIFTWISE ATTENDANCE (MANUAL CHECK-IN & CHECK-OUT AT CAMPUS)
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> submitTeacherClassAction({
    required String timetableEntryId,
    required String action,
    required String campusId,
    required double latitude,
    required double longitude,
    double? accuracyMeters,
    String verificationMethod = 'manual_geofence',
    bool isMocked = false,
  }) async {
    final teacher = _currentUser;
    if (teacher == null) throw Exception('No active user session');
    if (_client == null) throw Exception('No server connection');

    if (_client!.auth.currentSession == null || _client!.auth.currentSession!.isExpired) {
      try {
        await _client!.auth.refreshSession();
      } catch (_) {}
    }

    if (_client!.auth.currentSession == null) {
      return {
        'success': false,
        'code': 'error',
        'message': 'Session expired. Please sign out and sign in again.',
      };
    }

    if (isMocked) {
      return {
        'success': false,
        'code': 'mock_location_rejected',
        'message': 'Simulated or mock GPS location detected. Turn off mock locations to verify attendance.',
      };
    }

    try {
      final campus = await getActiveCampus();
      final resolvedCampusId = campus.id.isNotEmpty ? campus.id : campusId;
      dynamic rpcRes;
      try {
        rpcRes = await _client!.rpc('teacher_class_action', params: {
          'p_timetable_entry_id': timetableEntryId,
          'p_action': action,
          'p_campus_id': resolvedCampusId,
          'p_lat': latitude,
          'p_lng': longitude,
          'p_accuracy_meters': ?accuracyMeters,
          'p_verification_method': verificationMethod,
          'p_is_mocked': isMocked,
        });
      } catch (innerErr) {
        final msg = innerErr.toString().toLowerCase();
        // Graceful fallback if Phase 2 8-arg RPC isn't migrated on remote yet.
        if (msg.contains('pgrst202') && msg.contains('p_verification_method')) {
          rpcRes = await _client!.rpc('teacher_class_action', params: {
            'p_timetable_entry_id': timetableEntryId,
            'p_action': action,
            'p_campus_id': resolvedCampusId,
            'p_lat': latitude,
            'p_lng': longitude,
            'p_accuracy_meters': ?accuracyMeters,
          });
        } else {
          rethrow;
        }
      }

      if (rpcRes is Map) {
        final raw = Map<String, dynamic>.from(rpcRes);
        final success = raw['success'] == true;
        final code = (raw['code'] as String?) ?? (success ? 'ok' : 'error');
        return {
          ...raw,
          'success': success,
          'code': code,
        };
      }
      return {'success': false, 'code': 'error'};
    } catch (e) {
      final errStr = e.toString().toLowerCase();
      if (errStr.contains('pgrst202') || errStr.contains('teacher_class_action')) {
        return {
          'success': false,
          'code': 'migration_required',
          'message': 'Database migration needed before per-class Check-In/Check-Out can run.',
        };
      }
      if (errStr.contains('locked by super admin')) {
        return {'success': false, 'code': 'locked', 'locked': true};
      }
      if (errStr.contains('socket') ||
          errStr.contains('network') ||
          errStr.contains('clientexception') ||
          errStr.contains('failed host') ||
          errStr.contains('timeout') ||
          errStr.contains('connection')) {
        return {'success': false, 'code': 'network_error'};
      }
      return {'success': false, 'code': 'error'};
    }
  }

  Future<bool> registerAutoCheckoutDeviceToken({
    required String tokenHash,
    String platform = 'android',
  }) async {
    if (_client == null || tokenHash.trim().isEmpty) return false;
    try {
      final res = await _client!.rpc('register_auto_checkout_token', params: {
        'p_token_hash': tokenHash.trim().toLowerCase(),
        'p_platform': platform,
      });
      return res is Map && res['success'] == true;
    } catch (e) {
      debugPrint('[AutoCheckout] register_auto_checkout_token skipped: $e');
      return false;
    }
  }

  Future<List<ClassAttendanceRecord>> getTeacherTodayClassesAttendance(
    String teacherId, {
    DateTime? date,
  }) async {
    if (_client == null) return const [];
    final dateStr = _dateString(date ?? DateTime.now());
    try {
      final List<dynamic> data = await _client!
          .from('class_attendance')
          .select('*')
          .eq('teacher_id', teacherId)
          .eq('date', dateStr);
      return data
          .map((j) => ClassAttendanceRecord.fromJson(j as Map<String, dynamic>))
          .toList();
    } catch (e) {
      debugPrint('[ClassAttendance] Today fetch error: $e');
      return const [];
    }
  }

  Future<List<ClassAttendanceRecord>> getTeacherClassAttendanceHistory(
    String teacherId, {
    int windowDays = 30,
  }) async {
    if (_client == null) return const [];
    try {
      final since = DateTime.now().subtract(Duration(days: windowDays));
      final List<dynamic> data = await _client!
          .from('class_attendance')
          .select('*')
          .eq('teacher_id', teacherId)
          .gte('date', _dateString(since))
          .order('date', ascending: false)
          .order('scheduled_start_minutes', ascending: true);
      return data
          .map((j) => ClassAttendanceRecord.fromJson(j as Map<String, dynamic>))
          .toList();
    } catch (e) {
      debugPrint('[ClassAttendance] History fetch error: $e');
      return const [];
    }
  }

  Future<List<ClassAttendanceRecord>> getAllClassAttendance(DateTime date) async {
    if (_client == null) return const [];
    final dateStr = _dateString(date);
    try {
      final teachers = await getTeachersList();
      final teacherById = {for (final t in teachers) t.id: t};
      final List<dynamic> data = await _client!
          .from('class_attendance')
          .select('*')
          .eq('date', dateStr)
          .order('scheduled_start_minutes', ascending: true);

      return data.map((raw) {
        var rec = ClassAttendanceRecord.fromJson(raw as Map<String, dynamic>);
        final matched = teacherById[rec.teacherId];
        if (matched != null) {
          rec = rec.copyWith(
            teacherName: matched.fullName,
            teacherIssuedId: matched.issuedId ?? '',
          );
        }
        return rec;
      }).toList();
    } catch (e) {
      debugPrint('[ClassAttendance] Admin list error: $e');
      return const [];
    }
  }

  Future<void> adminOverrideClassAttendance({
    required String timetableEntryId,
    required String teacherId,
    required DateTime date,
    required String newStatus,
    required String reason,
  }) async {
    final admin = _currentUser;
    if (admin == null || admin.role != UserRole.superAdmin) {
      throw Exception('Only Super Admin can override class attendance.');
    }
    if (_client == null) throw Exception('No server connection');
    final cleanReason = reason.trim();
    if (cleanReason.isEmpty) {
      throw Exception('Please provide an administrative reason.');
    }

    final rpcRes = await _client!.rpc('admin_override_class_attendance', params: {
      'p_timetable_entry_id': timetableEntryId,
      'p_teacher_id': teacherId,
      'p_date': _dateString(date),
      'p_new_status': newStatus,
      'p_reason': cleanReason,
    });
    if (rpcRes is Map && rpcRes['success'] == false) {
      throw Exception(rpcRes['message'] ?? 'Unable to override class attendance.');
    }

    // Mirror aggregate shift status onto teacher_attendance so Daily Status,
    // Teacher Home, Heatmap, and Records stay globally synchronized.
    try {
      final dateStr = _dateString(date);
      final fetched = await Future.wait<dynamic>([
        _client!
            .from('class_attendance')
            .select('*')
            .eq('teacher_id', teacherId)
            .eq('date', dateStr),
        getTeacherTimetable(teacherId),
        _client!
            .from('teacher_attendance')
            .select('check_in_time')
            .eq('teacher_id', teacherId)
            .eq('date', dateStr)
            .maybeSingle(),
        getActiveCampus(),
      ]);

      final dayRecs = (fetched[0] as List<dynamic>)
          .map((e) => ClassAttendanceRecord.fromJson(e as Map<String, dynamic>))
          .toList();
      final tt = fetched[1] as List<TimetableEntry>;
      final existingDaily = fetched[2] as Map<String, dynamic>?;
      final campus = fetched[3] as Campus;

      final scheduledIds = tt
          .where((t) => NotificationService.parseWeekdays(t.dayOfWeek).contains(date.weekday))
          .map((t) => t.id)
          .toSet();
      final allKeys = <String>{
        ...scheduledIds,
        ...dayRecs.map((c) => c.timetableEntryId.isNotEmpty ? c.timetableEntryId : c.id),
      };
      final markedCount = dayRecs
          .where((c) => c.isPresent || (c.isCheckedIn && !c.isFlaggedShift))
          .length;
      final leaveCount = dayRecs.where((c) => c.isLeaveApproved).length;

      final AttendanceStatus aggStatus;
      if (markedCount > 0) {
        aggStatus = AttendanceStatus.present;
      } else if (allKeys.isNotEmpty && leaveCount >= allKeys.length) {
        aggStatus = AttendanceStatus.leave;
      } else {
        aggStatus = AttendanceStatus.absent;
      }

      final existingCheckIn = existingDaily?['check_in_time'] as String?;
      final nowIso = CampusTime.utcIsoNow();
      final checkInIso = (aggStatus == AttendanceStatus.present && existingCheckIn != null)
          ? existingCheckIn
          : syntheticOverrideTimestampUtc(date);

      await _client!.from('teacher_attendance').upsert({
        'teacher_id': teacherId,
        'campus_id': campus.id,
        'date': dateStr,
        'status': aggStatus.code,
        'remarks': 'Admin Override: $cleanReason',
        'leave_reason': aggStatus == AttendanceStatus.leave ? cleanReason : null,
        'check_in_time': checkInIso,
        'leave_status': aggStatus == AttendanceStatus.leave ? 'approved' : 'none',
        'is_admin_override': true,
        'overridden_by': admin.id,
        'overridden_at': nowIso,
      }, onConflict: 'teacher_id,date');
    } catch (e) {
      debugPrint('[OverrideClass] teacher_attendance mirror warning: $e');
    }
  }

  /// Submits a leave request for ONE individual scheduled shift ([timetableEntryId])
  /// on [date] (defaults to today). Other shifts on the same day stay open.
  Future<Map<String, dynamic>> submitShiftLeave({
    required String timetableEntryId,
    required String reason,
    DateTime? date,
  }) async {
    final teacher = _currentUser;
    if (teacher == null) throw Exception('No active user session');
    if (_client == null) throw Exception('No server connection');

    final cleanReason = reason.trim();
    if (cleanReason.isEmpty) {
      throw Exception('Please provide a reason for your leave.');
    }

    final targetDateStr = date != null ? _dateString(date) : _todayString();
    final res = await _client!.rpc(
      'submit_shift_leave',
      params: {
        'p_timetable_entry_id': timetableEntryId,
        'p_reason': cleanReason,
        'p_date': targetDateStr,
      },
    );
    if (res is Map<String, dynamic>) {
      if (res['success'] == false) {
        throw Exception(res['message'] ?? 'Could not submit shift leave request.');
      }
      return res;
    }
    return <String, dynamic>{'success': true, 'timetable_entry_id': timetableEntryId};
  }

  /// Approves or declines a single shift leave request ([record]) as Super Admin.
  Future<void> reviewShiftLeave({
    required ClassAttendanceRecord record,
    required bool approve,
    String? reviewNote,
  }) async {
    final admin = _currentUser;
    if (admin == null || admin.role != UserRole.superAdmin) {
      throw Exception('Only Super Admin can review shift leave requests.');
    }
    if (_client == null) throw Exception('No server connection');

    final res = await _client!.rpc(
      'review_shift_leave',
      params: {
        'p_class_attendance_id': record.id,
        'p_approve': approve,
        'p_review_note': reviewNote?.trim().isNotEmpty == true ? reviewNote!.trim() : null,
      },
    );
    if (res is Map && res['success'] == false) {
      throw Exception(res['message'] ?? 'Unable to review shift leave request.');
    }
  }

  Future<void> submitTeacherLeave({
    required String reason,
    DateTime? date,
  }) async {
    final teacher = _currentUser;
    if (teacher == null) throw Exception('No active user session');
    if (_client == null) throw Exception('No server connection');

    final cleanReason = reason.trim();
    if (cleanReason.isEmpty) {
      throw Exception('Please enter a leave reason.');
    }
    if (cleanReason.length > 500) {
      throw Exception('Leave reason must be 500 characters or fewer.');
    }

    final targetDate = date ?? DateTime.now();
    final targetDateStr = _dateString(targetDate);

    if (_client!.auth.currentSession == null || _client!.auth.currentSession!.isExpired) {
      try {
        await _client!.auth.refreshSession();
      } catch (_) {}
    }

    if (_client!.auth.currentSession == null) {
      throw Exception('Session expired. Please sign out and sign in again.');
    }

    try {
      final rpcRes = await _client!.rpc('submit_teacher_leave', params: {
        'p_reason': cleanReason,
        'p_date': targetDateStr,
      });
      if (rpcRes is Map && rpcRes['success'] == false) {
        throw Exception(rpcRes['message'] ?? 'Unable to submit leave request.');
      }
    } catch (e) {
      final errStr = e.toString().toLowerCase();
      if (errStr.contains('locked by super admin')) {
        throw Exception('Locked by Super Admin override. Contact administration to update.');
      }
      if (e is Exception &&
          (e.toString().contains('Locked by Super Admin') ||
              e.toString().contains('Please ') ||
              e.toString().contains('Session expired') ||
              e.toString().contains('inactive'))) {
        rethrow;
      }
      throw Exception('Unable to submit leave request right now. Ensure supabase_schema.sql is applied.');
    }
  }

  /// Approves or declines a teacher's pending leave request.
  /// Approved leaves update attendance to Leave ('L'); declined requests keep Absent ('A').
  Future<void> reviewTeacherLeave({
    required String teacherId,
    required DateTime date,
    required bool approve,
    String? reviewNote,
    String? leaveReason,
  }) async {
    final admin = _currentUser;
    if (admin == null || admin.role != UserRole.superAdmin) {
      throw Exception('Only Super Admin can review leave requests.');
    }
    if (_client == null) throw Exception('No server connection');

    final dateStr = _dateString(date);
    final campus = await getActiveCampus();

    AttendanceStatus oldStatus = AttendanceStatus.absent;
    String? existingLeaveReason = leaveReason;
    final existing = await _client!
        .from('teacher_attendance')
        .select('status, leave_reason')
        .eq('teacher_id', teacherId)
        .eq('date', dateStr)
        .maybeSingle();

    if (existing != null) {
      oldStatus = AttendanceStatus.fromCode(existing['status'] as String? ?? 'A');
      existingLeaveReason ??= existing['leave_reason'] as String?;
    }

    final cleanNote = (reviewNote ?? '').trim();
    final reasonDisplay = (existingLeaveReason ?? '').trim();
    final newStatus = approve ? AttendanceStatus.leave : AttendanceStatus.absent;
    final statusWord = approve ? 'Leave approved' : 'Leave declined';
    final remarkText = cleanNote.isNotEmpty
        ? 'Admin Override: $statusWord ($cleanNote)'
        : (reasonDisplay.isNotEmpty
            ? 'Admin Override: $statusWord ($reasonDisplay)'
            : 'Admin Override: $statusWord');

    final nowIso = CampusTime.utcIsoNow();
    final basePayload = {
      'teacher_id': teacherId,
      'campus_id': campus.id,
      'date': dateStr,
      'status': newStatus.code,
      'leave_reason': existingLeaveReason,
      'remarks': remarkText,
      'check_in_time': syntheticOverrideTimestampUtc(date),
    };

    try {
      await _client!.from('teacher_attendance').upsert({
        ...basePayload,
        'leave_status': approve ? 'approved' : 'declined',
        'leave_reviewed_by': admin.id,
        'leave_reviewed_at': nowIso,
        'is_admin_override': true,
        'overridden_by': admin.id,
        'overridden_at': nowIso,
      }, onConflict: 'teacher_id,date');
    } catch (_) {
      try {
        await _client!.from('teacher_attendance').upsert({
          ...basePayload,
          'is_admin_override': true,
          'overridden_by': admin.id,
          'overridden_at': nowIso,
        }, onConflict: 'teacher_id,date');
      } catch (_) {
        await _client!.from('teacher_attendance').upsert(basePayload, onConflict: 'teacher_id,date');
      }
    }

    await _client!.from('attendance_audit_logs').insert({
      'record_id': teacherId,
      'record_type': 'teacher',
      'changed_by': admin.id,
      'old_status': oldStatus.code,
      'new_status': newStatus.code,
      'reason': cleanNote.isNotEmpty
          ? '$statusWord: $cleanNote'
          : (reasonDisplay.isNotEmpty ? '$statusWord ($reasonDisplay)' : statusWord),
    });
  }

  /// Resolves a staff member's daily record by combining any explicit
  /// `teacher_attendance` row (Leave / Admin Override) with shift check-ins
  /// (`class_attendance`) and scheduled weekday shifts (`timetable_schedules`),
  /// tracking attendance in fractions (`shiftsMarked / shiftsTotal`).
  static TeacherAttendanceRecord resolveDailyRecordWithShifts({
    required String teacherId,
    required String teacherName,
    required String teacherIssuedId,
    required List<String> assignedClasses,
    required DateTime date,
    TeacherAttendanceRecord? existing,
    List<TimetableEntry> teacherTimetable = const [],
    List<ClassAttendanceRecord> dayClassRecords = const [],
  }) {
    final scheduledSlotIds = teacherTimetable
        .where((t) => NotificationService.parseWeekdays(t.dayOfWeek).contains(date.weekday))
        .map((t) => t.id)
        .toSet();

    final markedRecords = dayClassRecords
        .where((c) => c.isPresent || (c.isCheckedIn && !c.isFlaggedShift))
        .toList();
    final markedKeys = markedRecords
        .map((c) => c.timetableEntryId.isNotEmpty ? c.timetableEntryId : c.id)
        .toSet();

    final allShiftKeys = <String>{
      ...scheduledSlotIds,
      ...dayClassRecords.map((c) => c.timetableEntryId.isNotEmpty ? c.timetableEntryId : c.id),
    };
    final int shiftsTotal = allShiftKeys.length;
    final int shiftsMarked = markedKeys.length;
    final approvedLeaveRecords =
        dayClassRecords.where((c) => c.isLeaveApproved).toList();
    final approvedLeaveKeys = approvedLeaveRecords
        .map((c) => c.timetableEntryId.isNotEmpty ? c.timetableEntryId : c.id)
        .toSet();
    final bool allShiftsApprovedLeave = shiftsTotal > 0 &&
        shiftsMarked == 0 &&
        approvedLeaveKeys.length >= shiftsTotal;

    if (existing != null) {
      if (existing.isLockedByAdmin || existing.status == AttendanceStatus.leave) {
        final int effectiveTotal = shiftsTotal > 0 ? shiftsTotal : 1;
        final int effectiveMarked = existing.status == AttendanceStatus.present
            ? (shiftsMarked > 0 ? shiftsMarked : effectiveTotal)
            : 0;
        return existing.copyWith(
          teacherName: teacherName,
          teacherIssuedId: teacherIssuedId,
          assignedClasses: assignedClasses,
          shiftsMarked: effectiveMarked,
          shiftsTotal: shiftsTotal > 0 ? shiftsTotal : effectiveMarked,
        );
      }
      if (shiftsMarked > 0) {
        markedRecords.sort((a, b) {
          final ta = a.checkInTime ?? a.date;
          final tb = b.checkInTime ?? b.date;
          return ta.compareTo(tb);
        });
        final earliest = markedRecords.first;
        return existing.copyWith(
          teacherName: teacherName,
          teacherIssuedId: teacherIssuedId,
          assignedClasses: assignedClasses,
          status: AttendanceStatus.present,
          checkInTime: existing.checkInTime ?? earliest.checkInTime,
          distanceMeters: existing.distanceMeters ?? earliest.checkInDistanceMeters,
          verifiedByGeofence: true,
          isSyntheticAbsent: false,
          shiftsMarked: shiftsMarked,
          shiftsTotal: shiftsTotal > 0 ? shiftsTotal : shiftsMarked,
        );
      }
      if (allShiftsApprovedLeave) {
        return existing.copyWith(
          teacherName: teacherName,
          teacherIssuedId: teacherIssuedId,
          assignedClasses: assignedClasses,
          status: AttendanceStatus.leave,
          leaveStatus: LeaveRequestStatus.approved,
          leaveReason: existing.leaveReason ?? approvedLeaveRecords.first.leaveReason,
          shiftsMarked: 0,
          shiftsTotal: shiftsTotal,
        );
      }
      return existing.copyWith(
        teacherName: teacherName,
        teacherIssuedId: teacherIssuedId,
        assignedClasses: assignedClasses,
        shiftsMarked: 0,
        shiftsTotal: shiftsTotal,
      );
    }

    if (shiftsMarked > 0) {
      markedRecords.sort((a, b) {
        final ta = a.checkInTime ?? a.date;
        final tb = b.checkInTime ?? b.date;
        return ta.compareTo(tb);
      });
      final earliest = markedRecords.first;
      final dKey = _dateString(date);
      final leaveSuffix = approvedLeaveKeys.isNotEmpty
          ? ' · ${approvedLeaveKeys.length} on leave'
          : '';
      return TeacherAttendanceRecord(
        id: 'shift-daily-$teacherId-$dKey',
        teacherId: teacherId,
        teacherName: teacherName,
        teacherIssuedId: teacherIssuedId,
        date: date,
        status: AttendanceStatus.present,
        checkInTime: earliest.checkInTime,
        distanceMeters: earliest.checkInDistanceMeters,
        verifiedByGeofence: true,
        remarks: '$shiftsMarked/${math.max(shiftsTotal, shiftsMarked)} shifts marked$leaveSuffix',
        assignedClasses: assignedClasses,
        shiftsMarked: shiftsMarked,
        shiftsTotal: math.max(shiftsTotal, shiftsMarked),
      );
    }

    if (allShiftsApprovedLeave) {
      final dKey = _dateString(date);
      return TeacherAttendanceRecord(
        id: 'shift-leave-$teacherId-$dKey',
        teacherId: teacherId,
        teacherName: teacherName,
        teacherIssuedId: teacherIssuedId,
        date: date,
        status: AttendanceStatus.leave,
        leaveStatus: LeaveRequestStatus.approved,
        leaveReason: approvedLeaveRecords.first.leaveReason,
        verifiedByGeofence: false,
        remarks: 'All shifts on approved leave',
        assignedClasses: assignedClasses,
        shiftsMarked: 0,
        shiftsTotal: shiftsTotal,
      );
    }

    final dKey = _dateString(date);
    return TeacherAttendanceRecord(
      id: 'absent-$teacherId-$dKey',
      teacherId: teacherId,
      teacherName: teacherName,
      teacherIssuedId: teacherIssuedId,
      date: date,
      status: AttendanceStatus.absent,
      verifiedByGeofence: false,
      remarks: 'No check-in recorded',
      assignedClasses: assignedClasses,
      isSyntheticAbsent: true,
      shiftsMarked: 0,
      shiftsTotal: shiftsTotal,
    );
  }

  Future<TeacherAttendanceRecord?> getTeacherTodayStatus(String teacherId) async {
    if (_client == null) return null;
    final todayStr = _todayString();
    final now = DateTime.now();

    try {
      final results = await Future.wait<dynamic>([
        _client!
            .from('teacher_attendance')
            .select('*')
            .eq('teacher_id', teacherId)
            .eq('date', todayStr)
            .maybeSingle(),
        _client!
            .from('class_attendance')
            .select('*')
            .eq('teacher_id', teacherId)
            .eq('date', todayStr)
            .catchError((_) => <dynamic>[]),
        getTeacherTimetable(teacherId).catchError((_) => <TimetableEntry>[]),
      ]);

      final data = results[0] as Map<String, dynamic>?;
      final classRowsRaw = results[1] as List<dynamic>;
      final timetable = results[2] as List<TimetableEntry>;
      final classRecords = classRowsRaw
          .map((r) => ClassAttendanceRecord.fromJson(r as Map<String, dynamic>))
          .toList();

      final TeacherAttendanceRecord? baseRec =
          data != null ? TeacherAttendanceRecord.fromJson(data) : null;
      final cur = _currentUser?.id == teacherId ? _currentUser : null;

      if (baseRec == null &&
          classRecords.every((c) => !c.isPresent && !c.isCheckedIn && !c.hasActiveLeave)) {
        return null;
      }

      return resolveDailyRecordWithShifts(
        teacherId: teacherId,
        teacherName: cur?.fullName ?? baseRec?.teacherName ?? 'Staff',
        teacherIssuedId: cur?.issuedId ?? baseRec?.teacherIssuedId ?? '',
        assignedClasses: cur?.assignedClasses ?? baseRec?.assignedClasses ?? const [],
        date: now,
        existing: baseRec,
        teacherTimetable: timetable,
        dayClassRecords: classRecords,
      );
    } catch (e) {
      debugPrint('[Attendance] Today status error: $e');
    }
    return null;
  }

  /// Fetches genuine attendance records for [teacherId], merges per-shift check-ins
  /// into fractional daily attendance, and synthesizes true Absent ('A') rows for
  /// unrecorded past working days (Mon–Sat) since account creation.
  Future<List<TeacherAttendanceRecord>> getTeacherAttendanceHistory(
    String teacherId, {
    UserProfile? teacherProfile,
    int windowDays = 30,
  }) async {
    if (_client == null) return [];

    try {
      final profile = teacherProfile ?? await fetchCurrentUserProfile(teacherId);

      final fetched = await Future.wait<dynamic>([
        _client!
            .from('teacher_attendance')
            .select('*')
            .eq('teacher_id', teacherId)
            .order('date', ascending: false),
        getTeacherClassAttendanceHistory(teacherId, windowDays: windowDays + 7)
            .catchError((_) => <ClassAttendanceRecord>[]),
        getTeacherTimetable(teacherId).catchError((_) => <TimetableEntry>[]),
      ]);

      final List<dynamic> data = fetched[0] as List<dynamic>;
      final classHistory = fetched[1] as List<ClassAttendanceRecord>;
      final timetable = fetched[2] as List<TimetableEntry>;

      final Map<String, TeacherAttendanceRecord> byDate = {};
      DateTime? earliestDbDay;

      for (final raw in data) {
        var rec = TeacherAttendanceRecord.fromJson(raw as Map<String, dynamic>);
        if (profile != null) {
          rec = rec.copyWith(
            teacherName: profile.fullName,
            teacherIssuedId: profile.issuedId ?? '',
            assignedClasses: profile.assignedClasses,
          );
        }
        final dKey = _dateString(rec.date);
        byDate[dKey] = rec;
        final dayOnly = DateTime(rec.date.year, rec.date.month, rec.date.day);
        if (earliestDbDay == null || dayOnly.isBefore(earliestDbDay)) {
          earliestDbDay = dayOnly;
        }
      }

      final Map<String, List<ClassAttendanceRecord>> classByDate = {};
      for (final c in classHistory) {
        final dKey = _dateString(c.date);
        classByDate.putIfAbsent(dKey, () => []).add(c);
        final dayOnly = DateTime(c.date.year, c.date.month, c.date.day);
        if (earliestDbDay == null || dayOnly.isBefore(earliestDbDay)) {
          earliestDbDay = dayOnly;
        }
      }

      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final rangeStart = today.subtract(Duration(days: windowDays - 1));

      DateTime effectiveStart = rangeStart;
      final createdLocal = profile?.createdAt?.toLocal();
      if (createdLocal != null) {
        final joinDay = DateTime(createdLocal.year, createdLocal.month, createdLocal.day);
        if (earliestDbDay != null && earliestDbDay.isBefore(joinDay)) {
          effectiveStart = earliestDbDay.isAfter(rangeStart) ? earliestDbDay : rangeStart;
        } else if (joinDay.isAfter(effectiveStart)) {
          effectiveStart = joinDay;
        }
      } else if (earliestDbDay != null && earliestDbDay.isAfter(effectiveStart)) {
        effectiveStart = earliestDbDay;
      } else if (earliestDbDay == null) {
        // Without a creation date or any recorded attendance, never synthesize past Absents.
        effectiveStart = today;
      }

      final List<TeacherAttendanceRecord> result = [];
      final Set<String> includedDates = {};

      final String displayName = profile?.fullName ?? 'Staff';
      final String displayId = profile?.issuedId ?? '';
      final List<String> displayClasses = profile?.assignedClasses ?? const [];

      // Walk from today back to effectiveStart to preserve true working-day history
      DateTime cursor = today;
      while (!cursor.isBefore(effectiveStart)) {
        final key = _dateString(cursor);
        final dayShifts = classByDate[key] ?? const <ClassAttendanceRecord>[];
        final hasMarkedTodayShift =
            dayShifts.any((c) => c.isPresent || (c.isCheckedIn && !c.isFlaggedShift));

        if (byDate.containsKey(key) ||
            (cursor.isAtSameMomentAs(today) && hasMarkedTodayShift) ||
            (cursor.isBefore(today) && cursor.weekday != DateTime.sunday)) {
          result.add(
            resolveDailyRecordWithShifts(
              teacherId: teacherId,
              teacherName: displayName,
              teacherIssuedId: displayId,
              assignedClasses: displayClasses,
              date: cursor,
              existing: byDate[key],
              teacherTimetable: timetable,
              dayClassRecords: dayShifts,
            ),
          );
          includedDates.add(key);
        }
        cursor = cursor.subtract(const Duration(days: 1));
      }

      // Append any older historical DB records beyond windowStart cleanly
      for (final rec in byDate.values) {
        final key = _dateString(rec.date);
        if (!includedDates.contains(key)) {
          result.add(
            resolveDailyRecordWithShifts(
              teacherId: teacherId,
              teacherName: displayName,
              teacherIssuedId: displayId,
              assignedClasses: displayClasses,
              date: rec.date,
              existing: rec,
              teacherTimetable: timetable,
              dayClassRecords: classByDate[key] ?? const [],
            ),
          );
        }
      }

      result.sort((a, b) => b.date.compareTo(a.date));
      return result;
    } catch (e) {
      debugPrint('[History] Error: $e');
      return [];
    }
  }

  // ---------------------------------------------------------------------------
  // SUPER ADMIN MANAGEMENT: ALL ATTENDANCE & AUDIT OVERRIDES
  // ---------------------------------------------------------------------------

  Future<List<TeacherAttendanceRecord>> getAllTeachersAttendance(DateTime date) async {
    if (_client == null) throw Exception('No server connection');

    final dateStr = _dateString(date);
    final fetched = await Future.wait<dynamic>([
      getTeachersList(),
      _client!
          .from('teacher_attendance')
          .select('*')
          .eq('date', dateStr)
          .catchError((_) => <dynamic>[]),
      getAllClassAttendance(date).catchError((_) => <ClassAttendanceRecord>[]),
      getAllTimetable().catchError((_) => <TimetableEntry>[]),
    ]);

    final teachers = fetched[0] as List<UserProfile>;
    final rawDaily = fetched[1] as List<dynamic>;
    final allClassRecs = fetched[2] as List<ClassAttendanceRecord>;
    final allTimetable = fetched[3] as List<TimetableEntry>;

    final teacherById = {for (final t in teachers) t.id: t};
    final Map<String, TeacherAttendanceRecord> recordMap = {};
    for (final item in rawDaily) {
      var rec = TeacherAttendanceRecord.fromJson(item as Map<String, dynamic>);
      final matchedTeacher = teacherById[rec.teacherId];
      if (matchedTeacher != null) {
        rec = rec.copyWith(
          teacherName: matchedTeacher.fullName,
          teacherIssuedId: matchedTeacher.issuedId ?? '',
          assignedClasses: matchedTeacher.assignedClasses,
        );
      }
      recordMap[rec.teacherId] = rec;
    }

    final Map<String, List<ClassAttendanceRecord>> classByTeacher = {};
    for (final c in allClassRecs) {
      classByTeacher.putIfAbsent(c.teacherId, () => []).add(c);
    }

    final Map<String, List<TimetableEntry>> timetableByTeacher = {};
    for (final t in allTimetable) {
      timetableByTeacher.putIfAbsent(t.teacherId, () => []).add(t);
    }

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final targetDay = DateTime(date.year, date.month, date.day);

    final List<TeacherAttendanceRecord> resolved = [];
    for (final teacher in teachers) {
      final existing = recordMap[teacher.id];
      final dayClasses = classByTeacher[teacher.id] ?? const <ClassAttendanceRecord>[];
      final tTimetable = timetableByTeacher[teacher.id] ?? const <TimetableEntry>[];
      final hasShiftActivity = dayClasses.isNotEmpty;

      if (existing == null &&
          !hasShiftActivity &&
          !shouldSynthesizeAbsentForDate(teacher: teacher, targetDate: targetDay, today: today)) {
        continue;
      }

      resolved.add(
        resolveDailyRecordWithShifts(
          teacherId: teacher.id,
          teacherName: teacher.fullName,
          teacherIssuedId: teacher.issuedId ?? '',
          assignedClasses: teacher.assignedClasses,
          date: date,
          existing: existing,
          teacherTimetable: tTimetable,
          dayClassRecords: dayClasses,
        ),
      );
    }
    return resolved;
  }

  /// Returns true only when [teacher] already existed on [targetDate] and
  /// [targetDate] is not in the future, preventing phantom Absent marks for past dates.
  static bool shouldSynthesizeAbsentForDate({
    required UserProfile teacher,
    required DateTime targetDate,
    DateTime? today,
  }) {
    final now = today ?? DateTime.now();
    final todayDay = DateTime(now.year, now.month, now.day);
    final targetDay = DateTime(targetDate.year, targetDate.month, targetDate.day);
    if (targetDay.isAfter(todayDay)) return false;

    final createdLocal = teacher.createdAt?.toLocal();
    if (createdLocal != null) {
      final joinDay = DateTime(createdLocal.year, createdLocal.month, createdLocal.day);
      if (targetDay.isBefore(joinDay)) return false;
    } else if (targetDay.isBefore(todayDay)) {
      return false;
    }
    return true;
  }

  /// Generates a non-null UTC ISO timestamp corresponding to 00:00 AM IST on [date]
  /// so PostgreSQL `check_in_time NOT NULL` constraints succeed on admin overrides
  /// while [CampusTime.isPlausibleOverrideClock] keeps synthetic times hidden.
  static String syntheticOverrideTimestampUtc(DateTime date) {
    final midnightIstUtc =
        DateTime.utc(date.year, date.month, date.day).subtract(CampusTime.istOffset);
    return midnightIstUtc.toIso8601String();
  }

  Future<void> adminOverrideAttendance({
    required String teacherId,
    required DateTime date,
    required AttendanceStatus newStatus,
    required String reason,
  }) async {
    final admin = _currentUser;
    if (admin == null || admin.role != UserRole.superAdmin) {
      throw Exception('Only Super Admin can override attendance records.');
    }
    if (_client == null) throw Exception('No server connection');

    final cleanReason = reason.trim();
    if (cleanReason.isEmpty) {
      throw Exception('Please provide an administrative reason for this override.');
    }

    final dateStr = _dateString(date);
    final campus = await getActiveCampus();

    AttendanceStatus oldStatus = AttendanceStatus.absent;
    String? existingCheckInIso;
    final existingData = await _client!
        .from('teacher_attendance')
        .select('status, check_in_time')
        .eq('teacher_id', teacherId)
        .eq('date', dateStr)
        .maybeSingle();

    if (existingData != null) {
      oldStatus = AttendanceStatus.fromCode(existingData['status'] as String? ?? 'A');
      existingCheckInIso = existingData['check_in_time'] as String?;
    }

    final nowIso = CampusTime.utcIsoNow();
    final checkInIso = (newStatus == AttendanceStatus.present && existingCheckInIso != null)
        ? existingCheckInIso
        : syntheticOverrideTimestampUtc(date);

    final basePayload = {
      'teacher_id': teacherId,
      'campus_id': campus.id,
      'date': dateStr,
      'status': newStatus.code,
      'remarks': 'Admin Override: $cleanReason',
      'leave_reason': newStatus == AttendanceStatus.leave ? cleanReason : null,
      // Always provide a non-null timestamptz to satisfy NOT NULL schema constraint;
      // synthetic 00:00 IST timestamps remain hidden by CampusTime.isPlausibleOverrideClock.
      'check_in_time': checkInIso,
    };

    try {
      await _client!.from('teacher_attendance').upsert({
        ...basePayload,
        'leave_status': newStatus == AttendanceStatus.leave ? 'approved' : 'none',
        'is_admin_override': true,
        'overridden_by': admin.id,
        'overridden_at': nowIso,
      }, onConflict: 'teacher_id,date');
    } catch (_) {
      try {
        await _client!.from('teacher_attendance').upsert({
          ...basePayload,
          'is_admin_override': true,
          'overridden_by': admin.id,
          'overridden_at': nowIso,
        }, onConflict: 'teacher_id,date');
      } catch (_) {
        // Fallback for databases that have not added newer columns yet
        await _client!.from('teacher_attendance').upsert(basePayload, onConflict: 'teacher_id,date');
      }
    }

    await _client!.from('attendance_audit_logs').insert({
      'record_id': teacherId,
      'record_type': 'teacher',
      'changed_by': admin.id,
      'old_status': oldStatus.code,
      'new_status': newStatus.code,
      'reason': cleanReason,
    });

    // Propagate daily override across every shift assigned on this date so
    // Teacher UI, Admin Shift Totals, Performance Heatmap, and Excel match.
    try {
      final fetched = await Future.wait<dynamic>([
        getTeacherTimetable(teacherId),
        _client!
            .from('class_attendance')
            .select('timetable_entry_id')
            .eq('teacher_id', teacherId)
            .eq('date', dateStr),
      ]);
      final tt = fetched[0] as List<TimetableEntry>;
      final existingClassRows = fetched[1] as List<dynamic>;

      final slotIds = <String>{
        for (final entry in tt)
          if (NotificationService.parseWeekdays(entry.dayOfWeek).contains(date.weekday))
            entry.id,
        for (final row in existingClassRows)
          if ((row['timetable_entry_id'] as String?)?.isNotEmpty == true)
            row['timetable_entry_id'] as String,
      };

      for (final slotId in slotIds) {
        await _client!.rpc('admin_override_class_attendance', params: {
          'p_timetable_entry_id': slotId,
          'p_teacher_id': teacherId,
          'p_date': dateStr,
          'p_new_status': newStatus.code,
          'p_reason': cleanReason,
        });
      }
    } catch (e) {
      debugPrint('[OverrideDaily] class_attendance sync warning: $e');
    }
  }

  Future<List<AttendanceAuditRecord>> getAuditLogs() async {
    if (_client == null) return [];

    try {
      final List<dynamic> data = await _client!
          .from('attendance_audit_logs')
          .select('*')
          .order('created_at', ascending: false);

      // Resolve real faculty & admin names from profiles without relying on FK hints
      final Map<String, Map<String, String>> profileNames = {};
      try {
        final List<dynamic> profs = await _client!.from('profiles').select('id, full_name, issued_id');
        for (final p in profs) {
          final id = p['id'] as String?;
          if (id != null) {
            profileNames[id] = {
              'name': (p['full_name'] as String?) ?? 'User',
              'issuedId': (p['issued_id'] as String?) ?? '',
            };
          }
        }
      } catch (_) {}

      return data.map((json) {
        final recordId = json['record_id'] as String? ?? '';
        final changedById = json['changed_by'] as String? ?? '';
        final targetMeta = profileNames[recordId];
        final adminMeta = profileNames[changedById];
        final teacherLabel = targetMeta != null
            ? (targetMeta['issuedId']!.isNotEmpty
                ? '${targetMeta['name']} (${targetMeta['issuedId']})'
                : targetMeta['name']!)
            : (json['record_type'] as String? ?? 'Teacher');

        return AttendanceAuditRecord(
          id: json['id'] as String,
          recordId: recordId,
          teacherName: teacherLabel,
          changedByName: adminMeta?['name'] ?? 'Super Admin',
          oldStatus: AttendanceStatus.fromCode(json['old_status'] as String),
          newStatus: AttendanceStatus.fromCode(json['new_status'] as String),
          reason: json['reason'] as String? ?? '',
          createdAt: DateTime.parse(json['created_at'] as String),
        );
      }).toList();
    } catch (e) {
      debugPrint('[Audit] Error: $e');
      return [];
    }
  }

  // ---------------------------------------------------------------------------
  // GLOBAL SHIFT TEMPLATES (CUSTOMIZE NAMES & START/END TIMES)
  // ---------------------------------------------------------------------------
  static const String _kCachedShiftTemplatesKey = 'icdl_cached_shift_templates_v1';

  Future<List<StandardShiftSpec>> _getCachedShiftTemplates() async {
    try {
      final prefs = await SharedPreferences.getInstance().timeout(const Duration(seconds: 1));
      final raw = prefs.getString(_kCachedShiftTemplatesKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as List<dynamic>;
        final parsed = decoded
            .map((e) => StandardShiftSpec.fromJson(e as Map<String, dynamic>))
            .toList();
        if (parsed.isNotEmpty) return parsed;
      }
    } catch (_) {}
    return List<StandardShiftSpec>.from(StandardShiftSpec.defaultPresets);
  }

  Future<void> _saveCachedShiftTemplates(List<StandardShiftSpec> list) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _kCachedShiftTemplatesKey,
        jsonEncode(list.map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
  }

  /// Fetches active global shift templates from Supabase (falling back to local
  /// cache or canonical Fajr / Asr / Maghrib defaults) and syncs [StandardShiftSpec].
  Future<List<StandardShiftSpec>> getGlobalShiftTemplates() async {
    if (_client != null) {
      try {
        final List<dynamic> rows = await _client!
            .from('shift_templates')
            .select()
            .eq('is_active', true)
            .order('sort_order', ascending: true)
            .order('start_minutes', ascending: true);
        if (rows.isNotEmpty) {
          final list = rows
              .map((r) => StandardShiftSpec.fromJson(r as Map<String, dynamic>))
              .toList();
          StandardShiftSpec.setGlobalPresets(list);
          await _saveCachedShiftTemplates(list);
          return list;
        }
      } catch (e) {
        debugPrint('[Shifts] Global shift templates fallback: $e');
      }
    }

    final fallback = await _getCachedShiftTemplates();
    StandardShiftSpec.setGlobalPresets(fallback);
    return fallback;
  }

  /// Saves customized global shift templates (names + start/end times) and
  /// propagates time changes globally across matching staff timetable schedules.
  Future<int> saveGlobalShiftTemplates(List<ShiftTemplateDraft> drafts) async {
    if (drafts.isEmpty) {
      throw Exception('Please keep at least one shift.');
    }

    final admin = _currentUser;
    if (admin == null || admin.role != UserRole.superAdmin) {
      throw Exception('Only Super Admin can customize global shift times.');
    }

    final sanitized = <ShiftTemplateDraft>[];
    for (int i = 0; i < drafts.length; i++) {
      final d = drafts[i];
      final cleanName = d.spec.name.trim();
      if (cleanName.isEmpty) {
        throw Exception('Shift name cannot be empty.');
      }
      final sMins = StandardShiftSpec.parseTimeMinutes(d.spec.startTime);
      final eMins = StandardShiftSpec.parseTimeMinutes(d.spec.endTime);
      if (sMins == null || eMins == null || eMins <= sMins) {
        throw Exception('End time must be after start time for "$cleanName".');
      }
      sanitized.add(
        ShiftTemplateDraft(
          spec: d.spec.copyWith(
            name: cleanName,
            startMinutes: sMins,
            endMinutes: eMins,
            sortOrder: i,
          ),
          oldStartTime: d.oldStartTime,
          oldEndTime: d.oldEndTime,
        ),
      );
    }

    int propagated = 0;
    List<StandardShiftSpec> savedTemplates =
        sanitized.map((d) => d.spec).toList();

    if (_client != null) {
      try {
        final payload = sanitized.map((d) {
          return {
            if (d.spec.id != null &&
                !d.spec.id!.startsWith('default-') &&
                !d.spec.id!.startsWith('custom-'))
              'id': d.spec.id,
            'name': d.spec.name,
            'start_time': d.spec.startTime,
            'end_time': d.spec.endTime,
            'old_start_time': d.oldStartTime ?? '',
            'old_end_time': d.oldEndTime ?? '',
          };
        }).toList();

        final rpcRes = await _client!.rpc(
          'save_global_shift_templates',
          params: {'p_shifts': payload},
        );
        if (rpcRes is Map) {
          if (rpcRes['success'] == false) {
            throw Exception(rpcRes['message'] ?? 'Unable to save shift times.');
          }
          propagated = (rpcRes['propagated_schedules'] as num?)?.toInt() ?? 0;
          if (rpcRes['templates'] is List) {
            final parsed = (rpcRes['templates'] as List<dynamic>)
                .map((r) => StandardShiftSpec.fromJson(r as Map<String, dynamic>))
                .toList();
            if (parsed.isNotEmpty) savedTemplates = parsed;
          }
        }
      } catch (e) {
        debugPrint('[Shifts] RPC save_global_shift_templates note: $e');
        rethrow;
      }
    }

    // Update local timetable cache to reflect global time changes immediately
    final cachedTt = await _getCachedTimetableList();
    if (cachedTt.isNotEmpty) {
      bool changed = false;
      final updatedTt = cachedTt.map((entry) {
        for (final d in sanitized) {
          final oldS = d.oldStartTime?.trim().toUpperCase();
          final oldE = d.oldEndTime?.trim().toUpperCase();
          if (oldS != null &&
              oldE != null &&
              (oldS != d.spec.startTime.toUpperCase() ||
                  oldE != d.spec.endTime.toUpperCase()) &&
              entry.startTime.trim().toUpperCase() == oldS &&
              entry.endTime.trim().toUpperCase() == oldE) {
            changed = true;
            return entry.copyWith(
              startTime: d.spec.startTime,
              endTime: d.spec.endTime,
            );
          }
        }
        return entry;
      }).toList();
      if (changed) {
        await _saveCachedTimetableList(updatedTt);
      }
    }

    StandardShiftSpec.setGlobalPresets(savedTemplates);
    await _saveCachedShiftTemplates(savedTemplates);
    return propagated;
  }

  // ---------------------------------------------------------------------------
  // TIMETABLE & CLASS ALLOTMENTS
  // ---------------------------------------------------------------------------
  static const String _kCachedTimetableKey = 'icdl_cached_timetable_list';
  static const String _kTimetableSeededKey = 'icdl_timetable_seeded_v1';

  Future<List<TimetableEntry>> _getCachedTimetableList() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final str = prefs.getString(_kCachedTimetableKey);
      if (str != null && str.isNotEmpty) {
        final List<dynamic> list = jsonDecode(str);
        return list.map((j) => TimetableEntry.fromJson(j as Map<String, dynamic>)).toList();
      }
    } catch (e) {
      debugPrint('[TimetableCache] Read error: $e');
    }
    return [];
  }

  Future<void> _saveCachedTimetableList(List<TimetableEntry> entries) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(entries.map((e) => e.toJson()).toList());
      await prefs.setString(_kCachedTimetableKey, encoded);
      await prefs.setBool(_kTimetableSeededKey, true);
    } catch (e) {
      debugPrint('[TimetableCache] Write error: $e');
    }
  }

  Future<List<TimetableEntry>> getAllTimetable() async {
    // 1. Try Supabase
    if (_client != null) {
      try {
        final List<dynamic> data = await _client!
            .from('timetable_schedules')
            .select()
            .order('day_of_week')
            .order('start_time');
        final entries = data.map((j) => TimetableEntry.fromJson(j as Map<String, dynamic>)).toList();
        await _saveCachedTimetableList(entries);
        return entries;
      } catch (e) {
        debugPrint('[Timetable] Supabase query fallback: $e');
      }
    }

    // 2. Try Local Persistent Cache (respecting intentional empty state once initialized)
    try {
      final prefs = await SharedPreferences.getInstance().timeout(const Duration(seconds: 1));
      final alreadySeeded = prefs.getBool(_kTimetableSeededKey) ?? false;
      final cached = await _getCachedTimetableList().timeout(const Duration(seconds: 1));
      if (alreadySeeded || cached.isNotEmpty) {
        return cached;
      }
    } catch (_) {
      return const [];
    }

    // 3. Initial Seed if completely uninitialized
    final List<TimetableEntry> initialList = [];
    try {
      final teachers = await getTeachersList();
      final defaultSlots = [
        {'start': '04:00 AM', 'end': '08:00 AM', 'room': 'Library Hall', 'day': 'Monday - Thursday'},
        {'start': '03:00 PM', 'end': '05:30 PM', 'room': 'Room 1', 'day': 'Monday - Thursday'},
        {'start': '05:30 PM', 'end': '08:00 PM', 'room': 'Room 2', 'day': 'Friday & Saturday'},
      ];

      for (var teacher in teachers) {
        final classes = teacher.assignedClasses.isNotEmpty ? teacher.assignedClasses : kDefaultSubjects;
        for (int i = 0; i < classes.length; i++) {
          final slot = defaultSlots[i % defaultSlots.length];
          initialList.add(
            TimetableEntry(
              id: _generateUuid(),
              teacherId: teacher.id,
              teacherName: teacher.fullName,
              teacherIssuedId: teacher.issuedId,
              subjectName: classes[i],
              subjectCode: 'ISL-${101 + i}',
              dayOfWeek: slot['day']!,
              startTime: slot['start']!,
              endTime: slot['end']!,
              room: slot['room']!,
            ),
          );
        }
      }
    } catch (_) {}

    if (initialList.isNotEmpty) {
      await _saveCachedTimetableList(initialList);
    }
    return initialList;
  }

  Future<List<TimetableEntry>> getTeacherTimetable(String teacherId) async {
    final all = await getAllTimetable();
    final clean = teacherId.trim().toLowerCase();
    return all.where((t) {
      final tid = t.teacherId.trim().toLowerCase();
      final tiid = t.teacherIssuedId?.trim().toLowerCase();
      return tid == clean || (tiid != null && tiid == clean);
    }).toList();
  }

  Future<void> saveTimetableEntry(TimetableEntry entry) async {
    final uuidRegex = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
    final normalizedEntry = uuidRegex.hasMatch(entry.id)
        ? entry
        : TimetableEntry(
            id: _generateUuid(),
            teacherId: entry.teacherId,
            teacherName: entry.teacherName,
            teacherIssuedId: entry.teacherIssuedId,
            subjectName: entry.subjectName,
            subjectCode: entry.subjectCode,
            dayOfWeek: entry.dayOfWeek,
            startTime: entry.startTime,
            endTime: entry.endTime,
            room: entry.room,
          );

    // 1. Update persistent local cache
    final current = await getAllTimetable();
    final index = current.indexWhere((e) => e.id == entry.id || e.id == normalizedEntry.id);
    if (index >= 0) {
      current[index] = normalizedEntry;
    } else {
      current.add(normalizedEntry);
    }
    await _saveCachedTimetableList(current);

    // 2. Sync subject into teacher's assigned_classes
    try {
      final profile = await fetchCurrentUserProfile(normalizedEntry.teacherId);
      if (profile != null) {
        final currentClasses = List<String>.from(profile.assignedClasses);
        if (!currentClasses.contains(normalizedEntry.subjectName)) {
          currentClasses.add(normalizedEntry.subjectName);
          await assignTeacherClasses(
            teacherId: normalizedEntry.teacherId,
            classes: currentClasses,
          );
        }
      }
    } catch (_) {}

    // 3. Save to Supabase if table exists
    if (_client != null) {
      try {
        await _client!.from('timetable_schedules').upsert(normalizedEntry.toJson());
      } catch (e) {
        debugPrint('[Timetable] Supabase upsert non-critical: $e');
      }
    }
  }

  Future<void> deleteTimetableEntry(String id) async {
    // 1. Remove from persistent local cache
    final current = await getAllTimetable();
    final matchIndex = current.indexWhere((e) => e.id == id);
    if (matchIndex < 0) return;
    final removed = current[matchIndex];
    current.removeAt(matchIndex);
    await _saveCachedTimetableList(current);

    // 2. If teacher has no other timetable entries for this subject, update assignedClasses
    try {
      final hasOtherWithSubject = current.any(
        (e) => e.teacherId == removed.teacherId && e.subjectName == removed.subjectName,
      );
      if (!hasOtherWithSubject) {
        final profile = await fetchCurrentUserProfile(removed.teacherId);
        if (profile != null) {
          final updatedClasses = List<String>.from(profile.assignedClasses)..remove(removed.subjectName);
          await assignTeacherClasses(
            teacherId: removed.teacherId,
            classes: updatedClasses,
          );
        }
      }
    } catch (_) {}

    // 3. Try deleting from Supabase
    if (_client != null) {
      try {
        await _client!.from('timetable_schedules').delete().eq('id', id);
      } catch (e) {
        debugPrint('[Timetable] Supabase delete non-critical: $e');
      }
    }
  }

  // ---------------------------------------------------------------------------
  // WEB PUSH SUBSCRIPTIONS (CLOSED-APP PWA REMINDERS)
  // ---------------------------------------------------------------------------

  Future<bool> upsertPushSubscription({
    required String endpoint,
    required String p256dh,
    required String auth,
    required String platform,
    String? userAgent,
  }) async {
    if (_client == null) return false;
    final cleanEndpoint = endpoint.trim();
    final cleanP256dh = p256dh.trim();
    final cleanAuth = auth.trim();
    if (cleanEndpoint.isEmpty || cleanP256dh.isEmpty || cleanAuth.isEmpty) {
      return false;
    }

    try {
      final res = await _client!.rpc(
        'upsert_push_subscription',
        params: {
          'p_endpoint': cleanEndpoint,
          'p_p256dh': cleanP256dh,
          'p_auth': cleanAuth,
          'p_platform': platform,
          'p_user_agent': userAgent,
          'p_timezone': 'Asia/Kolkata',
        },
      );
      if (res is Map && res['success'] == true) {
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('[Push] upsert_push_subscription skipped/failed: $e');
      return false;
    }
  }

  Future<void> disablePushSubscription(String endpoint) async {
    if (_client == null || endpoint.trim().isEmpty) return;
    try {
      await _client!.rpc(
        'disable_push_subscription',
        params: {'p_endpoint': endpoint.trim()},
      );
    } catch (e) {
      debugPrint('[Push] disable_push_subscription error: $e');
    }
  }

  /// Registers a native device push token (`fcm`, `hms`, or `apns`) in Supabase
  /// so Netlify scheduled jobs can deliver Layer 1 closed-app reminders.
  Future<bool> registerNativePushToken({
    required String token,
    required String provider,
    String platform = 'android',
    String? userAgent,
    String timezone = 'Asia/Kolkata',
  }) async {
    if (_client == null || token.trim().isEmpty || provider.trim().isEmpty) {
      return false;
    }
    try {
      final res = await _client!.rpc(
        'register_native_push_token',
        params: {
          'p_token': token.trim(),
          'p_provider': provider.trim().toLowerCase(),
          'p_platform': platform.trim().toLowerCase(),
          'p_user_agent': userAgent,
          'p_timezone': timezone,
        },
      );
      if (res is Map) {
        return res['success'] == true;
      }
      return true;
    } catch (e) {
      debugPrint('[Push] register_native_push_token error: $e');
      return false;
    }
  }

  /// Disables a native push token using the composite endpoint key created
  /// by `register_native_push_token`.
  Future<void> unregisterNativePushToken({
    required String token,
    required String provider,
  }) async {
    final cleanToken = token.trim();
    final cleanProvider = provider.trim().toLowerCase();
    if (cleanToken.isEmpty || cleanProvider.isEmpty) return;
    await disablePushSubscription('$cleanProvider://$cleanToken');
  }

  // ---------------------------------------------------------------------------
  // EXCEL / WORKBOOK EXPORT AGGREGATION
  // ---------------------------------------------------------------------------

  /// Fetches all faculty, timetable slots, shift attendance records, and leave
  /// / override records across [fromDate]..[toDate] for Excel workbook export.
  Future<AttendanceExportBundle> getExportReportBundle({
    required DateTime fromDate,
    required DateTime toDate,
  }) async {
    final fromDay = DateTime(fromDate.year, fromDate.month, fromDate.day);
    final toDay = DateTime(toDate.year, toDate.month, toDate.day);
    final startStr = _dateString(fromDay);
    final endStr = _dateString(toDay);

    final teachers = await getTeachersList();
    final teacherById = {for (final t in teachers) t.id: t};
    final timetable = await getAllTimetable();

    List<ClassAttendanceRecord> classRecords = const [];
    List<TeacherAttendanceRecord> dailyRecords = const [];

    if (_client != null) {
      try {
        final List<dynamic> clsRows = await _client!
            .from('class_attendance')
            .select('*')
            .gte('date', startStr)
            .lte('date', endStr)
            .order('date', ascending: false)
            .order('scheduled_start_minutes', ascending: true);

        classRecords = clsRows.map((raw) {
          var rec = ClassAttendanceRecord.fromJson(raw as Map<String, dynamic>);
          final matched = teacherById[rec.teacherId];
          if (matched != null) {
            rec = rec.copyWith(
              teacherName: matched.fullName,
              teacherIssuedId: matched.issuedId ?? '',
            );
          }
          return rec;
        }).toList();
      } catch (e) {
        debugPrint('[Export] class_attendance query error: $e');
      }

      try {
        final List<dynamic> dayRows = await _client!
            .from('teacher_attendance')
            .select('*')
            .gte('date', startStr)
            .lte('date', endStr)
            .order('date', ascending: false);

        dailyRecords = dayRows.map((raw) {
          var rec = TeacherAttendanceRecord.fromJson(raw as Map<String, dynamic>);
          final matched = teacherById[rec.teacherId];
          if (matched != null) {
            rec = rec.copyWith(
              teacherName: matched.fullName,
              teacherIssuedId: matched.issuedId ?? '',
              assignedClasses: matched.assignedClasses,
            );
          }
          return rec;
        }).toList();
      } catch (e) {
        debugPrint('[Export] teacher_attendance query error: $e');
      }
    }

    return AttendanceExportBundle(
      fromDate: fromDay,
      toDate: toDay,
      teachers: teachers,
      timetable: timetable,
      classRecords: classRecords,
      dailyRecords: dailyRecords,
    );
  }

  // ---------------------------------------------------------------------------
  // HELPERS
  // ---------------------------------------------------------------------------
  String _todayString() => _dateString(DateTime.now());

  static String _dateString(DateTime dt) =>
      '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
}

class ShiftTemplateDraft {
  final StandardShiftSpec spec;
  final String? oldStartTime;
  final String? oldEndTime;

  const ShiftTemplateDraft({
    required this.spec,
    this.oldStartTime,
    this.oldEndTime,
  });
}

class AttendanceExportBundle {
  final DateTime fromDate;
  final DateTime toDate;
  final List<UserProfile> teachers;
  final List<TimetableEntry> timetable;
  final List<ClassAttendanceRecord> classRecords;
  final List<TeacherAttendanceRecord> dailyRecords;

  const AttendanceExportBundle({
    required this.fromDate,
    required this.toDate,
    required this.teachers,
    required this.timetable,
    required this.classRecords,
    required this.dailyRecords,
  });
}
