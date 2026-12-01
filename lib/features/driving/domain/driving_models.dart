/// The signed-in user's driver view of Fleet (`GET /driving`): invitations to
/// drive for a company and the vehicles assigned to them. Drivers are not
/// company members — this is all of Fleet they see.
class DrivingOverview {
  const DrivingOverview({required this.invites, required this.assignments});

  final List<DrivingInvite> invites;
  final List<DrivingAssignment> assignments;

  bool get isEmpty => invites.isEmpty && assignments.isEmpty;

  factory DrivingOverview.fromJson(Map<String, dynamic> json) {
    return DrivingOverview(
      invites: _list(json['invites']).map(DrivingInvite.fromJson).toList(),
      assignments: _list(
        json['assignments'],
      ).map(DrivingAssignment.fromJson).toList(),
    );
  }
}

class DrivingInvite {
  const DrivingInvite({
    required this.id,
    required this.organisationName,
    required this.driverName,
    this.region,
  });

  final String id;
  final String organisationName;
  final String driverName;
  final String? region;

  factory DrivingInvite.fromJson(Map<String, dynamic> json) {
    return DrivingInvite(
      id: '${json['id']}',
      organisationName: _orgName(json['organisation']),
      driverName: '${json['driver_name'] ?? ''}',
      region: json['region']?.toString(),
    );
  }
}

class DrivingAssignment {
  const DrivingAssignment({
    required this.id,
    required this.organisationName,
    required this.driverName,
    required this.vehicles,
    this.region,
  });

  final String id;
  final String organisationName;
  final String driverName;
  final String? region;
  final List<DrivingVehicle> vehicles;

  factory DrivingAssignment.fromJson(Map<String, dynamic> json) {
    return DrivingAssignment(
      id: '${json['id']}',
      organisationName: _orgName(json['organisation']),
      driverName: '${json['driver_name'] ?? ''}',
      region: json['region']?.toString(),
      vehicles: _list(json['vehicles']).map(DrivingVehicle.fromJson).toList(),
    );
  }
}

class DrivingVehicle {
  const DrivingVehicle({
    required this.id,
    this.vehicleId,
    this.plateNumber,
    this.make,
    this.model,
    this.year,
    this.color,
    this.imageUrl,
    this.region,
    this.department,
    this.fuelCard,
  });

  final String id;

  /// The underlying vehicle; recording a journey with it shares the trip with
  /// the company. Absent from older servers.
  final String? vehicleId;
  final String? plateNumber;
  final String? make;
  final String? model;
  final int? year;
  final String? color;
  final String? imageUrl;
  final String? region;
  final String? department;
  final DrivingFuelCard? fuelCard;

  String get title =>
      [make, model].whereType<String>().where((s) => s.isNotEmpty).join(' ');

  factory DrivingVehicle.fromJson(Map<String, dynamic> json) {
    final card = json['fuel_card'];
    return DrivingVehicle(
      id: '${json['id']}',
      vehicleId: json['vehicle_id']?.toString(),
      plateNumber: json['plate_number']?.toString(),
      make: json['make']?.toString(),
      model: json['model']?.toString(),
      year: json['year'] is int
          ? json['year'] as int
          : int.tryParse('${json['year'] ?? ''}'),
      color: json['color']?.toString(),
      imageUrl: json['image_url']?.toString(),
      region: json['region']?.toString(),
      department: json['department']?.toString(),
      fuelCard: card is Map
          ? DrivingFuelCard.fromJson(card.map((k, v) => MapEntry('$k', v)))
          : null,
    );
  }
}

class DrivingFuelCard {
  const DrivingFuelCard({
    required this.status,
    required this.lastFour,
    this.cardNumber,
    this.qrPayload,
    this.blocked = false,
  });

  final String status;
  final String lastFour;

  /// The company's Fleet plan is unpaid: the card can't be used.
  final bool blocked;

  /// Present only while the card is ACTIVE (presentable at the pump).
  final String? cardNumber;
  final String? qrPayload;

  bool get isActive => status == 'ACTIVE' && !blocked && cardNumber != null;

  factory DrivingFuelCard.fromJson(Map<String, dynamic> json) {
    return DrivingFuelCard(
      status: '${json['status'] ?? ''}',
      lastFour: '${json['last_four'] ?? ''}',
      cardNumber: json['card_number']?.toString(),
      qrPayload: json['qr_payload']?.toString(),
      blocked: json['blocked'] == true,
    );
  }
}

List<Map<String, dynamic>> _list(Object? value) {
  if (value is! List) return const [];
  return value
      .whereType<Map>()
      .map((m) => m.map((k, v) => MapEntry('$k', v)))
      .toList();
}

String _orgName(Object? organisation) {
  if (organisation is Map && organisation['name'] != null) {
    return '${organisation['name']}';
  }
  return 'A fleet company';
}
