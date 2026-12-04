/// Coverage tiers offered by Nigerian motor insurers — mirrors the backend
/// `InsuranceCoverageType` enum.
const coverageTypeOptions = <({String value, String label})>[
  (value: 'THIRD_PARTY', label: 'Third-Party'),
  (value: 'THIRD_PARTY_FIRE_THEFT', label: 'Third-Party, Fire & Theft'),
  (value: 'COMPREHENSIVE', label: 'Comprehensive'),
];

/// Why each cover type can't be bought right now, keyed by type. Mirrors the
/// backend `Vehicle::coverPurchaseBlock`: only live or in-progress cover of the
/// SAME type blocks a new policy, so Third-Party and Comprehensive can sit side
/// by side. Types missing from the map are free to buy.
Map<String, String> blockedCoverTypes(Iterable<InsurancePolicy> policies) {
  final blocked = <String, String>{};
  for (final policy in policies) {
    final type = policy.coverageType;
    if (type == null || policy.status == 'CANCELLED') continue;
    if (policy.isPending) {
      blocked.putIfAbsent(type, () => 'Already being arranged');
    } else if (!policy.isExpired) {
      blocked[type] = 'You already have this cover';
    }
  }
  return blocked;
}

/// Whether an expired policy is still worth renewing: not when the vehicle has
/// since taken out live cover of the same type (other types don't matter).
bool expiredRenewalSuperseded(
  InsurancePolicy policy,
  Iterable<InsurancePolicy> policies,
) =>
    policy.isExpired &&
    policies.any(
      (other) =>
          other.id != policy.id &&
          !other.isPending &&
          other.isActive &&
          other.coverageType == policy.coverageType,
    );

class InsuranceCompany {
  const InsuranceCompany({
    required this.id,
    required this.name,
    this.shortName,
  });

  final String id;
  final String name;
  final String? shortName;

  factory InsuranceCompany.fromJson(Map<String, dynamic> json) {
    return InsuranceCompany(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      shortName: json['short_name']?.toString(),
    );
  }
}

class InsurancePolicy {
  const InsurancePolicy({
    required this.id,
    required this.vehicleId,
    required this.provider,
    this.insurerLikely = false,
    required this.policyNumber,
    required this.coverageType,
    required this.coverageLabel,
    required this.sourceLabel,
    required this.isVerified,
    required this.startDate,
    required this.endDate,
    required this.premiumNaira,
    required this.excessNaira,
    required this.status,
    required this.statusLabel,
    required this.daysToExpiry,
    required this.isExpired,
    required this.isPending,
    required this.hasDocument,
    required this.documentUrl,
    required this.documentMime,
    required this.vehicleName,
    required this.vehiclePlate,
  });

  final String id;
  final String vehicleId;
  final String? provider;

  /// The insurer was identified from the policy's Brown Card code, not
  /// confirmed.
  final bool insurerLikely;
  final String? policyNumber;
  final String? coverageType;
  final String? coverageLabel;
  final String? sourceLabel;
  final bool isVerified;
  final String? startDate;
  final String? endDate;
  final String premiumNaira;
  final String excessNaira;
  final String status;
  final String statusLabel;
  final int? daysToExpiry;
  final bool isExpired;
  final bool isPending;
  final bool hasDocument;
  final String? documentUrl;
  final String? documentMime;
  final String? vehicleName;
  final String? vehiclePlate;

  bool get isActive => status == 'ACTIVE' && !isExpired;

  /// Mirrors the backend eligibility (RenewalEligibilityService::checkInsurance):
  /// renewable when not cancelled/pending and either already expired or within
  /// 30 days of expiry. Applies to NIID-found policies too.
  bool get canRenew {
    if (status == 'CANCELLED' || isPending) return false;
    if (isExpired) return true;
    return daysToExpiry != null && daysToExpiry! <= 30;
  }

