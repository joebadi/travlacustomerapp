import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:travla_customer_app/app/theme/app_colors.dart';
import 'package:travla_customer_app/features/claims/domain/claim_models.dart';

class ClaimTone {
  const ClaimTone(this.fg, this.bg);
  final Color fg;
  final Color bg;
}

ClaimTone claimStatusTone(String status) => switch (status) {
  'DRAFT' => const ClaimTone(Color(0xFF53615B), Color(0xFFEDF0EF)),
  'PENDING_PAYMENT' => const ClaimTone(AppColors.orangeDark, Color(0xFFFFE9E1)),
  'SUBMITTED' ||
  'IN_REVIEW' ||
  'ASSESSMENT' => const ClaimTone(AppColors.forest700, Color(0xFFDDF2E8)),
  'APPROVED' ||
  'SETTLED' => const ClaimTone(AppColors.forest700, Color(0xFFDDF2E8)),
  'REJECTED' => const ClaimTone(AppColors.danger, Color(0xFFFFE3E1)),
  'DISPUTED' => const ClaimTone(AppColors.orangeDark, Color(0xFFFFE9E1)),
  _ => const ClaimTone(Color(0xFF53615B), Color(0xFFEDF0EF)),
};

class ClaimStatusPill extends StatelessWidget {
  const ClaimStatusPill({super.key, required this.status, required this.label});

  final String status;
  final String label;

  @override
  Widget build(BuildContext context) {
    final tone = claimStatusTone(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: tone.bg,
        borderRadius: BorderRadius.circular(30),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: tone.fg,
          fontSize: 10,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}

/// Staged-rollout gate — shown when the backend reports claims aren't yet
/// available for this account.
class ClaimsComingSoon extends StatelessWidget {
  const ClaimsComingSoon({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 74,
              height: 74,
              decoration: const BoxDecoration(
                color: AppColors.forest100,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.gavel_rounded,
                size: 34,
                color: AppColors.forest700,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Claims are coming soon',
              style: Theme.of(context).textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            const Text(
              'Filing insurance claims in the app is being rolled out gradually. '
              'We\'ll let you know the moment it\'s available for your account.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.muted, height: 1.5),
            ),
          ],
        ),
      ),
    );
  }
}

class ClaimErrorState extends StatelessWidget {
  const ClaimErrorState({
    super.key,
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.cloud_off_outlined,
              size: 40,
              color: AppColors.muted,
            ),
            const SizedBox(height: 14),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }
}

/// A vertical status timeline for the claim lifecycle.
class ClaimTimeline extends StatelessWidget {
  const ClaimTimeline({super.key, required this.status});

  final String status;

  static const _steps = <({String key, String label})>[
    (key: 'SUBMITTED', label: 'Submitted'),
    (key: 'IN_REVIEW', label: 'In review'),
    (key: 'ASSESSMENT', label: 'Assessment'),
    (key: 'DECISION', label: 'Decision'),
    (key: 'SETTLED', label: 'Settled'),
  ];

  int get _reached {
    switch (status) {
      case 'DRAFT':
      case 'PENDING_PAYMENT':
        return -1;
      case 'SUBMITTED':
        return 0;
      case 'IN_REVIEW':
        return 1;
      case 'ASSESSMENT':
        return 2;
      case 'APPROVED':
      case 'REJECTED':
      case 'DISPUTED':
        return 3;
      case 'SETTLED':
        return 4;
      default:
        return -1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final reached = _reached;
    final rejected = status == 'REJECTED';

    return Column(
      children: List.generate(_steps.length, (i) {
        final step = _steps[i];
        final done = i <= reached;
        final isDecision = step.key == 'DECISION';
        final tone = (isDecision && rejected && i == reached)
            ? AppColors.danger
            : AppColors.forest700;
        final label = (isDecision && i == reached)
            ? (rejected ? 'Decision — declined' : 'Decision — approved')
            : step.label;

        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Column(
                children: [
                  Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color: done ? tone : AppColors.white,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: done ? tone : AppColors.border,
                        width: 2,
                      ),
                    ),
                    child: done
                        ? const Icon(Icons.check, size: 11, color: Colors.white)
                        : null,
                  ),
                  if (i != _steps.length - 1)
                    Expanded(
                      child: Container(
                        width: 2,
                        color: i < reached ? tone : AppColors.border,
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 12),
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Text(
                  label,
                  style: TextStyle(
                    color: done ? AppColors.ink : AppColors.muted,
                    fontWeight: done ? FontWeight.w800 : FontWeight.w500,
                    fontSize: 13.5,
                  ),
                ),
              ),
            ],
          ),
        );
      }),
    );
  }
}

/// One claim in a list (the claims page, a vehicle's insurance tab). Claims
/// waiting on the claimant say what's needed so they're easy to pick up again.
class ClaimCard extends StatelessWidget {
  const ClaimCard({required this.claim, this.showVehicle = true, super.key});

  final InsuranceClaim claim;
  final bool showVehicle;

  @override
  Widget build(BuildContext context) {
    final action = switch (claim.status) {
      'DRAFT' => 'Not submitted yet. Tap to finish and submit.',
      'PENDING_PAYMENT' => 'Police-report fee unpaid. Tap to pay and submit.',
      _ => null,
    };
    final vehicle = [
      if (claim.vehicleName != null) claim.vehicleName!,
      if (claim.vehiclePlate != null) claim.vehiclePlate!,
    ].join(' · ');

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: action != null ? AppColors.orange : AppColors.border,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push('/more/claims/${claim.id}'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      claim.claimTypeLabel ?? 'Claim',
                      style: const TextStyle(
                        color: AppColors.ink,
                        fontWeight: FontWeight.w900,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ClaimStatusPill(
                    status: claim.status,
                    label: claim.statusLabel,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                [
                  if (claim.claimNumber != null) claim.claimNumber!,
                  if (showVehicle && vehicle.isNotEmpty) vehicle,
                ].join('  ·  '),
                style: const TextStyle(color: AppColors.muted, fontSize: 12),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Icon(
                    Icons.event_outlined,
                    size: 15,
                    color: AppColors.muted,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Incident ${claimDate(claim.incidentDate)}',
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 12,
                    ),
                  ),
                  const Spacer(),
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: AppColors.muted,
                  ),
                ],
              ),
              if (action != null) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.orangeSoft,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    action,
                    style: const TextStyle(
                      color: AppColors.orangeDark,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// "3 Dec 2026" from an ISO date, or '' when missing.
String claimDate(String? iso) {
  if (iso == null || iso.isEmpty) return '';
  final date = DateTime.tryParse(iso)?.toLocal();
  if (date == null) return iso;
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${date.day} ${months[date.month - 1]} ${date.year}';
}

/// "1 open claim", "2 past claims", "1 open · 3 claims"; null when none.
String? claimCountLabel(List<InsuranceClaim> claims) {
  if (claims.isEmpty) return null;
  final total = claims.length;
  final open = claims.where((c) => !c.isClosed).length;
  String plural(int n, String word) => '$n $word${n == 1 ? '' : 's'}';
  if (open == total) return plural(open, 'open claim');
  if (open == 0) return plural(total, 'past claim');
  return '$open open · ${plural(total, 'claim')}';
}
