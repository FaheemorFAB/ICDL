// user_profile.dart — Domain model for system users (Super Admin and Teachers).

import '../core/constants/campus_time.dart';

enum UserRole {
  superAdmin('super_admin', 'Super Admin'),
  manager('manager', 'Manager'),
  teacher('teacher', 'Teacher');

  final String value;
  final String label;
  const UserRole(this.value, this.label);

  bool get isStaff => this == UserRole.teacher || this == UserRole.manager;

  static UserRole fromString(String val) {
    switch (val.trim().toLowerCase()) {
      case 'super_admin':
      case 'superadmin':
      case 'admin':
        return UserRole.superAdmin;
      case 'manager':
      case 'supervisor':
        return UserRole.manager;
      case 'teacher':
      case 'instructor':
      default:
        return UserRole.teacher;
    }
  }
}

class UserProfile {
  final String id;
  final String? issuedId; // T-XXXX for teachers, null for super_admin
  final String? email; // Required for super_admin; optional for teachers
  final String fullName;
  final UserRole role;
  final String? campusId;
  final List<String> assignedClasses; // e.g. ["Computer Essentials", "Spreadsheets"]
  final String? department; // e.g. "Information Technology"
  final bool isActive;
  final DateTime? createdAt;

  const UserProfile({
    required this.id,
    this.issuedId,
    this.email,
    required this.fullName,
    required this.role,
    this.campusId,
    this.assignedClasses = const [],
    this.department,
    this.isActive = true,
    this.createdAt,
  });

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    List<String> classes = [];
    if (json['assigned_classes'] is List) {
      classes = List<String>.from(json['assigned_classes'] as List);
    } else if (json['assigned_classes'] is String &&
        (json['assigned_classes'] as String).isNotEmpty) {
      classes = (json['assigned_classes'] as String)
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }

    return UserProfile(
      id: json['id'] as String,
      issuedId: json['issued_id'] as String?,
      email: json['email'] as String?,
      fullName: json['full_name'] as String? ?? 'User',
      role: UserRole.fromString(json['role'] as String? ?? 'teacher'),
      campusId: json['campus_id'] as String?,
      assignedClasses: classes,
      department: json['department'] as String?,
      isActive: json['is_active'] as bool? ?? true,
      createdAt: CampusTime.parseServerTimestamp(json['created_at']?.toString()),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'issued_id': issuedId,
      'email': email,
      'full_name': fullName,
      'role': role.value,
      'campus_id': campusId,
      'assigned_classes': assignedClasses,
      'department': department,
      'is_active': isActive,
      if (createdAt != null) 'created_at': CampusTime.toUtcIso(createdAt!),
    };
  }

  UserProfile copyWith({
    String? id,
    String? issuedId,
    String? email,
    String? fullName,
    UserRole? role,
    String? campusId,
    List<String>? assignedClasses,
    String? department,
    bool? isActive,
    DateTime? createdAt,
  }) {
    return UserProfile(
      id: id ?? this.id,
      issuedId: issuedId ?? this.issuedId,
      email: email ?? this.email,
      fullName: fullName ?? this.fullName,
      role: role ?? this.role,
      campusId: campusId ?? this.campusId,
      assignedClasses: assignedClasses ?? this.assignedClasses,
      department: department ?? this.department,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
