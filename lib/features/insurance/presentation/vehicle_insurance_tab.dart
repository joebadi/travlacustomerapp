import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pdfx/pdfx.dart';
import 'package:travla_customer_app/app/theme/app_colors.dart';
import 'package:travla_customer_app/core/network/api_failure.dart';
import 'package:travla_customer_app/features/claims/data/claim_repository.dart';
import 'package:travla_customer_app/features/claims/domain/claim_models.dart';
import 'package:travla_customer_app/features/claims/presentation/claim_widgets.dart';
import 'package:travla_customer_app/features/claims/presentation/vehicle_claims_section.dart';
import 'package:travla_customer_app/features/insurance/data/insurance_repository.dart';
import 'package:travla_customer_app/features/insurance/domain/insurance_models.dart';
import 'package:travla_customer_app/features/insurance/presentation/insurance_widgets.dart';
import 'package:travla_customer_app/features/vehicles/presentation/document_viewer_screen.dart';
import 'package:travla_customer_app/features/vehicles/data/document_file_repository.dart';

/// Minimal insurance workspace for one vehicle.
///
/// Cover status and certificate storage are intentionally separate: an
/// external check can confirm a policy while its certificate is still absent.
/// Every certificate action is therefore attached to its own policy.
class VehicleInsuranceTab extends ConsumerStatefulWidget {
  const VehicleInsuranceTab({super.key, required this.vehicleId});

  final String vehicleId;

  @override
  ConsumerState<VehicleInsuranceTab> createState() =>
      _VehicleInsuranceTabState();
}