  factory InsurancePolicy.fromJson(Map<String, dynamic> json) {
    final vehicle = json['vehicle'];
    final vehicleJson = vehicle is Map ? vehicle : const {};
    final make = vehicleJson['make']?.toString() ?? '';
    final model = vehicleJson['model']?.toString() ?? '';
    final name = [make, model].where((s) => s.isNotEmpty).join(' ');

    return InsurancePolicy(
      id: json['id']?.toString() ?? '',
      vehicleId: json['vehicle_id']?.toString() ?? '',
      provider: json['provider']?.toString(),
      insurerLikely: json['insurer_confidence'] == 'LIKELY',
      policyNumber: json['policy_number']?.toString(),
      coverageType: json['coverage_type']?.toString(),
      coverageLabel: json['coverage_label']?.toString(),
      sourceLabel: json['source_label']?.toString(),
      isVerified: json['is_verified'] == true,
      startDate: json['start_date']?.toString(),
      endDate: json['end_date']?.toString(),
      premiumNaira: json['premium_naira']?.toString() ?? '0.00',
      excessNaira: json['excess_naira']?.toString() ?? '0.00',
      status: json['status']?.toString() ?? 'ACTIVE',
      statusLabel: json['status_label']?.toString() ?? 'Active',
      daysToExpiry: json['days_to_expiry'] is num
          ? (json['days_to_expiry'] as num).toInt()
          : null,
      isExpired: json['is_expired'] == true,
      isPending: json['is_pending'] == true,
      hasDocument: json['has_document'] == true,
      documentUrl: json['document_url']?.toString(),
      documentMime: json['document_mime']?.toString(),
      vehicleName: name.isEmpty ? null : name,
      vehiclePlate: vehicleJson['plate_number']?.toString(),
    );
  }
}

/// Cached third-party (NIID) verification for a vehicle. [outcome] is null when
/// the vehicle has never been checked.
class InsuranceVerification {
  const InsuranceVerification({
    required this.outcome,
    required this.outcomeLabel,
    required this.provider,
    required this.policiesFound,
    required this.checkedAt,
    required this.nextCheckAt,
    required this.isDue,
    required this.errorMessage,
    required this.hasValidPlate,
  });

  final String? outcome;
  final String? outcomeLabel;
  final String? provider;
  final int policiesFound;
  final String? checkedAt;
  final String? nextCheckAt;
  final bool isDue;
  final String? errorMessage;
  final bool hasValidPlate;

  bool get hasRun => outcome != null;

  factory InsuranceVerification.fromJson(Map<String, dynamic> json) {
    return InsuranceVerification(
      outcome: json['outcome']?.toString(),
      outcomeLabel: json['outcome_label']?.toString(),
      provider: json['provider']?.toString(),
      policiesFound: json['policies_found'] is num
          ? (json['policies_found'] as num).toInt()
          : 0,
      checkedAt: json['checked_at']?.toString(),
      nextCheckAt: json['next_check_at']?.toString(),
      isDue: json['is_due'] == true,
      errorMessage: json['error_message']?.toString(),
      hasValidPlate: json['has_valid_plate'] == true,
    );
  }
}

/// Insurance verification for an arbitrary plate (including another driver's
/// vehicle). Uses the same outcome/policy vocabulary as saved-vehicle checks.
class PlateInsuranceVerification {
  const PlateInsuranceVerification({
    required this.plate,
    required this.outcome,
    required this.found,
    required this.policies,
  });

  final String plate;
  final String outcome;
  final bool found;
  final List<
    ({
      String? coverageType,
      String? coverageLabel,
      String? startDate,
      String? endDate,
    })
  >
  policies;

  bool get isPending => outcome == 'PENDING';
  bool get inconclusive => !found && outcome != 'NOT_FOUND';

