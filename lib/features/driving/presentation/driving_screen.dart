import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:travla_customer_app/app/theme/app_colors.dart';
import 'package:travla_customer_app/core/network/api_failure.dart';
import 'package:travla_customer_app/features/driving/data/driving_repository.dart';
import 'package:travla_customer_app/features/driving/domain/driving_models.dart';

/// "Driving" — the fleets this user drives for. Accept or decline a company's
/// invitation, see the vehicles assigned to you, and buy fuel: the driver asks
/// for an amount and gets a pump code; the station accepts it, starts the pump
/// and records what was dispensed. Not behind the Fleet rollout gate: it is the driver's
/// personal view, like the owner consent inbox.
class DrivingScreen extends ConsumerStatefulWidget {
  const DrivingScreen({super.key});

  @override
  ConsumerState<DrivingScreen> createState() => _DrivingScreenState();
}

class _DrivingScreenState extends ConsumerState<DrivingScreen> {
  String? _busyId;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    // Follow a fuel purchase in progress (accepted, pumping, done).
    _poll = Timer.periodic(const Duration(seconds: 5), (_) {
      final data = ref.read(drivingOverviewProvider).value;
      final open =
          data?.assignments.any(
            (a) => a.vehicles.any((v) => v.fuelRequest?.isOpen ?? false),
          ) ??
          false;
      if (open) ref.invalidate(drivingOverviewProvider);
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _run(
    String id,
    Future<DrivingOverview> Function() action,
    String successMessage,
  ) async {
    setState(() => _busyId = id);
    try {
      await action();
      ref.invalidate(drivingOverviewProvider);
      _snack(successMessage);
    } on ApiFailure catch (failure) {
      _snack(failure.message);
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _confirmLeave(DrivingAssignment assignment) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Stop driving on the app?'),
        content: Text(
          'You will no longer see ${assignment.organisationName}\'s vehicles '
          'or receive pump codes here. The company keeps your driver record.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _run(
        assignment.id,
        () => ref.read(drivingRepositoryProvider).leave(assignment.id),
        'You left ${assignment.organisationName}.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final overview = ref.watch(drivingOverviewProvider);

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(title: const Text('Driving')),
      body: RefreshIndicator(
        color: AppColors.forest700,
        onRefresh: () async {
          ref.invalidate(drivingOverviewProvider);
          await ref.read(drivingOverviewProvider.future);
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            const _Intro(),
            const SizedBox(height: 16),
            overview.when(
              loading: () => const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (error, _) => _Message(
                title: 'Could not load your driving',
                body: error is ApiFailure
                    ? error.message
                    : 'Check your connection and try again.',
                action: TextButton(
                  onPressed: () => ref.invalidate(drivingOverviewProvider),
                  child: const Text('Try again'),
                ),
              ),
              data: (data) {
                if (data.isEmpty) {
                  return const _Message(
                    title: "You don't drive for a fleet yet",
                    body:
                        'When a company adds you as a driver with your phone '
                        'number and invites you, it appears here.',
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final invite in data.invites)
                      _InviteCard(
                        invite: invite,
                        busy: _busyId == invite.id,
                        onAccept: () => _run(
                          invite.id,
                          () => ref
                              .read(drivingRepositoryProvider)
                              .accept(invite.id),
                          'You now drive for ${invite.organisationName}.',
                        ),
                        onDecline: () => _run(
                          invite.id,
                          () => ref
                              .read(drivingRepositoryProvider)
                              .decline(invite.id),
                          'Invitation declined.',
                        ),
                      ),
                    for (final assignment in data.assignments)
                      _AssignmentCard(
                        assignment: assignment,
                        busy: _busyId == assignment.id,
                        onLeave: () => _confirmLeave(assignment),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _Intro extends StatelessWidget {
  const _Intro();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.forest50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.forest100),
      ),
      child: const Text(
        'At the pump, tap Buy fuel, choose an amount and give the pump code '
        'to the attendant. The station starts the pump and records what was '
        'dispensed; you get a receipt in your notifications.',
        style: TextStyle(color: AppColors.forest900, height: 1.4),
      ),
    );
  }
}

class _InviteCard extends StatelessWidget {
  const _InviteCard({
    required this.invite,
    required this.busy,
    required this.onAccept,
    required this.onDecline,
  });

  final DrivingInvite invite;
  final bool busy;
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.orangeSoft,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.orange.withValues(alpha: .35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${invite.organisationName} wants you as a driver',
            style: const TextStyle(
              color: AppColors.ink,
              fontWeight: FontWeight.w800,
              fontSize: 15,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Listed as ${invite.driverName}'
            '${invite.region != null ? ' · ${invite.region}' : ''}. '
            'They will not see your personal vehicles or wallet.',
            style: const TextStyle(color: AppColors.muted, height: 1.35),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: busy ? null : onDecline,
                child: const Text('Decline'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: busy ? null : onAccept,
                child: busy
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Accept'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AssignmentCard extends StatelessWidget {
  const _AssignmentCard({
    required this.assignment,
    required this.busy,
    required this.onLeave,
  });

  final DrivingAssignment assignment;
  final bool busy;
  final VoidCallback onLeave;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: AppColors.forest900,
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'DRIVING FOR',
                        style: TextStyle(
                          color: AppColors.forest100,
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.2,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        assignment.organisationName,
                        style: const TextStyle(
                          color: AppColors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: busy ? null : onLeave,
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.forest100,
                  ),
                  child: const Text('Leave'),
                ),
              ],
            ),
          ),
          if (assignment.vehicles.isEmpty)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'No vehicle is assigned to you right now.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.muted),
              ),
            )
          else
            for (final vehicle in assignment.vehicles)
              _VehicleTile(
                vehicle: vehicle,
                organisationName: assignment.organisationName,
              ),
        ],
      ),
    );
  }
}

class _VehicleTile extends StatelessWidget {
  const _VehicleTile({required this.vehicle, required this.organisationName});

  final DrivingVehicle vehicle;
  final String organisationName;

  /// Opens the journey recorder for this vehicle; the finished journey shows
  /// up in the company's trip log.
  void _recordTrip(BuildContext context) {
    final uri = Uri(
      path: '/journeys/record',
      queryParameters: {
        'title': '${vehicle.plateNumber ?? 'Fleet'} trip',
        'mode': 'DRIVING',
        'vehicle_id': vehicle.vehicleId!,
      },
    );
    context.push(uri.toString());
  }

  @override
  Widget build(BuildContext context) {
    final card = vehicle.fuelCard;
    final details = [
      vehicle.title,
      if (vehicle.year != null) '${vehicle.year}',
      if (vehicle.color != null) vehicle.color!,
    ].where((s) => s.isNotEmpty).join(' · ');

    return Container(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            vehicle.plateNumber ?? 'Vehicle',
            style: const TextStyle(
              fontFamily: 'monospace',
              fontWeight: FontWeight.w900,
              fontSize: 16,
              color: AppColors.ink,
            ),
          ),
          if (details.isNotEmpty)
            Text(details, style: const TextStyle(color: AppColors.muted)),
          const SizedBox(height: 12),
          if (card == null)
            const Text(
              'No fuel card issued for this vehicle.',
              style: TextStyle(color: AppColors.muted),
            )
          else if (card.blocked)
            Text(
              'Fuel card •••• ${card.lastFour} is blocked because the '
              "company's Fleet plan is unpaid. Ask your fleet manager.",
              style: const TextStyle(color: AppColors.danger),
            )
          else if (!card.isActive)
            Text(
              'Fuel card •••• ${card.lastFour} is suspended. Ask your fleet '
              'manager for a replacement.',
              style: const TextStyle(color: AppColors.danger),
            )
          else if (vehicle.fuelRequest != null)
            _FuelRequestPanel(request: vehicle.fuelRequest!)
          else ...[
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.orange,
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: () => showBuyFuelSheet(context, vehicle),
                icon: const Icon(Icons.local_gas_station_rounded),
                label: const Text('Buy fuel'),
              ),
            ),
            Center(
              child: TextButton(
                onPressed: () => showFuelCardSheet(context, vehicle, card),
                child: Text('Show fuel card •••• ${card.lastFour} instead'),
              ),
            ),
          ],
          if (vehicle.vehicleId != null) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _recordTrip(context),
                icon: const Icon(Icons.route_rounded),
                label: const Text('Record a trip'),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Trips you record in this vehicle are shared with '
              '$organisationName.',
              style: const TextStyle(color: AppColors.muted, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}

/// A fuel purchase in progress: the pump code until a station accepts it,
/// then what the station is doing. Only the station can start, cancel or
/// record; the driver can take the request back before it's accepted.
class _FuelRequestPanel extends ConsumerStatefulWidget {
  const _FuelRequestPanel({required this.request});

  final DrivingFuelRequest request;

  @override
  ConsumerState<_FuelRequestPanel> createState() => _FuelRequestPanelState();
}

class _FuelRequestPanelState extends ConsumerState<_FuelRequestPanel> {
  bool _busy = false;

  Future<void> _withdraw() async {
    setState(() => _busy = true);
    try {
      await ref.read(drivingRepositoryProvider).withdrawFuel(widget.request.id);
      ref.invalidate(drivingOverviewProvider);
    } on ApiFailure catch (failure) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(failure.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.request;
    final code = r.pumpCode;
    final until = r.expiresAt == null
        ? null
        : TimeOfDay.fromDateTime(r.expiresAt!).format(context);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.forest50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.forest100),
      ),
      child: Column(
        children: [
          if (code != null) ...[
            const Text(
              'Give this code to the attendant',
              style: TextStyle(
                color: AppColors.forest700,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 10),
            QrImageView(
              data: code,
              size: 150,
              backgroundColor: AppColors.white,
              semanticsLabel: 'Pump code QR',
            ),
            const SizedBox(height: 8),
            SelectableText(
              code,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 30,
                letterSpacing: 4,
                fontWeight: FontWeight.w900,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              [
                '₦${r.requestedNaira} of fuel',
                if (r.waitingForFunds) 'waiting for company funds',
                if (until != null) 'valid until $until',
              ].join(' · '),
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.muted, fontSize: 12.5),
            ),
          ] else ...[
            Icon(
              r.isDispensing
                  ? Icons.local_gas_station_rounded
                  : Icons.hourglass_top_rounded,
              color: AppColors.forest700,
              size: 30,
            ),
            const SizedBox(height: 8),
            Text(
              r.isDispensing
                  ? 'Pumping at ${r.station ?? 'the station'}'
                  : 'Accepted at ${r.station ?? 'the station'}',
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              r.isDispensing
                  ? 'The attendant will record what the pump shows. '
                        'You will get a receipt.'
                  : 'Pump preset to ₦${r.authorisedNaira}. Waiting for the '
                        'attendant to start it.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.muted, height: 1.4),
            ),
          ],
          if (r.canWithdraw) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: _busy ? null : _withdraw,
                child: Text(_busy ? 'Cancelling…' : 'Cancel request'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Choose how much fuel to buy. Funds are held from the company's fuel money
/// now; anything not dispensed is returned.
Future<void> showBuyFuelSheet(BuildContext context, DrivingVehicle vehicle) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => _BuyFuelSheet(vehicle: vehicle),
  );
}

class _BuyFuelSheet extends ConsumerStatefulWidget {
  const _BuyFuelSheet({required this.vehicle});

  final DrivingVehicle vehicle;

  @override
  ConsumerState<_BuyFuelSheet> createState() => _BuyFuelSheetState();
}

class _BuyFuelSheetState extends ConsumerState<_BuyFuelSheet> {
  static const _quick = [5000, 10000, 20000, 50000];
  final _amount = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  num? get _value => num.tryParse(_amount.text.replaceAll(',', ''));

  Future<void> _submit() async {
    final value = _value;
    if (value == null || value < 500) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(drivingRepositoryProvider)
          .requestFuel(widget.vehicle.id, value);
      ref.invalidate(drivingOverviewProvider);
      if (mounted) Navigator.of(context).pop();
    } on ApiFailure catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _naira(int n) =>
      '₦${n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',')}';

  @override
  Widget build(BuildContext context) {
    final value = _value;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Buy fuel for ${widget.vehicle.plateNumber ?? 'this vehicle'}',
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Choose an amount. It is held from your company\'s fuel money '
                'now, and anything the pump doesn\'t dispense is returned.',
                style: TextStyle(color: AppColors.muted, height: 1.4),
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final n in _quick)
                    ChoiceChip(
                      label: Text(_naira(n)),
                      selected: value == n,
                      onSelected: _busy
                          ? null
                          : (_) => setState(() => _amount.text = '$n'),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _amount,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Amount (₦)',
                  helperText: 'At least ₦500',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!, style: const TextStyle(color: AppColors.danger)),
              ],
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.orange,
                    minimumSize: const Size.fromHeight(52),
                  ),
                  onPressed: _busy || value == null || value < 500
                      ? null
                      : _submit,
                  child: Text(_busy ? 'Getting pump code…' : 'Get pump code'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The fuel card as a large QR (plus the number) for the attendant to scan.
Future<void> showFuelCardSheet(
  BuildContext context,
  DrivingVehicle vehicle,
  DrivingFuelCard card,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              vehicle.plateNumber ?? 'Fleet vehicle',
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 20,
                fontWeight: FontWeight.w900,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Let the attendant scan this code',
              style: TextStyle(color: AppColors.muted),
            ),
            const SizedBox(height: 18),
            QrImageView(
              // The signed QR when issued; otherwise the card number, which
              // the attendant terminal also accepts.
              data: card.qrPayload ?? card.cardNumber!,
              size: 240,
              backgroundColor: AppColors.white,
              semanticsLabel: 'Fuel card QR code',
            ),
            const SizedBox(height: 14),
            GestureDetector(
              onLongPress: () {
                Clipboard.setData(ClipboardData(text: card.cardNumber!));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Card number copied')),
                );
              },
              child: Text(
                card.cardNumber!,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 18,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.w800,
                  color: AppColors.forest900,
                ),
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Or read out the card number if the scanner is not working.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.muted, fontSize: 12),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => Navigator.of(sheetContext).pop(),
                child: const Text('Done'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _Message extends StatelessWidget {
  const _Message({required this.title, required this.body, this.action});

  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          const Icon(Icons.badge_outlined, color: AppColors.muted, size: 32),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            body,
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.muted, height: 1.4),
          ),
          ?action,
        ],
      ),
    );
  }
}
