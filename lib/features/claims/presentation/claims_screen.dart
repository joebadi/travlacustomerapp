import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:travla_customer_app/app/theme/app_colors.dart';
import 'package:travla_customer_app/core/network/api_failure.dart';
import 'package:travla_customer_app/features/claims/data/claim_repository.dart';
import 'package:travla_customer_app/features/claims/domain/claim_models.dart';
import 'package:travla_customer_app/features/claims/presentation/claim_widgets.dart';
import 'package:travla_customer_app/shared/widgets/travla_app_bar.dart';

class ClaimsScreen extends ConsumerWidget {
  const ClaimsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final claims = ref.watch(claimsListProvider);

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: const TravlaAppBar(),
      floatingActionButton: claims.maybeWhen(
        data: (_) => FloatingActionButton.extended(
          backgroundColor: AppColors.orange,
          onPressed: () => context.push('/more/claims/new'),
          icon: const Icon(Icons.add_rounded),
          label: const Text('File a claim'),
        ),
        orElse: () => null,
      ),
      body: RefreshIndicator(
        color: AppColors.forest700,
        onRefresh: () async {
          ref.invalidate(claimsListProvider);
          await ref
              .read(claimsListProvider.future)
              .catchError((_) => <InsuranceClaim>[]);
        },
        child: claims.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => error is ClaimsUnavailable
              ? const ClaimsComingSoon()
              : ClaimErrorState(
                  message: error is ApiFailure
                      ? error.message
                      : 'Your claims could not be loaded.',
                  onRetry: () => ref.invalidate(claimsListProvider),
                ),
          data: (list) =>
              list.isEmpty ? const _EmptyClaims() : _ClaimGroups(claims: list),
        ),
      ),
    );
  }
}

/// Claims grouped by what they need: the claimant's action first (drafts are
/// easy to lose otherwise), then those with the insurer, then finished ones.
class _ClaimGroups extends StatelessWidget {
  const _ClaimGroups({required this.claims});

  final List<InsuranceClaim> claims;

  @override
  Widget build(BuildContext context) {
    final action = claims.where((c) => c.needsAction).toList();
    final closed = claims.where((c) => c.isClosed).toList();
    final active = claims.where((c) => !c.needsAction && !c.isClosed).toList();

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        Text('Your claims', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 4),
        const Text(
          'Pick up a claim where you left off, follow it with the insurer, or file a new one.',
          style: TextStyle(color: AppColors.muted, fontSize: 12.5, height: 1.4),
        ),
        for (final (title, group) in [
          ('Needs your action', action),
          ('In progress', active),
          ('Past claims', closed),
        ])
          if (group.isNotEmpty) ...[
            const SizedBox(height: 20),
            _GroupTitle(title: title, count: group.length),
            for (final claim in group) ClaimCard(claim: claim),
          ],
      ],
    );
  }
}

class _GroupTitle extends StatelessWidget {
  const _GroupTitle({required this.title, required this.count});

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 0, 2, 10),
      child: Text(
        '${title.toUpperCase()}  ·  $count',
        style: const TextStyle(
          color: AppColors.muted,
          fontSize: 10.5,
          fontWeight: FontWeight.w900,
          letterSpacing: 1.1,
        ),
      ),
    );
  }
}

class _EmptyClaims extends StatelessWidget {
  const _EmptyClaims();

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(24, 60, 24, 24),
      children: [
        Container(
          width: 74,
          height: 74,
          decoration: const BoxDecoration(
            color: AppColors.forest100,
            shape: BoxShape.circle,
          ),
          child: const Icon(
            Icons.shield_outlined,
            size: 34,
            color: AppColors.forest700,
          ),
        ).centered(),
        const SizedBox(height: 18),
        Text(
          'No claims yet',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        const Text(
          'If your insured vehicle is in an incident, file a claim here and track '
          'it from notice to settlement.',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.muted, height: 1.5),
        ),
        const SizedBox(height: 22),
        FilledButton.icon(
          onPressed: () => context.push('/more/claims/new'),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
            backgroundColor: AppColors.orange,
          ),
          icon: const Icon(Icons.add_rounded),
          label: const Text('File a claim'),
        ),
      ],
    );
  }
}

extension on Widget {
  Widget centered() => Align(alignment: Alignment.center, child: this);
}