  factory PlateInsuranceVerification.fromJson(
    Map<String, dynamic> json, {
    String? requestedPlate,
  }) {
    // The plate endpoint returns a flat verification today; the saved-vehicle
    // service uses {verification, policies}. Accept both server envelopes.
    final rawVerification = json['verification'];
    final verification = rawVerification is Map ? rawVerification : json;
    final outcome =
        verification['outcome']?.toString().toUpperCase() ?? 'UNKNOWN';
    final rawPolicies = json['policies'] ?? verification['policies'];
    return PlateInsuranceVerification(
      plate:
          json['plate']?.toString() ??
          verification['plate']?.toString() ??
          requestedPlate ??
          '',
      outcome: outcome,
      found: verification['found'] is bool
          ? verification['found'] == true
          : outcome == 'FOUND',
      policies: (rawPolicies is List ? rawPolicies : const [])
          .whereType<Map>()
          .map(
            (policy) => (
              coverageType: policy['coverage_type']?.toString(),
              coverageLabel: policy['coverage_label']?.toString(),
              startDate: policy['start_date']?.toString(),
              endDate: policy['end_date']?.toString(),
            ),
          )
          .toList(growable: false),
    );
  }
}

/// A vehicle's verification status and saved policies, matching the
/// `/vehicles/{id}/insurance-verification` response.
class VehicleInsurance {
  const VehicleInsurance({required this.verification, required this.policies});

  final InsuranceVerification verification;
  final List<InsurancePolicy> policies;
}

/// Quote for renewing an existing policy (`/insurance-renewals/quote`).
class InsuranceRenewalQuote {
  const InsuranceRenewalQuote({
    required this.eligible,
    required this.reason,
    required this.automated,
    required this.priceNaira,
    required this.deliveryFeeNaira,
    required this.totalNaira,
    required this.walletBalanceNaira,
    required this.sufficientBalance,
    required this.shortfallNaira,
  });

  final bool eligible;
  final String? reason;
  final bool automated;
  final String priceNaira;
  final String deliveryFeeNaira;
  final String totalNaira;
  final String walletBalanceNaira;
  final bool sufficientBalance;
  final String shortfallNaira;

  factory InsuranceRenewalQuote.fromJson(Map<String, dynamic> json) {
    return InsuranceRenewalQuote(
      eligible: json['eligible'] == true,
      reason: json['reason']?.toString(),
      automated: json['automated'] == true,
      priceNaira: json['price_naira']?.toString() ?? '0.00',
      deliveryFeeNaira: json['delivery_fee_naira']?.toString() ?? '0.00',
      totalNaira: json['total_naira']?.toString() ?? '0.00',
      walletBalanceNaira: json['wallet_balance_naira']?.toString() ?? '0.00',
      sufficientBalance: json['sufficient_balance'] == true,
      shortfallNaira: json['shortfall_naira']?.toString() ?? '0.00',
    );
  }
}

/// Quote for buying a fresh policy (`/vehicles/{id}/insurance-purchase/quote`).
class InsuranceBuyQuote {
  const InsuranceBuyQuote({
    required this.available,
    required this.reason,
    required this.automated,
    required this.providerLabel,
    required this.priceNaira,
    required this.deliveryFeeNaira,
    required this.totalNaira,
    required this.walletBalanceNaira,
    required this.sufficientBalance,
    required this.shortfallNaira,
  });

  final bool available;
  final String? reason;
  final bool automated;
  final String? providerLabel;
  final String priceNaira;
  final String deliveryFeeNaira;
  final String totalNaira;
  final String walletBalanceNaira;
  final bool sufficientBalance;
  final String shortfallNaira;

  factory InsuranceBuyQuote.fromJson(Map<String, dynamic> json) {
    return InsuranceBuyQuote(
      available: json['available'] == true,
      reason: json['reason']?.toString(),
      automated: json['automated'] == true,
      providerLabel: json['provider_label']?.toString(),
      priceNaira: json['price_naira']?.toString() ?? '0.00',
      deliveryFeeNaira: json['delivery_fee_naira']?.toString() ?? '0.00',
      totalNaira: json['total_naira']?.toString() ?? '0.00',
      walletBalanceNaira: json['wallet_balance_naira']?.toString() ?? '0.00',
      sufficientBalance: json['sufficient_balance'] == true,
      shortfallNaira: json['shortfall_naira']?.toString() ?? '0.00',
    );
  }
}
