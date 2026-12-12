// Device pairing screen.
//
// Three ways to pair with another hub:
//  0. Scan QR  — camera scan via mobile_scanner (Android/iOS/macOS only,
//                falls back to guidance on platforms without camera support)
//  1. Manual   — type/paste an IP address (works everywhere, incl. Linux)
//  2. My QR    — show this device's pairing QR for another device to scan

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/models/notification.dart';
import '../../core/network/network_service.dart';
import '../../core/providers/app_providers.dart';
import '../../shared/theme/neon_rush_theme.dart';

/// Whether the current platform can scan QR codes with the camera.
///
/// mobile_scanner ships Android/iOS/macOS/web implementations only — on
/// Linux/Windows the camera tab degrades to manual entry instead.
bool get _cameraSupported =>
    Platform.isAndroid || Platform.isIOS || Platform.isMacOS;

class PairDeviceScreen extends ConsumerStatefulWidget {
  const PairDeviceScreen({super.key, this.initialTab = 0});

  /// Which tab to open: 0 = scan QR, 1 = manual entry, 2 = show my QR.
  final int initialTab;

  @override
  ConsumerState<PairDeviceScreen> createState() => _PairDeviceScreenState();
}

class _PairDeviceScreenState extends ConsumerState<PairDeviceScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _manualFormKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _ipController = TextEditingController();
  final _portController = TextEditingController(text: '$hubServicePort');

  /// Guards against re-handling the same QR code while a failure cooldown
  /// is active.
  bool _scanHandled = false;
  Timer? _scanCooldown;

  late final Future<String?> _localIpFuture = _detectLocalIp();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 2),
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    _scanCooldown?.cancel();
    _nameController.dispose();
    _ipController.dispose();
    _portController.dispose();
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
        title: Text('Pair Device', style: NeonRushTheme.heading3),
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(icon: Icon(Icons.qr_code_scanner_rounded), text: 'Scan QR'),
            Tab(icon: Icon(Icons.keyboard_rounded), text: 'Manual'),
            Tab(icon: Icon(Icons.qr_code_2_rounded), text: 'My QR'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildScanTab(),
          _buildManualTab(),
          _buildShowQrTab(),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Tab 0: camera QR scan
  // ---------------------------------------------------------------------

  Widget _buildScanTab() {
    if (!_cameraSupported) {
      return _buildPanel(
        icon: Icons.videocam_off_rounded,
        iconColor: NeonRushTheme.warning,
        title: 'Camera not available',
        message:
            'QR scanning needs a camera, which ${Platform.operatingSystem} '
            'does not support here.\nUse the Manual tab to enter an IP '
            'address instead.',
        actionLabel: 'Enter Manually',
        onAction: () => _tabController.animateTo(1),
      );
    }

    return Padding(
      padding: const EdgeInsets.all(NeonRushTheme.spacingMD),
      child: Column(
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: NeonRushTheme.cardRadius,
                border: Border.all(color: NeonRushTheme.neonGreen.withOpacity(0.4)),
                boxShadow: NeonRushTheme.subtleGlow,
              ),
              clipBehavior: Clip.antiAlias,
              child: MobileScanner(
                onDetect: _onDetect,
                errorBuilder: (context, exception, child) =>
                    _buildScannerError(exception),
              ),
            ),
          ),
          const SizedBox(height: NeonRushTheme.spacingMD),
          Text(
            'Point the camera at the pairing QR code',
            style: NeonRushTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: NeonRushTheme.spacingSM),
          TextButton(
            onPressed: () => _tabController.animateTo(1),
            child: const Text('Enter IP manually instead'),
          ),
        ],
      ),
    );
  }

  Widget _buildScannerError(MobileScannerException error) {
    final permissionDenied =
        error.errorCode == MobileScannerErrorCode.permissionDenied;
    return Container(
      color: NeonRushTheme.charcoal,
      padding: const EdgeInsets.all(NeonRushTheme.spacingLG),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              permissionDenied ? Icons.lock_rounded : Icons.error_outline_rounded,
              color: permissionDenied ? NeonRushTheme.warning : NeonRushTheme.error,
              size: 48,
            ),
            const SizedBox(height: NeonRushTheme.spacingMD),
            Text(
              permissionDenied ? 'Camera permission needed' : 'Camera unavailable',
              style: NeonRushTheme.heading3,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: NeonRushTheme.spacingSM),
            Text(
              permissionDenied
                  ? 'Allow camera access in your device settings to scan QR '
                      'codes, or use the Manual tab.'
                  : error.errorDetails?.message ??
                      'Camera scanning failed. Use the Manual tab to enter an '
                      'IP address.',
              style: NeonRushTheme.bodyMedium
                  .copyWith(color: NeonRushTheme.grayText),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: NeonRushTheme.spacingMD),
            OutlinedButton(
              onPressed: () => _tabController.animateTo(1),
              child: const Text('Enter Manually'),
            ),
          ],
        ),
      ),
    );
  }

  void _onDetect(BarcodeCapture capture) {
    if (_scanHandled) return;
    final raw = capture.barcodes.isNotEmpty
        ? capture.barcodes.first.rawValue?.trim()
        : null;
    if (raw == null || raw.isEmpty) return;

    _scanHandled = true;
    final device = _parsePairingPayload(raw);
    if (device == null) {
      _showSnackBar('Not a pairing code — expected a hub QR code', error: true);
      // Cooldown so a persistent invalid code does not spam snackbars.
      _scanCooldown = Timer(const Duration(seconds: 3), () {
        _scanHandled = false;
      });
      return;
    }
    _pairDevice(device);
  }

  /// Parses a scanned payload into a device.
  ///
  /// Accepts, in order:
  ///  * our JSON pairing payload (`PairingData`)
  ///  * `host:port`
  ///  * a bare host / IP address
  DeviceModel? _parsePairingPayload(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final deviceId = decoded['deviceId'];
        final ip = decoded['localIp'];
        if (deviceId is String &&
            deviceId.isNotEmpty &&
            ip is String &&
            ip.isNotEmpty) {
          final name = decoded['deviceName'];
          final port = decoded['port'];
          return createDevice(
            id: deviceId,
            name: name is String && name.isNotEmpty ? name : 'Device $ip',
            platform: _platformFromName(decoded['platform']),
            localIp: ip,
            port: port is int
                ? port
                : int.tryParse('$port') ?? hubServicePort,
            permissions: DevicePermissions.actionable,
            publicKey: decoded['publicKey'] is String
                ? decoded['publicKey'] as String
                : null,
          );
        }
      }
    } catch (_) {
      // Not JSON — fall through to the plain-address formats.
    }

    final parts = raw.split(':');
    if (parts.length == 2) {
      final port = int.tryParse(parts[1]);
      if (port != null && _looksLikeHost(parts[0])) {
        return createDevice(
          name: 'Device ${parts[0]}',
          platform: DevicePlatform.unknown,
          localIp: parts[0],
          port: port,
          permissions: DevicePermissions.actionable,
        );
      }
    }

    if (_looksLikeHost(raw)) {
      return createDevice(
        name: 'Device $raw',
        platform: DevicePlatform.unknown,
        localIp: raw,
        port: hubServicePort,
        permissions: DevicePermissions.actionable,
      );
    }
    return null;
  }

  // ---------------------------------------------------------------------
  // Tab 1: manual entry
  // ---------------------------------------------------------------------

  Widget _buildManualTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(NeonRushTheme.spacingLG),
      child: Form(
        key: _manualFormKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Add a device by address', style: NeonRushTheme.heading3),
            const SizedBox(height: NeonRushTheme.spacingXS),
            Text(
              'Enter the address of a device running Notification Hub on '
              'this network.',
              style: NeonRushTheme.bodySmall,
            ),
            const SizedBox(height: NeonRushTheme.spacingLG),
            TextFormField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Device name (optional)',
                hintText: 'e.g. Pixel 8',
              ),
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: NeonRushTheme.spacingMD),
            TextFormField(
              controller: _ipController,
              decoration: const InputDecoration(
                labelText: 'IP address',
                hintText: '192.168.1.42',
              ),
              keyboardType: TextInputType.url,
              validator: _validateHost,
            ),
            const SizedBox(height: NeonRushTheme.spacingMD),
            TextFormField(
              controller: _portController,
              decoration: const InputDecoration(
                labelText: 'Port',
                hintText: '8765',
              ),
              keyboardType: TextInputType.number,
              validator: _validatePort,
            ),
            const SizedBox(height: NeonRushTheme.spacingXL),
            ElevatedButton(
              onPressed: _submitManual,
              child: const Text('Pair Device'),
            ),
            const SizedBox(height: NeonRushTheme.spacingSM),
            TextButton(
              onPressed: () => _tabController.animateTo(2),
              child: const Text('Show my QR code instead'),
            ),
          ],
        ),
      ),
    );
  }

  String? _validateHost(String? value) {
    final host = value?.trim() ?? '';
    if (host.isEmpty) return 'Enter an IP address';
    if (!_looksLikeHost(host)) return 'Invalid address';
    return null;
  }

  String? _validatePort(String? value) {
    final port = int.tryParse(value?.trim() ?? '');
    if (port == null || port < 1 || port > 65535) return 'Invalid port';
    return null;
  }

  void _submitManual() {
    if (!(_manualFormKey.currentState?.validate() ?? false)) return;
    final host = _ipController.text.trim();
    final name = _nameController.text.trim();
    final port = int.tryParse(_portController.text.trim()) ?? hubServicePort;
    _pairDevice(createDevice(
      name: name.isEmpty ? 'Device $host' : name,
      platform: DevicePlatform.unknown,
      localIp: host,
      port: port,
      permissions: DevicePermissions.actionable,
    ));
  }

  // ---------------------------------------------------------------------
  // Tab 2: show this device's pairing QR
  // ---------------------------------------------------------------------

  Widget _buildShowQrTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(NeonRushTheme.spacingLG),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Let another device scan you', style: NeonRushTheme.heading3),
          const SizedBox(height: NeonRushTheme.spacingXS),
          Text(
            'Open Pair New Device on the other device and point it at this '
            'code.',
            style: NeonRushTheme.bodySmall,
          ),
          const SizedBox(height: NeonRushTheme.spacingLG),
          FutureBuilder<String?>(
            future: _localIpFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.only(top: NeonRushTheme.spacingXXL),
                  child: Center(
                    child: CircularProgressIndicator(
                      color: NeonRushTheme.neonGreen,
                    ),
                  ),
                );
              }
              final ip = snapshot.data ?? '127.0.0.1';
              final port =
                  int.tryParse(_portController.text.trim()) ?? hubServicePort;
              return Column(
                children: [
                  Center(
                    child: Container(
                      padding: const EdgeInsets.all(NeonRushTheme.spacingMD),
                      decoration: BoxDecoration(
                        color: NeonRushTheme.pureWhite,
                        borderRadius: NeonRushTheme.cardRadius,
                        boxShadow: NeonRushTheme.neonGlow,
                      ),
                      child: QrImageView(
                        data: _buildPairingPayload(ip: ip, port: port),
                        size: 240,
                        backgroundColor: NeonRushTheme.pureWhite,
                      ),
                    ),
                  ),
                  const SizedBox(height: NeonRushTheme.spacingLG),
                  Text(
                    '$ip:$port',
                    style: NeonRushTheme.monoMedium,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: NeonRushTheme.spacingXS),
                  Text(
                    'Pairing address',
                    style: NeonRushTheme.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  String _buildPairingPayload({required String ip, required int port}) {
    final localDevice = ref.read(currentDeviceProvider);
    final pairing = PairingData(
      deviceId: ref.read(deviceIdProvider),
      deviceName: localDevice.name,
      platform: localDevice.platform,
      localIp: ip,
      port: port,
      publicKey: '',
      version: 1,
      timestamp: DateTime.now(),
    );
    return jsonEncode(pairing.toJson());
  }

  // ---------------------------------------------------------------------
  // Shared helpers
  // ---------------------------------------------------------------------

  Widget _buildPanel({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String message,
    required String actionLabel,
    required VoidCallback onAction,
  }) {
    return Padding(
      padding: const EdgeInsets.all(NeonRushTheme.spacingLG),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(NeonRushTheme.spacingLG),
            decoration: const BoxDecoration(
              color: NeonRushTheme.neonGreenDim,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: iconColor, size: 48),
          ),
          const SizedBox(height: NeonRushTheme.spacingMD),
          Text(title, style: NeonRushTheme.heading3, textAlign: TextAlign.center),
          const SizedBox(height: NeonRushTheme.spacingSM),
          Text(
            message,
            style: NeonRushTheme.bodyMedium.copyWith(color: NeonRushTheme.grayText),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: NeonRushTheme.spacingLG),
          ElevatedButton(onPressed: onAction, child: Text(actionLabel)),
        ],
      ),
    );
  }

  Future<void> _pairDevice(DeviceModel device) async {
    try {
      await ref.read(deviceManagerProvider.notifier).addDevice(device);
      // Attempt to connect to the newly paired device
      if (device.localIp.isNotEmpty && device.port != null) {
        ref.read(networkServiceNotifierProvider.notifier).connectToDevice(device.localIp, device.port!);
      }
    } catch (e) {
      if (!mounted) return;
      _scanHandled = false;
      _showSnackBar('Failed to add device: $e', error: true);
      return;
    }
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text('${device.name} paired successfully',
            style: NeonRushTheme.bodyMedium),
        backgroundColor: NeonRushTheme.neonGreen,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _showSnackBar(String message, {required bool error}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: NeonRushTheme.bodyMedium),
        backgroundColor: error ? NeonRushTheme.error : NeonRushTheme.neonGreen,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<String?> _detectLocalIp() async {
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
      // Prefer a private (RFC 1918) address — that is the reachable LAN IP.
      String? fallback;
      for (final interface in interfaces) {
        for (final address in interface.addresses) {
          if (address.isLoopback) continue;
          final parts = address.address.split('.');
          if (parts.length != 4) continue;
          final second = int.tryParse(parts[1]) ?? -1;
          final isPrivate = parts[0] == '10' ||
              (parts[0] == '192' && parts[1] == '168') ||
              (parts[0] == '172' && second >= 16 && second <= 31);
          if (isPrivate) return address.address;
          fallback ??= address.address;
        }
      }
      return fallback;
    } catch (_) {
      return null;
    }
  }
}

/// True when [value] looks like an IPv4 address or hostname.
bool _looksLikeHost(String value) {
  if (value.isEmpty || value.length > 253) return false;
  return RegExp(r'^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$').hasMatch(value);
}

/// Maps an advertised platform name onto [DevicePlatform].
DevicePlatform _platformFromName(Object? value) {
  if (value is String) {
    for (final platform in DevicePlatform.values) {
      if (platform.name == value) return platform;
    }
  }
  return DevicePlatform.unknown;
}