class _VehicleInsuranceTabState extends ConsumerState<VehicleInsuranceTab> {
  String? _removingPolicyId;
  bool _expiredExpanded = true;

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _openDocument(InsurancePolicy policy) {
    final value = policy.documentUrl?.trim();
    if (value == null || value.isEmpty) return;
    final uri = Uri.tryParse(value);
    if (uri == null) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DocumentViewerScreen(
          url: value,
          mimeType: policy.documentMime,
          title: 'Insurance certificate',
          refreshSource: () async {
            final insurance = await ref
                .read(insuranceRepositoryProvider)
                .forVehicle(widget.vehicleId);
            final updated = insurance.policies
                .where((item) => item.id == policy.id)
                .firstOrNull;
            final url = updated?.documentUrl;
            if (url == null || url.trim().isEmpty) return null;
            return DocumentFileSource(
              url: url,
              mimeType: updated?.documentMime,
            );
          },
        ),
      ),
    );
  }

  void _openPolicy(InsurancePolicy policy) {
    context.push(
      '/more/insurance/${widget.vehicleId}/edit/${policy.id}',
      extra: policy,
    );
  }

  Future<bool> _removePolicy(InsurancePolicy policy) async {
    if (_removingPolicyId != null) return false;
    final verified = policy.isVerified;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(verified ? 'Remove from Travla?' : 'Delete this policy?'),
        content: Text(
          verified
              ? 'This removes the saved copy and any uploaded certificate. '
                    'If a future insurance check still reports this policy, '
                    'it may appear in Travla again.'
              : 'This permanently removes the policy and its uploaded '
                    'certificate from Travla.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep policy'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            child: Text(verified ? 'Remove' : 'Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return false;

    setState(() => _removingPolicyId = policy.id);
    try {
      await ref.read(insuranceRepositoryProvider).deletePolicy(policy.id);
      ref.invalidate(vehicleInsuranceProvider(widget.vehicleId));
      ref.invalidate(expiringPoliciesProvider);
      _snack(verified ? 'Policy removed from Travla.' : 'Policy deleted.');
    } on ApiFailure catch (failure) {
      _snack(failure.message);
    } finally {
      if (mounted) setState(() => _removingPolicyId = null);
    }
    // The list rebuilds without the deleted card, so keep the Dismissible in
    // place rather than letting it run its own removal animation.
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final insurance = ref.watch(vehicleInsuranceProvider(widget.vehicleId));

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      child: insurance.when(
        loading: () => const SizedBox(
          height: 260,
          child: Center(child: CircularProgressIndicator()),
        ),
        error: (error, _) => InsuranceErrorState(
          message: error is ApiFailure
              ? error.message
              : 'Insurance could not be loaded.',
          onRetry: () =>
              ref.invalidate(vehicleInsuranceProvider(widget.vehicleId)),
        ),
        data: _content,
      ),
    );
  }

  Widget _content(VehicleInsurance data) {
    final active =
        data.policies
            .where(
              (policy) =>
                  policy.isPending ||
                  (policy.status == 'ACTIVE' && !policy.isExpired),
            )
            .toList(growable: false)
          ..sort(_activeSort);
    final activeIds = active.map((policy) => policy.id).toSet();
    final expired =
        data.policies
            .where((policy) => !activeIds.contains(policy.id))
            .toList(growable: false)
          ..sort(_expiredSort);

    // Any live (non-pending) cover means an expired policy can no longer be
    // renewed — the user already has current insurance in force.
    final hasActiveCover = active.any((policy) => !policy.isPending);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _ActivePoliciesHeader(
          count: active.length,
          onAdd: () => context.push('/more/insurance/${widget.vehicleId}/add'),
          onBuy: () => context.push('/more/insurance/${widget.vehicleId}/buy'),
        ),
        const SizedBox(height: 12),
        if (active.isEmpty)
          _EmptyActivePolicies(
            verification: data.verification,
            onBuy: () =>
                context.push('/more/insurance/${widget.vehicleId}/buy'),
            onAdd: () =>
                context.push('/more/insurance/${widget.vehicleId}/add'),
          )
        else
          for (var i = 0; i < active.length; i++) ...[
            if (i > 0) const SizedBox(height: 14),
            _policyCard(active[i], allowRenew: true),
          ],
        const SizedBox(height: 30),
        VehicleClaimsSection(vehicleId: widget.vehicleId),
        const SizedBox(height: 30),
        _ExpiredHeader(
          count: expired.length,
          expanded: _expiredExpanded,
          onToggle: expired.isEmpty
              ? null
              : () => setState(() => _expiredExpanded = !_expiredExpanded),
        ),
        if (expired.isNotEmpty && _expiredExpanded) ...[
          const SizedBox(height: 12),
          for (var i = 0; i < expired.length; i++) ...[
            if (i > 0) const SizedBox(height: 14),
            _policyCard(expired[i], allowRenew: !hasActiveCover),
          ],
        ] else if (expired.isEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
            decoration: BoxDecoration(
              color: AppColors.white,
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: AppColors.border),
            ),
            child: const Text(
              'No expired policies.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.muted, fontSize: 12),
            ),
          ),
        ],
      ],
    );
  }

  Widget _policyCard(InsurancePolicy policy, {required bool allowRenew}) {
    // This policy's claims, from the list the claims section already loads.
    final claims = (ref.watch(claimsListProvider).asData?.value ?? const [])
        .where((c) => c.policyIds.contains(policy.id))
        .toList(growable: false);
    final card = _PolicyCard(
      policy: policy,
      claims: claims,
      onViewDocument: () => _openDocument(policy),
      onCertificate: () => _openPolicy(policy),
      onEdit: policy.isVerified ? null : () => _openPolicy(policy),
      onRenew: (allowRenew && policy.canRenew)
          ? () => context.push(
              '/more/insurance/${widget.vehicleId}/renew/${policy.id}',
            )
          : null,
    );

    // Swipe left to reveal / confirm removal (replaces the inline Remove link).
    return Dismissible(
      key: ValueKey('policy-${policy.id}'),
      direction: DismissDirection.endToStart,
      background: _SwipeRemoveBackground(
        label: policy.isVerified ? 'Remove' : 'Delete',
      ),
      confirmDismiss: (_) => _removePolicy(policy),
      child: card,
    );
  }

  static int _activeSort(InsurancePolicy a, InsurancePolicy b) {
    if (a.isPending != b.isPending) return a.isPending ? 1 : -1;
    return _date(a.endDate).compareTo(_date(b.endDate));
  }

  static int _expiredSort(InsurancePolicy a, InsurancePolicy b) =>
      _date(b.endDate).compareTo(_date(a.endDate));

  static DateTime _date(String? value) =>
      DateTime.tryParse(value ?? '') ?? DateTime(1900);
}

