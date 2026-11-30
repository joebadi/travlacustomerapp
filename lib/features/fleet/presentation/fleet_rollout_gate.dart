import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:travla_customer_app/app/theme/app_colors.dart';
import 'package:travla_customer_app/core/auth/auth_controller.dart';
import 'package:travla_customer_app/core/config/app_config.dart';
import 'package:url_launcher/url_launcher.dart';

/// Staged rollout of the in-app Fleet workspace (Fleet spec §18). While an
/// admin keeps it in Beta, users without early access see [FleetOnWebScreen]
/// instead. This is a release switch, not authorisation — every Fleet action
/// is still checked server-side by membership, capability and region.
///
/// The vehicle-owner consent inbox (`/more/fleet/requests`) is deliberately
/// NOT gated: owners must always be able to answer a company's request.
class FleetRolloutGate extends ConsumerStatefulWidget {
  const FleetRolloutGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<FleetRolloutGate> createState() => _FleetRolloutGateState();
}

class _FleetRolloutGateState extends ConsumerState<FleetRolloutGate> {
  @override
  void initState() {
    super.initState();
    // Access may have just been granted in admin — re-check quietly.
    if (ref.read(authControllerProvider).user?.fleetMobileAvailable != true) {
      Future.microtask(
        () => ref.read(authControllerProvider.notifier).refreshUser(),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final available =
        ref.watch(authControllerProvider).user?.fleetMobileAvailable == true;
    return available ? widget.child : const FleetOnWebScreen();
  }
}

/// Shown while Fleet in the app is in Beta for this user.
class FleetOnWebScreen extends StatelessWidget {
  const FleetOnWebScreen({super.key});

  Future<void> _openWeb(BuildContext context) async {
    final base = Uri.tryParse(AppConfig.webBaseUrl);
    final opened =
        base != null &&
        base.hasScheme &&
        await launchUrl(
          base.resolve('/fleet'),
          mode: LaunchMode.externalApplication,
        );
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Travla web could not be opened.')),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(title: const Text('Fleet')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
          children: [
            Container(
              width: 64,
              height: 64,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.forest50,
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Icon(
                Icons.local_shipping_rounded,
                color: AppColors.forest700,
                size: 32,
              ),
            ),
            const SizedBox(height: 18),
            const Text(
              'Fleet is on the web for now',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w900,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'We are rolling Fleet out in the app gradually. Until it '
              'reaches your account, manage your company, vehicles, drivers, '
              'fuel and team from Travla on the web — same sign-in.',
              style: TextStyle(color: AppColors.muted, height: 1.5),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: () => _openWeb(context),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.forest700,
                minimumSize: const Size.fromHeight(52),
              ),
              icon: const Icon(Icons.open_in_new_rounded),
              label: const Text('Open Fleet on the web'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => context.push('/more/fleet/requests'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                foregroundColor: AppColors.ink,
              ),
              icon: const Icon(Icons.inbox_outlined),
              label: const Text('Requests to add my vehicles'),
            ),
            const SizedBox(height: 8),
            const Text(
              'Companies asking to add one of your vehicles to their fleet '
              'still appear here, so you can approve or decline them.',
              style: TextStyle(color: AppColors.muted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}
