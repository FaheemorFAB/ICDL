// campus.dart — Domain model for the ICDL campus and its geofence configuration.

class Campus {
  final String id;
  final String name;
  final String? address;
  final double latitude;
  final double longitude;
  final double radiusMeters;
  final bool isActive;

  const Campus({
    required this.id,
    required this.name,
    this.address,
    required this.latitude,
    required this.longitude,
    required this.radiusMeters,
    this.isActive = true,
  });

  factory Campus.fromJson(Map<String, dynamic> json) {
    return Campus(
      id: json['id'] as String,
      name: json['name'] as String? ?? 'Campus',
      address: json['address'] as String?,
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      radiusMeters: (json['radius_meters'] as num?)?.toDouble() ?? 100.0,
      isActive: json['is_active'] as bool? ?? true,
    );
  }

  // The fixed UUID for the ICDL Main Training Center — coordinates & radius live server-side.
  static const String defaultCampusId = '11111111-1111-1111-1111-111111111111';

  static const Campus defaultCampus = Campus(
    id: defaultCampusId,
    name: 'ICDL Main Campus',
    address: 'Campus Grounds',
    latitude: 0.0,
    longitude: 0.0,
    radiusMeters: 0.0,
    isActive: true,
  );
}
