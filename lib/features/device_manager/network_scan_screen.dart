// Network scan screen.
//
// Runs mDNS + TCP subnet sweep via [DeviceScanner], streams results to a
// live list, and lets the user add any discovered device with one tap.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/notification.dart';
import '../../core/network/device_scanner.dart';
import '../../core/providers/app_providers.dart';
import '../../shared/theme/neon_rush_theme.dart';

class NetworkScanScreen extends ConsumerStatefulWidget {
  const NetworkScanScreen({super.key});

  @override
  ConsumerState<NetworkScanScreen> createState() => _NetworkScanScreenState();
}

class _NetworkScanScreenState extends ConsumerState<NetworkScanScreen> {
  Timer? _autoRefreshTimer;
  StreamSubscription? _scanStreamSub;
  final List<DiscoveredDevice> _devices = [];
  bool _scanning = false;

  @override
  void initState() {
    super.initState();
    _startScan();
    _autoRefreshTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _startScan(),
    );
  }

  @override
  void dispose() {
    _autoRefreshTimer?.cancel();
    _scanStreamSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: NeonRushTheme.deepBlack,
      appBar: AppBar(
        backgroundColor: NeonRushTheme.deepBlack,
        foregroundColor: NeonRushTheme.neonGreen,
        elevation: 0,
        title: Text('Network Scan', style: NeonRushTheme.heading3),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: NeonRushTheme.spacingMD),
            child: Center(
              child: _scanning
                  ? SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        color: NeonRushTheme.neonGreen,
                        strokeWidth: 2,
                      ),
                    )
                  : Icon(Icons.refresh_rounded, color: NeonRushTheme.grayText),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_devices.isNotEmpty && !_scanning)
            Padding(
              padding: const EdgeInsets.all(NeonRushTheme.spacingMD),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: NeonRushTheme.spacingSM,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: NeonRushTheme.neonGreenDim,
                      borderRadius: NeonRushTheme.chipRadius,
                    ),
                    child: Text(
                      '${_devices.length} device${_devices.length == 1 ? '' : 's'} found',
                      style: NeonRushTheme.labelSmall.copyWith(
                        color: NeonRushTheme.neonGreen,
                      ),
                    ),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: _startScan,
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Rescan'),
                  ),
                ],
              ),
            ),
          Expanded(
            child: _devices.isEmpty
                ? _buildEmptyState()
                : ListView.separated(
                    padding: const EdgeInsets.all(NeonRushTheme.spacingMD),
                    itemCount: _devices.length,
                    separatorBuilder: (_, __) =>
                        const SizedBox(height: NeonRushTheme.spacingSM),
                    itemBuilder: (context, index) {
                      final device = _devices[index];
                      return _DeviceTile(
                        device: device,
                        onAdd: () => _addDevice(device),
                        added: ref
                                .watch(deviceManagerProvider)
                                .whenOrNull(
                                  data: (list) =>
                                      list.any((d) => d.localIp == device.host &&
                                          d.port == device.port),
                                ) ??
                            false,
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(NeonRushTheme.spacingXL),
            decoration: const BoxDecoration(
              color: NeonRushTheme.neonGreenDim,
              shape: BoxShape.circle,
            ),
            child: Icon(
              _scanning
                  ? Icons.radar_rounded
                  : Icons.wifi_find_rounded,
              size: 64,
              color: NeonRushTheme.neonGreen,
            ),
          ),
          const SizedBox(height: NeonRushTheme.spacingMD),
          Text(
            _scanning ? 'Scanning network…' : 'No devices found',
            style: NeonRushTheme.heading3,
          ),
          const SizedBox(height: NeonRushTheme.spacingSM),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: NeonRushTheme.spacingXL),
            child: Text(
              _scanning
                  ? 'mDNS discovery and subnet sweep in progress…'
                  : 'Make sure other devices are running Notification Hub '
                      'on the same network.',
              style: NeonRushTheme.bodyMedium
                  .copyWith(color: NeonRushTheme.grayText),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: NeonRushTheme.spacingLG),
          if (!_scanning)
            ElevatedButton.icon(
              onPressed: _startScan,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Scan Again'),
            ),
        ],
      ),
    );
  }

  Future<void> _startScan() async {
    if (_scanning) return;
    _scanning = true;
    if (mounted) setState(() {});

    _scanStreamSub?.cancel();
    _devices.clear();
    if (mounted) setState(() {});

    try {
      await DeviceScanner.scan(
        onFound: (device) {
          if (!mounted) return;
          _devices.add(device);
          _devices.sort((a, b) => a.host.compareTo(b.host));
          setState(() {});
        },
      );
    } finally {
      _scanning = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _addDevice(DiscoveredDevice discovered) async {
    final name = discovered.name?.isNotEmpty == true
        ? discovered.name!
        : 'Device ${discovered.host}';
    final platform = _platformFromName(discovered.platform);
    final device = createDevice(
      id: discovered.deviceId ?? 'scan_${discovered.host}',
      name: name,
      platform: platform,
      localIp: discovered.host,
      port: discovered.port,
      permissions: DevicePermissions.actionable,
    );
    try {
      await ref.read(deviceManagerProvider.notifier).addDevice(device);
      // Attempt to connect to the newly added device
      ref.read(networkServiceNotifierProvider.notifier).connectToDevice(discovered.host, discovered.port);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              Text('${device.name} added', style: NeonRushTheme.bodyMedium),
          backgroundColor: NeonRushTheme.neonGreen,
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          duration: const Duration(seconds: 2),
        ),
      );
      setState(() {}); // Refresh the "added" state in tiles.
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed: $e', style: NeonRushTheme.bodyMedium),
          backgroundColor: NeonRushTheme.error,
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  DevicePlatform _platformFromName(String? value) {
    if (value == null) return DevicePlatform.unknown;
    for (final platform in DevicePlatform.values) {
      if (platform.name == value) return platform;
    }
    return DevicePlatform.unknown;
  }
}

class _DeviceTile extends StatelessWidget {
  const _DeviceTile({
    required this.device,
    required this.onAdd,
    required this.added,
  });

  final DiscoveredDevice device;
  final VoidCallback onAdd;
  final bool added;

  @override
  Widget build(BuildContext context) {
    final sourceLabel = device.source == DiscoverySource.mdns
        ? 'mDNS'
        : 'Port scan';
    final sourceColor = device.source == DiscoverySource.mdns
        ? NeonRushTheme.info
        : NeonRushTheme.warning;

    return Container(
      decoration: BoxDecoration(
        color: NeonRushTheme.charcoal,
        borderRadius: NeonRushTheme.cardRadius,
        border: Border.all(
          color: added
              ? NeonRushTheme.neonGreen.withOpacity(0.5)
              : NeonRushTheme.darkGray,
        ),
        boxShadow: added ? NeonRushTheme.subtleGlow : [],
      ),
      child: Padding(
        padding: const EdgeInsets.all(NeonRushTheme.spacingMD),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(device.name ?? device.host,
                          style: NeonRushTheme.labelLarge),
                      const SizedBox(width: NeonRushTheme.spacingSM),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: sourceColor.withOpacity(0.2),
                          borderRadius: NeonRushTheme.chipRadius,
                        ),
                        child: Text(sourceLabel,
                            style: NeonRushTheme.labelSmall
                                .copyWith(color: sourceColor)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${device.host}:${device.port}',
                    style: NeonRushTheme.monoSmall,
                  ),
                  if (device.deviceId != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      'ID: ${device.deviceId}',
                      style: NeonRushTheme.bodySmall
                          .copyWith(color: NeonRushTheme.grayText),
                    ),
                  ],
                  if (device.platform != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      'Platform: ${device.platform}',
                      style: NeonRushTheme.bodySmall
                          .copyWith(color: NeonRushTheme.grayText),
                    ),
                  ],
                ],
              ),
            ),
            if (added)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: NeonRushTheme.neonGreenDim,
                  borderRadius: NeonRushTheme.chipRadius,
                ),
                child: Text('ADDED',
                    style: NeonRushTheme.labelSmall
                        .copyWith(color: NeonRushTheme.neonGreen)),
              )
            else
              ElevatedButton(
                onPressed: onAdd,
                style: ElevatedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
                ),
                child: const Text('Add'),
              ),
          ],
        ),
      ),
    );
  }
}