/// Clear, single-tap policy actions that also fit compact screens.
class _ActivePoliciesHeader extends StatelessWidget {
  const _ActivePoliciesHeader({
    required this.count,
    required this.onAdd,
    required this.onBuy,
  });
  final int count;
  final VoidCallback onAdd;
  final VoidCallback onBuy;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          const Expanded(
            child: Text(
              'Active Policies',
              style: TextStyle(
                color: AppColors.ink,
                fontSize: 18,
                fontWeight: FontWeight.w800,
                letterSpacing: -.4,
              ),
            ),
          ),
          _CountBadge(count: count),
        ],
      ),
      const SizedBox(height: 5),
      const Text(
        'Your current insurance cover',
        style: TextStyle(color: AppColors.muted, fontSize: 12),
      ),
      const SizedBox(height: 16),
      Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.note_add_outlined, size: 18),
              label: const Text('Add existing', textAlign: TextAlign.center),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(44),
                foregroundColor: AppColors.forest700,
                backgroundColor: AppColors.white,
                side: const BorderSide(color: AppColors.border),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                textStyle: const TextStyle(
                  fontFamily: 'Roboto',
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton.icon(
              onPressed: onBuy,
              icon: const Icon(Icons.add_shopping_cart_rounded, size: 18),
              label: const Text('Buy policy', textAlign: TextAlign.center),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(44),
                backgroundColor: AppColors.forest700,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                textStyle: const TextStyle(
                  fontFamily: 'Roboto',
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    ],
  );
}

class _ExpiredHeader extends StatelessWidget {
  const _ExpiredHeader({
    required this.count,
    required this.expanded,
    required this.onToggle,
  });

