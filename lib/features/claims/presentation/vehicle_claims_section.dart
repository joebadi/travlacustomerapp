import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:travla_customer_app/app/theme/app_colors.dart';
import 'package:travla_customer_app/features/claims/data/claim_repository.dart';
import 'package:travla_customer_app/features/claims/domain/claim_models.dart';
import 'package:travla_customer_app/features/claims/presentation/claim_widgets.dart';

/// A vehicle's claims on its insurance tab: open ones first, then past, with
/// a shortcut to file a new claim for this vehicle. Shares the claims-page
/// list (one request, same cache) and filters it to this car. Hidden for
/// accounts the claims rollout doesn't include yet.
class VehicleClaimsSection extends ConsumerWidget {
  const VehicleClaimsSection({required this.vehicleId, super.key});

  final String vehicleId;

  /// Past claims beyond this are on the claims page.
  static const _pastShown = 3;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final claims = ref.watch(claimsListProvider);
    if (claims.hasError && claims.error is ClaimsUnavailable) {
      return const SizedBox.shrink();
    }

    final list = (claims.value ?? const <InsuranceClaim>[])
        .where((c) => c.vehicleId == vehicleId)
        .toList(growable: false);
    final open = list.where((c) => !c.isClosed).toList(growable: false);
    final past = list.where((c) => c.isClosed).toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 4,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Claims',
                  style: TextStyle(
                    color: AppColors.ink,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -.4,
                  ),
                ),
                const SizedBox(width: 8),
                if (claims.hasValue)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.forest50,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${list.length}',
                      style: const TextStyle(
                        color: AppColors.forest700,
                        fontWeight: FontWeight.w900,
                        fontSize: 12,
                      ),
                    ),
                  ),
              ],
            ),
            TextButton.icon(
              onPressed: () =>
                  context.push('/more/claims/new?vehicle=$vehicleId'),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.forest700,
                minimumSize: const Size(0, 44),
              ),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text(
                'File a claim',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (claims.isLoading && !claims.hasValue)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else if (claims.hasError)
          _Message(
            'Claims could not be loaded.',
            action: TextButton(
              onPressed: () => ref.invalidate(claimsListProvider),
              child: const Text('Retry'),
            ),
          )
        else if (list.isEmpty)
          const _Message(
            'If your vehicle is damaged, stolen or involved in an incident, start your claim here.',
            title: 'No claims yet',
          )
        else ...[
          for (final claim in open) ClaimCard(claim: claim, showVehicle: false),
          for (final claim in past.take(_pastShown))
            ClaimCard(claim: claim, showVehicle: false),
          if (past.length > _pastShown)
            TextButton(
              onPressed: () => context.push('/more/claims'),
              child: Text('See all ${list.length} claims'),
            ),
        ],
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text, {this.action, this.title});

  final String text;
  final String? title;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.forest50,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.assignment_outlined,
              color: AppColors.forest700,
              size: 22,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null) ...[
                  Text(
                    title!,
                    style: const TextStyle(
                      color: AppColors.ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                Text(
                  text,
                  style: const TextStyle(
                    color: AppColors.muted,
                    fontSize: 12,
                    height: 1.6,
                  ),
                ),
                ?action,
              ],
            ),
          ),
        ],
      ),
    );
  }
}
