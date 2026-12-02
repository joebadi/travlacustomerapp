import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:travla_customer_app/app/theme/app_colors.dart';
import 'package:travla_customer_app/core/network/api_failure.dart';
import 'package:travla_customer_app/features/journeys/data/journey_repository.dart';
import 'package:travla_customer_app/features/journeys/domain/journey_models.dart';
import 'package:travla_customer_app/features/journeys/presentation/road_tag_sheet.dart';

class MyRoadReportsScreen extends ConsumerStatefulWidget {
  const MyRoadReportsScreen({super.key});
  @override
  ConsumerState<MyRoadReportsScreen> createState() =>
      _MyRoadReportsScreenState();
}

class _MyRoadReportsScreenState extends ConsumerState<MyRoadReportsScreen> {
  final _search = TextEditingController();
  String _status = 'ALL';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      ref.invalidate(myRoadReportsProvider);
      await ref.read(myRoadReportsProvider.future);
    } catch (_) {
      // The provider's error state offers a retry.
    }
  }

  void _resetFilters() => setState(() {
    _search.clear();
    _status = 'ALL';
  });

  Future<void> _deleteReport(MyRoadReport report) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete “${report.typeLabel}”?'),
        content: const Text(
          'It will be removed from your trip and from the map for everyone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(journeyRepositoryProvider).deleteRoadReport(report.id);
      if (!mounted) return;
      ref.invalidate(myRoadReportsProvider);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Pin deleted.')));
    } on ApiFailure catch (failure) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text(failure.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final reports = ref.watch(myRoadReportsProvider);
    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(
        title: const Text('My road reports'),
        actions: [
          IconButton(
            tooltip: 'Refresh reports',
            onPressed: reports.isLoading ? null : _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: reports.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => _ReportState(
            icon: Icons.cloud_off_rounded,
            title: 'Couldn’t load your reports',
            message: error is ApiFailure
                ? error.message
                : 'Check your connection and try again.',
            action: 'Try again',
            onAction: _refresh,
          ),
          data: _buildReports,
        ),
      ),
    );
  }

  Widget _buildReports(List<MyRoadReport> reports) {
    final query = _search.text.trim().toLowerCase();
    final visible = reports
        .where(
          (r) =>
              (_status == 'ALL' || r.status.toUpperCase() == _status) &&
              (query.isEmpty ||
                  '${r.typeLabel} ${r.description ?? ''} ${r.verificationLabel ?? ''}'
                      .toLowerCase()
                      .contains(query)),
        )
        .toList();
    final order = {for (var i = 0; i < reports.length; i++) reports[i].id: i};
    visible.sort((a, b) {
      final first = DateTime.tryParse(a.createdAt ?? '');
      final second = DateTime.tryParse(b.createdAt ?? '');
      if (first != null && second != null) return second.compareTo(first);
      if (first != null) return -1;
      if (second != null) return 1;
      return order[a.id]!.compareTo(order[b.id]!);
    });
    return RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            sliver: SliverToBoxAdapter(
              child: _ContributionSummary(reports: reports),
            ),
          ),
          if (reports.isNotEmpty) ...[
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
              sliver: SliverToBoxAdapter(
                child: TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Search your reports',
                    prefixIcon: const Icon(
                      Icons.search_rounded,
                      color: AppColors.muted,
                    ),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            onPressed: () => setState(_search.clear),
                            icon: const Icon(Icons.close_rounded),
                          ),
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                child: Row(
                  children: [
                    for (final status in [
                      'ALL',
                      'ACTIVE',
                      'EXPIRED',
                      'REMOVED',
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(
                            '${status == 'ALL' ? 'All' : _statusLabel(status)} ${status == 'ALL' ? reports.length : reports.where((r) => r.status.toUpperCase() == status).length}',
                          ),
                          selected: _status == status,
                          showCheckmark: false,
                          onSelected: (_) => setState(() => _status = status),
                          selectedColor: AppColors.forest700,
                          backgroundColor: AppColors.white,
                          labelStyle: TextStyle(
                            color: _status == status
                                ? AppColors.white
                                : AppColors.muted,
                            fontWeight: FontWeight.w700,
                          ),
                          side: BorderSide(
                            color: _status == status
                                ? AppColors.forest700
                                : AppColors.border,
                          ),
                          shape: const StadiumBorder(),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
          if (reports.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _ReportState(
                icon: Icons.add_location_alt_outlined,
                title: 'Your first report starts on the road',
                message:
                    'Spot a road condition? Drop a pin while recording or following a journey to share it here.',
                action: 'Explore journeys',
                onAction: () => context.go('/journeys'),
              ),
            )
          else if (visible.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _ReportState(
                icon: Icons.search_off_rounded,
                title: 'No matching reports',
                message: 'Try another search or choose a different status.',
                action: 'Clear filters',
                onAction: _resetFilters,
              ),
            )
          else ...[
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              sliver: SliverToBoxAdapter(
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${visible.length} ${visible.length == 1 ? 'report' : 'reports'}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                        ),
                      ),
                    ),
                    const Text(
                      'Newest first',
                      style: TextStyle(fontSize: 12, color: AppColors.muted),
                    ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
              sliver: SliverList.builder(
                itemCount: visible.length,
                itemBuilder: (_, i) => Padding(
                  key: ValueKey(visible[i].id),
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _ReportCard(
                    report: visible[i],
                    onDelete: visible[i].status.toUpperCase() == 'REMOVED'
                        ? null
                        : () => _deleteReport(visible[i]),
                  ),
                ),
                findChildIndexCallback: (key) {
                  final index = visible.indexWhere(
                    (r) => ValueKey(r.id) == key,
                  );
                  return index < 0 ? null : index;
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ContributionSummary extends StatelessWidget {
  const _ContributionSummary({required this.reports});
  final List<MyRoadReport> reports;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [AppColors.forest800, AppColors.forest950],
      ),
      borderRadius: BorderRadius.circular(24),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Icon(Icons.route_rounded, color: AppColors.forest100, size: 20),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'YOUR CONTRIBUTIONS',
                style: TextStyle(
                  color: AppColors.forest100,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.3,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const Text(
          'Better roads.\nShared awareness.',
          style: TextStyle(
            color: AppColors.white,
            fontSize: 26,
            height: 1.15,
            letterSpacing: -.7,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          'Track your reports and see what the community is saying.',
          style: TextStyle(
            color: AppColors.forest100,
            height: 1.5,
            fontSize: 13,
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 20),
          child: Divider(color: Color(0xFF386052), height: 1),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _stat('${reports.length}', 'Reports'),
            _stat(
              '${reports.where((r) => r.status.toUpperCase() == 'ACTIVE').length}',
              'Active',
            ),
            _stat(
              '${reports.fold<int>(0, (n, r) => n + r.confirmations)}',
              'Confirmations',
            ),
          ],
        ),
      ],
    ),
  );
  Widget _stat(String value, String label) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: const TextStyle(
            color: AppColors.white,
            fontSize: 25,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          style: const TextStyle(color: AppColors.forest100, fontSize: 11),
        ),
      ],
    ),
  );
}

class _ReportCard extends StatefulWidget {
  const _ReportCard({required this.report, this.onDelete});
  final MyRoadReport report;
  final Future<void> Function()? onDelete;
  @override
  State<_ReportCard> createState() => _ReportCardState();
}

class _ReportCardState extends State<_ReportCard> {
  bool _expanded = false;
  bool _deleting = false;

  Future<void> _delete() async {
    if (_deleting || widget.onDelete == null) return;
    setState(() => _deleting = true);
    try {
      await widget.onDelete!();
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.report;
    final tone = _statusColor(r.status);
    final motion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);
    return Material(
      color: AppColors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: AppColors.orangeSoft,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Icon(
                        Icons.location_on_outlined,
                        color: AppColors.orangeDark,
                        size: 23,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            r.typeLabel,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 16,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _reportDate(r.createdAt),
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (widget.onDelete != null)
                      IconButton(
                        tooltip: 'Delete pin',
                        onPressed: _deleting ? null : _delete,
                        icon: _deleting
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(
                                Icons.delete_outline_rounded,
                                color: AppColors.muted,
                                size: 20,
                              ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _badge(
                      _statusLabel(r.status),
                      Icons.circle,
                      tone,
                      smallIcon: true,
                    ),
                    if (r.verificationLabel?.trim().isNotEmpty == true)
                      _badge(
                        r.verificationLabel!,
                        Icons.verified_outlined,
                        AppColors.forest700,
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  r.description?.trim().isNotEmpty == true
                      ? r.description!
                      : 'Road condition reported along your route.',
                  maxLines: _expanded ? null : 2,
                  overflow: _expanded ? null : TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.muted,
                    height: 1.5,
                    fontSize: 13,
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: Divider(height: 1, color: AppColors.border),
                ),
                Wrap(
                  spacing: 16,
                  runSpacing: 10,
                  children: [
                    _feedback(
                      Icons.thumb_up_outlined,
                      '${r.confirmations} confirmed',
                      AppColors.forest700,
                    ),
                    _feedback(
                      Icons.flag_outlined,
                      '${r.disputes} disputed',
                      AppColors.muted,
                    ),
                    if (r.media.isNotEmpty)
                      _feedback(
                        Icons.attach_file_rounded,
                        '${r.media.length} attached',
                        AppColors.muted,
                      ),
                  ],
                ),
              ],
            ),
          ),
          AnimatedSize(
            duration: motion,
            curve: Curves.easeInOutCubic,
            alignment: Alignment.topCenter,
            child: _expanded
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(18, 18, 18, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: tone.withValues(alpha: .06),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            _statusExplanation(r.status),
                            style: const TextStyle(
                              color: AppColors.muted,
                              height: 1.5,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        if (r.media.isNotEmpty) ...[
                          const SizedBox(height: 18),
                          const Text(
                            'Attached evidence',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                          const SizedBox(height: 10),
                          RoadReportMediaStrip(media: r.media),
                        ],
                      ],
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
          Semantics(
            expanded: _expanded,
            button: true,
            child: InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _expanded ? 'Hide details' : 'View details',
                        style: const TextStyle(
                          color: AppColors.forest700,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    AnimatedRotation(
                      turns: _expanded ? .5 : 0,
                      duration: motion,
                      child: const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        color: AppColors.forest700,
                        size: 22,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _badge(
    String label,
    IconData icon,
    Color color, {
    bool smallIcon = false,
  }) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .07),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: smallIcon ? 6 : 14, color: color),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ),
      ],
    ),
  );
  Widget _feedback(IconData icon, String label, Color color) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 15, color: color),
      const SizedBox(width: 5),
      Text(
        label,
        style: TextStyle(
          fontSize: 11,
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    ],
  );
}

class _ReportState extends StatelessWidget {
  const _ReportState({
    required this.icon,
    required this.title,
    required this.message,
    required this.action,
    required this.onAction,
  });
  final IconData icon;
  final String title;
  final String message;
  final String action;
  final VoidCallback onAction;
  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: const BoxDecoration(
              color: AppColors.forest50,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 32, color: AppColors.forest700),
          ),
          const SizedBox(height: 20),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 20,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 13,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 20),
          FilledButton(onPressed: onAction, child: Text(action)),
        ],
      ),
    ),
  );
}

String _statusLabel(String status) => switch (status.toUpperCase()) {
  'ACTIVE' => 'Active',
  'EXPIRED' => 'Expired',
  'REMOVED' => 'Removed',
  _ =>
    status.isEmpty
        ? 'Unknown'
        : '${status[0].toUpperCase()}${status.substring(1).toLowerCase().replaceAll('_', ' ')}',
};
Color _statusColor(String status) => switch (status.toUpperCase()) {
  'ACTIVE' => AppColors.forest700,
  'REMOVED' => AppColors.danger,
  _ => AppColors.muted,
};
String _statusExplanation(String status) => switch (status.toUpperCase()) {
  'ACTIVE' =>
    'This report is active. Community confirmations and disputes help others assess the road condition.',
  'EXPIRED' =>
    'This report has expired and may no longer reflect current road conditions.',
  'REMOVED' =>
    'This report has been removed. It remains here as part of your contribution history.',
  _ => 'Community feedback helps keep road reports useful and up to date.',
};
String _reportDate(String? raw) {
  final date = DateTime.tryParse(raw ?? '')?.toLocal();
  if (date == null) return 'Date unavailable';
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