  final int count;
  final bool expanded;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onToggle,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            const Flexible(
              child: Text(
                'Expired Policies',
                style: TextStyle(
                  color: AppColors.ink,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.4,
                ),
              ),
            ),
            const SizedBox(width: 8),
            _CountBadge(count: count),
            const Spacer(),
            if (count > 0)
              AnimatedRotation(
                turns: expanded ? .5 : 0,
                duration: const Duration(milliseconds: 220),
                child: const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: AppColors.muted,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFFE9EEEC),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        '$count',
        style: const TextStyle(
          color: AppColors.muted,
          fontSize: 10,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _SwipeRemoveBackground extends StatelessWidget {
  const _SwipeRemoveBackground({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.symmetric(horizontal: 22),
      decoration: BoxDecoration(
        color: AppColors.danger,
        borderRadius: BorderRadius.circular(17),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.delete_outline_rounded, color: Colors.white),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _PolicyCard extends StatelessWidget {
  const _PolicyCard({
    required this.policy,
    required this.onViewDocument,
    required this.onCertificate,
    required this.onEdit,
    required this.onRenew,
    this.claims = const [],
  });

  final InsurancePolicy policy;
  final List<InsuranceClaim> claims;
  final VoidCallback onViewDocument;
  final VoidCallback onCertificate;
  final VoidCallback? onEdit;
  final VoidCallback? onRenew;

  @override
  Widget build(BuildContext context) {
    final statusColor = _statusColor(policy);
    final insurer = _insurerLabel(policy);
    final money = <String>[
      if (_hasAmount(policy.premiumNaira)) '₦${policy.premiumNaira}',
    ];

    final hasDocument =
        policy.hasDocument && policy.documentUrl?.isNotEmpty == true;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.border),
        boxShadow: [
          BoxShadow(
            color: AppColors.ink.withValues(alpha: .025),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  policy.coverageLabel ?? 'Insurance policy',
                  style: const TextStyle(
                    color: AppColors.ink,
                    fontSize: 16,
                    height: 1.3,
                    letterSpacing: -.3,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 108),
                child: _OpaqueBadge(
                  label: policy.isPending
                      ? 'Being arranged'
                      : policy.statusLabel,
                  color: statusColor,
                ),
              ),
            ],
          ),
          if (!policy.isPending && policy.isVerified) ...[
            const SizedBox(height: 7),
            const Row(
              children: [
                Icon(
                  Icons.verified_outlined,
                  size: 14,
                  color: AppColors.forest700,
                ),
                SizedBox(width: 5),
                Expanded(
                  child: Text(
                    'Verified record',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppColors.forest700,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _CertificateThumbnail(
                policy: policy,
                onView: onViewDocument,
                onCertificate: onCertificate,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (policy.isPending)
                      const Text(
                        'Your cover is being arranged. The policy details and certificate will appear once issued.',
                        style: TextStyle(
                          color: AppColors.muted,
                          fontSize: 12,
                          height: 1.5,
                        ),
                      )
                    else ...[
                      _FactRow(label: 'Insurer', value: insurer),
                      const SizedBox(height: 12),
                      _FactRow(
                        label: 'Policy number',
                        value: policy.policyNumber ?? 'Not provided',
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (!policy.isPending) ...[
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              decoration: BoxDecoration(
                color: AppColors.canvas,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.date_range_outlined,
                    color: AppColors.muted,
                    size: 18,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Cover period',
                          style: TextStyle(
                            color: AppColors.muted,
                            fontSize: 10.5,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _period(policy),
                          style: const TextStyle(
                            color: AppColors.ink,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (money.isNotEmpty || _hasAmount(policy.excessNaira)) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 18,
                runSpacing: 10,
                children: [
                  if (money.isNotEmpty)
                    _FactRow(label: 'Premium', value: money.first),
                  if (_hasAmount(policy.excessNaira))
                    _FactRow(label: 'Excess', value: '₦${policy.excessNaira}'),
                ],
              ),
            ],
            if (claims.isNotEmpty) ...[
              const SizedBox(height: 12),
              _ClaimsChip(claims: claims),
            ],
          ],
          if (!policy.isPending || onRenew != null || onEdit != null) ...[
            const Padding(
              padding: EdgeInsets.only(top: 14, bottom: 4),
              child: Divider(height: 1, color: AppColors.border),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (hasDocument)
                  _CompactAction(
                    label: 'View certificate',
                    icon: Icons.description_outlined,
                    color: AppColors.forest700,
                    onPressed: onViewDocument,
                  ),
                if (!policy.isPending)
                  _CompactAction(
                    label: hasDocument ? 'Replace' : 'Upload certificate',
                    icon: hasDocument
                        ? Icons.upload_file_outlined
                        : Icons.file_upload_outlined,
                    color: AppColors.muted,
                    onPressed: onCertificate,
                  ),
                if (onRenew != null)
                  _CompactAction(
                    label: 'Renew',
                    icon: Icons.autorenew_rounded,
                    color: AppColors.orangeDark,
                    onPressed: onRenew,
                  ),
                if (onEdit != null)
                  _CompactAction(
                    label: 'Edit',
                    icon: Icons.edit_outlined,
                    color: AppColors.muted,
                    onPressed: onEdit,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  static Color _statusColor(InsurancePolicy policy) {
    if (policy.isPending) return AppColors.orangeDark;
    if (policy.isExpired || policy.status == 'CANCELLED') {
      return AppColors.danger;
    }
    if ((policy.daysToExpiry ?? 999) <= 30) return AppColors.orangeDark;
    return AppColors.forest700;
  }

  static String _insurerLabel(InsurancePolicy policy) {
    final provider = policy.provider?.trim() ?? '';
    if (provider.isEmpty || provider == 'Verified via NIID') return '—';
    return policy.insurerLikely ? '$provider (likely)' : provider;
  }

  static bool _hasAmount(String value) =>
      (double.tryParse(value.replaceAll(',', '').trim()) ?? 0) > 0;

  static String _period(InsurancePolicy policy) {
    final start = _formatDate(policy.startDate);
    final end = _formatDate(policy.endDate);
    return '${start ?? '—'} – ${end ?? '—'}';
  }
}

/// How many claims are filed under a policy; opens the claim (or, for
/// several, the claims page). Orange while any is still open.
class _ClaimsChip extends StatelessWidget {
  const _ClaimsChip({required this.claims});

  final List<InsuranceClaim> claims;

  @override
  Widget build(BuildContext context) {
    final open = claims.any((c) => !c.isClosed);
    final color = open ? AppColors.orangeDark : AppColors.muted;
    return InkWell(
      onTap: () => context.push(
        claims.length == 1
            ? '/more/claims/${claims.single.id}'
            : '/more/claims',
      ),
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: open ? AppColors.orangeSoft : AppColors.canvas,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.gavel_rounded, size: 13, color: color),
            const SizedBox(width: 5),
            Text(
              claimCountLabel(claims)!,
              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: FontWeight.w800,
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 15, color: color),
          ],
        ),
      ),
    );
  }
}

const double _thumbW = 84;
const double _thumbH = 106;

class _CertificateThumbnail extends StatelessWidget {
  const _CertificateThumbnail({
    required this.policy,
    required this.onView,
    required this.onCertificate,
  });

  final InsurancePolicy policy;
  final VoidCallback onView;
  final VoidCallback onCertificate;

  @override
  Widget build(BuildContext context) {
    final hasDocument =
        policy.hasDocument && policy.documentUrl?.isNotEmpty == true;

    // The certificate action is overlaid ON the thumbnail (no caption below),
    // so it never leaves whitespace beside the policy facts. Square edges.
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: _thumbW,
        height: _thumbH,
        child: Material(
          color: hasDocument ? AppColors.ink : AppColors.forest50,
          clipBehavior: Clip.antiAlias,
          child: policy.isPending
              ? const _CertPreview(url: null, mime: null)
              : hasDocument
              ? Stack(
                  fit: StackFit.expand,
                  children: [
                    // Tap the preview to view the full certificate.
                    Semantics(
                      button: true,
                      label: 'View insurance certificate',
                      child: InkWell(
                        onTap: onView,
                        child: _CertPreview(
                          url: policy.documentUrl,
                          mime: policy.documentMime,
                        ),
                      ),
                    ),
                    // Explicit viewing action; replacement lives in the card footer.
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: _OverlayAction(
                        icon: Icons.open_in_full_rounded,
                        label: 'View',
                        onTap: onView,
                      ),
                    ),
                  ],
                )
              // No certificate yet — the whole tile is the upload action.
              : InkWell(
                  onTap: onCertificate,
                  child: const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.file_upload_outlined,
                          color: AppColors.forest700,
                          size: 26,
                        ),
                        SizedBox(height: 6),
                        Text(
                          'Upload\nCertificate',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: AppColors.forest700,
                            fontSize: 10.5,
                            height: 1.15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

/// A slim translucent action bar overlaid on the bottom of a thumbnail.
class _OverlayAction extends StatelessWidget {
  const _OverlayAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 5),
        color: Colors.white.withValues(alpha: .92),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 12, color: AppColors.forest700),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                style: const TextStyle(
                  color: AppColors.forest700,
                  fontSize: 9.5,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Renders an actual preview of the stored certificate: an image straight from
/// the signed URL, or a PDF's first page rendered to a bitmap (pdfx). Falls back
/// to a neutral icon while loading or if it can't be rendered.
class _CertPreview extends ConsumerStatefulWidget {
  const _CertPreview({required this.url, required this.mime});

  final String? url;
  final String? mime;

  @override
  ConsumerState<_CertPreview> createState() => _CertPreviewState();
}

class _CertPreviewState extends ConsumerState<_CertPreview> {
  static final Map<String, Uint8List> _pdfCache = {};
  Uint8List? _preview;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    if (widget.url != null) _load();
  }

  @override
  void didUpdateWidget(covariant _CertPreview old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url || old.mime != widget.mime) {
      _generation++;
      _preview = null;
      if (widget.url != null) _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final url = widget.url!;
    final cached = _pdfCache[url];
    if (cached != null) {
      setState(() => _preview = cached);
      return;
    }
    try {
      final file = await ref
          .read(documentFileRepositoryProvider)
          .load(DocumentFileSource(url: url, mimeType: widget.mime));
      Uint8List? preview;
      if (file.kind == DocumentFileKind.image) {
        preview = file.bytes;
      } else if (file.kind == DocumentFileKind.pdf) {
        final document = await PdfDocument.openData(file.bytes);
        try {
          final page = await document.getPage(1);
          try {
            final image = await page.render(
              width: page.width * 2,
              height: page.height * 2,
              format: PdfPageImageFormat.png,
            );
            preview = image?.bytes;
          } finally {
            await page.close();
          }
        } finally {
          await document.close();
        }
        if (preview != null) _pdfCache[url] = preview;
      }
      if (mounted && generation == _generation) {
        setState(() => _preview = preview);
      }
    } catch (_) {
      // Keep the fallback while the full viewer offers retry/link refresh.
    }
  }

  @override
  Widget build(BuildContext context) => _preview == null
      ? const _PreviewFallback()
      : Image.memory(
          _preview!,
          fit: BoxFit.cover,
          width: _thumbW,
          errorBuilder: (_, _, _) => const _PreviewFallback(),
        );
}

class _PreviewFallback extends StatelessWidget {
  const _PreviewFallback();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFF6F8F7), Color(0xFFE7EEEA)],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.description_outlined,
          color: AppColors.forest700,
          size: 26,
        ),
      ),
    );
  }
}

/// Compact stacked facts avoid long insurer names colliding with their labels.
class _FactRow extends StatelessWidget {
  const _FactRow({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: const TextStyle(color: AppColors.muted, fontSize: 10.5),
      ),
      const SizedBox(height: 4),
      Text(
        value,
        style: const TextStyle(
          color: AppColors.ink,
          fontSize: 12.5,
          height: 1.4,
          fontWeight: FontWeight.w600,
        ),
      ),
    ],
  );
}

class _OpaqueBadge extends StatelessWidget {
  const _OpaqueBadge({required this.label, required this.color});
  final String label;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .08),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      label,
      style: TextStyle(
        color: color,
        fontSize: 10.5,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

class _CompactAction extends StatelessWidget {
  const _CompactAction({
    required this.label,
    required this.icon,
    required this.color,
    required this.onPressed,
  });
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: onPressed,
    icon: Icon(icon, size: 17),
    label: Text(label),
    style: TextButton.styleFrom(
      foregroundColor: color,
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      textStyle: const TextStyle(
        fontFamily: 'Roboto',
        fontSize: 12,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

class _EmptyActivePolicies extends StatelessWidget {
  const _EmptyActivePolicies({
    required this.verification,
    required this.onBuy,
    required this.onAdd,
  });

  final InsuranceVerification verification;
  final VoidCallback onBuy;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final checkedAndMissing = verification.outcome == 'NOT_FOUND';
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: checkedAndMissing
                  ? const Color(0xFFFFE9E1)
                  : const Color(0xFFE8F4EF),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Icon(
              checkedAndMissing
                  ? Icons.gpp_bad_outlined
                  : Icons.shield_outlined,
              color: checkedAndMissing
                  ? AppColors.orangeDark
                  : AppColors.forest700,
            ),
          ),
          const SizedBox(height: 11),
          Text(
            checkedAndMissing
                ? 'No active insurance was found'
                : 'No active policy saved yet',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.ink,
              fontSize: 13.5,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 5),
          const Text(
            'Buy cover through Travla or add a policy you already have.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.muted,
              fontSize: 10.5,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 15),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: onAdd,
                  child: const Text('Add existing'),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: FilledButton(
                  onPressed: onBuy,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.forest700,
                  ),
                  child: const Text('Buy insurance'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String? _formatDate(String? iso) {
  if (iso == null || iso.isEmpty) return null;
  final date = DateTime.tryParse(iso)?.toLocal();
  if (date == null) return null;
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
