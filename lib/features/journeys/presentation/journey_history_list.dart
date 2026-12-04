import 'package:flutter/material.dart';
import 'package:travla_customer_app/app/theme/app_colors.dart';
import 'package:travla_customer_app/features/journeys/domain/journey_models.dart';
import 'package:travla_customer_app/features/journeys/domain/journey_labels.dart';

/// Date-grouped history used inside the map's My journeys overlay.
class JourneyHistoryList extends StatelessWidget {
  const JourneyHistoryList({
    super.key,
    required this.journeys,
    required this.onOpen,
  });
  final List<Journey> journeys;
  final ValueChanged<Journey> onOpen;

  @override
  Widget build(BuildContext context) {
    final entries = <({JourneyDateGroup group, Journey? journey})>[
      for (final group in groupJourneysByDate(journeys)) ...[
        (group: group, journey: null),
        for (final journey in group.journeys) (group: group, journey: journey),
      ],
    ];
    return ListView.builder(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      physics: const BouncingScrollPhysics(),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];
        final journey = entry.journey;
        if (journey != null) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _JourneyOverlayTile(
              journey: journey,
              onTap: () => onOpen(journey),
            ),
          );
        }
        return Semantics(
          header: true,
          child: Padding(
            padding: EdgeInsets.only(top: index == 0 ? 4 : 14, bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.calendar_today_outlined,
                    size: 14,
                    color: Color(0xFF6DE4B0),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    entry.group.label,
                    style: const TextStyle(
                      color: Color(0xFFB6D4C8),
                      fontSize: 12,
                      height: 1.4,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${entry.group.journeys.length}',
                  style: const TextStyle(
                    color: Color(0xFF9BB7AD),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _JourneyOverlayTile extends StatelessWidget {
  const _JourneyOverlayTile({required this.journey, required this.onTap});
  final Journey journey;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: .075),
      borderRadius: BorderRadius.circular(17),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(17),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 11, 10, 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(17),
            border: Border.all(color: Colors.white.withValues(alpha: .1)),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: AppColors.orange.withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: const Icon(
                  Icons.near_me_rounded,
                  color: AppColors.orange,
                  size: 21,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      journey.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 9,
                      runSpacing: 4,
                      children: [
                        _miniStat(
                          Icons.straighten_rounded,
                          '${journey.distanceKm.toStringAsFixed(1)} km',
                        ),
                        _miniStat(Icons.timer_outlined, journey.durationLabel),
                        if (journeyDate(journey) case final date?)
                          _miniStat(
                            Icons.schedule_rounded,
                            '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}',
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              const Icon(
                Icons.arrow_forward_ios_rounded,
                color: Color(0xFF6DE4B0),
                size: 15,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _miniStat(IconData icon, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: const Color(0xFF8EAAA0)),
        const SizedBox(width: 4),
        Text(
          text,
          style: const TextStyle(
            color: Color(0xFFC6D7D0),
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}
