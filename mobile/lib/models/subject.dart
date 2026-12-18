// subject.dart — Domain model for dynamic subjects and modules managed by Super Admin.

class Subject {
  final String id;
  final String name;
  final String? code;
  final String? department;
  final String? description;
  final bool isActive;
  final DateTime? createdAt;

  const Subject({
    required this.id,
    required this.name,
    this.code,
    this.department,
    this.description,
    this.isActive = true,
    this.createdAt,
  });

  factory Subject.fromJson(Map<String, dynamic> json) {
    return Subject(
      id: json['id'] as String,
      name: json['name'] as String? ?? 'Untitled Subject',
      code: json['code'] as String?,
      department: json['department'] as String?,
      description: json['description'] as String?,
      isActive: json['is_active'] as bool? ?? true,
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'] as String)
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      if (code != null) 'code': code,
      if (department != null) 'department': department,
      if (description != null) 'description': description,
      'is_active': isActive,
    };
  }

  Subject copyWith({
    String? id,
    String? name,
    String? code,
    String? department,
    String? description,
    bool? isActive,
    DateTime? createdAt,
  }) {
    return Subject(
      id: id ?? this.id,
      name: name ?? this.name,
      code: code ?? this.code,
      department: department ?? this.department,
      description: description ?? this.description,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
