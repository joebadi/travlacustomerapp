import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:travla_customer_app/app/theme/app_colors.dart';
import 'package:travla_customer_app/features/driving/data/driving_repository.dart';

/// Home dashboard entry to "Driving". Renders nothing unless the user has a
/// driver invitation or drives for a fleet, so ordinary owners never see it.
class DrivingHomeCard extends ConsumerWidget {
  const DrivingHomeCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(drivingOverviewProvider).asData?.value;
    if (data == null || data.isEmpty) return const SizedBox.shrink();

    final invited = data.invites.isNotEmpty;
    final title = invited
        ? '${data.invites.first.organisationName} invited you to drive'
        : data.assignments.length == 1
        ? 'You drive for ${data.assignments.first.organisationName}'
        : 'You drive for ${data.assignments.length} fleets';
    final subtitle = invited
        ? 'Accept to see your vehicle and fuel card.'
        : 'Your vehicles and fuel card for the pump.';

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Material(
        color: invited ? AppColors.orangeSoft : AppColors.forest50,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => context.push('/more/driving'),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: invited ? AppColors.orange : AppColors.forest700,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.badge_outlined,
                    color: AppColors.white,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          color: AppColors.ink,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          color: AppColors.muted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: AppColors.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
