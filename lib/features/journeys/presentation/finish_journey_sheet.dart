import 'package:flutter/material.dart';
import 'package:travla_customer_app/app/theme/app_colors.dart';
import 'package:travla_customer_app/features/journeys/presentation/journey_action_sheet.dart';

/// True confirms saving (or discarding an empty trail); false keeps recording.
Future<bool?> showFinishJourneySheet(
  BuildContext context, {
  required bool hasTrail,
  required bool paused,
  required String distance,
  required String duration,
}) => showModalBottomSheet<bool>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: AppColors.white,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
  ),
  builder: (context) => JourneyActionSheet(
    icon: hasTrail ? Icons.flag_rounded : Icons.route_rounded,
    title: hasTrail ? 'Finish your journey?' : 'No movement recorded yet',
    description: hasTrail
        ? 'Save your route and revisit it anytime in My journeys.'
        : 'There isn’t a route to save yet. Keep recording when you start moving, or discard this journey.',
    onClose: () => Navigator.of(context).pop(false),
    content: hasTrail
        ? Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: AppColors.forest50,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.forest100),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _SummaryStat(
                    icon: Icons.route_rounded,
                    value: distance,
                    label: 'Distance',
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: _SummaryStat(
                    icon: Icons.schedule_rounded,
                    value: duration,
                    label: 'Duration',
                  ),
                ),
              ],
            ),
          )
        : const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.info_outline_rounded,
                size: 20,
                color: AppColors.muted,
              ),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Discarding removes this journey without saving it.',
                  style: TextStyle(color: AppColors.muted, height: 1.5),
                ),
              ),
            ],
          ),
    actions: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FilledButton.icon(
          onPressed: () => Navigator.of(context).pop(hasTrail),
          icon: Icon(hasTrail ? Icons.check_rounded : Icons.play_arrow_rounded),
          label: Text(
            hasTrail
                ? 'Finish & save'
                : (paused ? 'Stay paused' : 'Keep recording'),
          ),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.forest700,
            minimumSize: const Size.fromHeight(52),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => Navigator.of(context).pop(!hasTrail),
          style: TextButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            foregroundColor: hasTrail ? AppColors.ink : AppColors.danger,
          ),
          child: Text(
            hasTrail
                ? (paused ? 'Stay paused' : 'Keep recording')
                : 'Discard journey',
          ),
        ),
      ],
    ),
  ),
);

class _SummaryStat extends StatelessWidget {
  const _SummaryStat({
    required this.icon,
    required this.value,
    required this.label,
  });
  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 20, color: AppColors.forest700),
      const SizedBox(height: 12),
      Text(
        value,
        style: const TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w800,
          color: AppColors.forest900,
        ),
      ),
      const SizedBox(height: 3),
      Text(label, style: const TextStyle(color: AppColors.muted, fontSize: 12)),
    ],
  );
}
