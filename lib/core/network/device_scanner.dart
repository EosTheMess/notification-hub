// Local network device discovery for the pairing screens.
//
// Combines two complementary strategies:
//  1. mDNS discovery (Bonjour/Zeroconf) via bonsoir — finds hubs that are
//     broadcasting the `_notif-hub._tcp` service type.
//  2. A raw TCP sweep of the local subnet on [hubServicePort] — catches hubs
//     where mDNS is blocked or unavailable (e.g. AP/client isolation).

import 'dart:async';
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';

import 'network_service.dart';

/// How a device was discovered.
enum DiscoverySource { mdns, portScan }

/// A Notification Hub instance discovered on the local network.
class DiscoveredDevice {
  const DiscoveredDevice({
    required this.host,
    required this.port,
    this.name,
    this.deviceId,
    this.platform,
    this.source = DiscoverySource.portScan,
  });

  /// IP address of the device running the hub.
  final String host;

  /// Port the hub's WebSocket server is listening on.
  final int port;

  /// Human readable name advertised over mDNS, if known.
  final String? name;

  /// Stable device id advertised over mDNS, if known.
  final String? deviceId;

  /// Platform name advertised over mDNS (`android`, `ios`, `linux`, ...).
  final String? platform;

  /// Which discovery strategy found this device.
  final DiscoverySource source;

  /// Key used for de-duplication.
  String get key => '$host:$port';
}

/// Discovers Notification Hub instances on the local network.
class DeviceScanner {
  DeviceScanner._();

  /// Number of sockets opened concurrently during the subnet sweep.
  static const int _sweepConcurrency = 32;

  /// Per-host connect timeout for the subnet sweep.
  static const Duration _sweepTimeout = Duration(milliseconds: 400);

  /// Scans the local network.
  ///
  /// mDNS discovery and the TCP sweep run in parallel. [onFound] is invoked
  /// as soon as each new device is discovered so the UI can stream results
  /// in while the scan is still running. The future completes with the
  /// de-duplicated result list.
  static Future<List<DiscoveredDevice>> scan({
    Duration mdnsWindow = const Duration(seconds: 4),
    void Function(DiscoveredDevice device)? onFound,
  }) async {
    final results = <String, DiscoveredDevice>{};

    void handle(DiscoveredDevice device) {
      final existing = results[device.key];
      if (existing == null) {
        results[device.key] = device;
        onFound?.call(device);
        return;
      }
      // Prefer the mDNS entry: it carries name / device id metadata.
      if (existing.source == DiscoverySource.portScan &&
          device.source == DiscoverySource.mdns) {
        results[device.key] = device;
      }
    }

    await Future.wait([
      _discoverMdns(window: mdnsWindow, onFound: handle),
      _sweepSubnet(onFound: handle),
    ]);

    return results.values.toList(growable: false);
  }

  /// Listens for `_notif-hub._tcp` broadcasts for [window].
  ///
  /// Never throws: mDNS may be unavailable (no network, permissions denied,
  /// platform limitations), in which case discovery is silently skipped and
  /// the TCP sweep still runs.
  static Future<void> _discoverMdns({
    required Duration window,
    required void Function(DiscoveredDevice) onFound,
  }) async {
    BonsoirDiscovery? discovery;
    StreamSubscription<BonsoirDiscoveryEvent>? subscription;
    try {
      discovery = BonsoirDiscovery(type: hubServiceType);
      final events = discovery.eventStream;
      if (events == null) return;

      subscription = events.listen((event) {
        if (event.type != BonsoirDiscoveryEventType.discoveryServiceFound &&
            event.type != BonsoirDiscoveryEventType.discoveryServiceResolved) {
          return;
        }
        final service = event.service;
        if (service == null) return;

        final host =
            service is ResolvedBonsoirService ? service.host?.trim() : null;
        if (host == null || host.isEmpty) return;

        onFound(DiscoveredDevice(
          host: host,
          port: service.port,
          name: service.name,
          deviceId: service.attributes['deviceId'],
          platform: service.attributes['platform'],
          source: DiscoverySource.mdns,
        ));
      });

      await discovery.ready.timeout(const Duration(seconds: 3));
      await discovery.start();
      await Future<void>.delayed(window);
    } catch (_) {
      // mDNS unavailable — the subnet sweep covers us.
    } finally {
      try {
        await subscription?.cancel();
        await discovery?.stop();
      } catch (_) {
        // Best effort cleanup.
      }
    }
  }

  /// Sweeps the local IPv4 subnet on [hubServicePort] with concurrent TCP
  /// connect attempts. Never throws.
  static Future<void> _sweepSubnet({
    required void Function(DiscoveredDevice) onFound,
  }) async {
    List<NetworkInterface> interfaces;
    try {
      interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
    } catch (_) {
      return;
    }

    // Prefer a private (RFC 1918) address — that's the LAN we care about.
    String? subnet;
    String? selfIp;
    for (final interface in interfaces) {
      for (final address in interface.addresses) {
        if (address.isLoopback) continue;
        final parts = address.address.split('.');
        if (parts.length != 4) continue;
        final second = int.tryParse(parts[1]) ?? -1;
        final isPrivate = parts[0] == '10' ||
            (parts[0] == '192' && parts[1] == '168') ||
            (parts[0] == '172' && second >= 16 && second <= 31);
        if (isPrivate) {
          subnet = '${parts[0]}.${parts[1]}.${parts[2]}';
          selfIp = address.address;
          break;
        }
      }
      if (subnet != null) break;
    }
    if (subnet == null) return;

    final hosts = <String>[
      for (var i = 1; i <= 254; i++)
        if ('$subnet.$i' != selfIp) '$subnet.$i',
    ];

    var next = 0;
    Future<void> worker() async {
      while (true) {
        final index = next++;
        if (index >= hosts.length) return;
        final host = hosts[index];
        try {
          final socket = await Socket.connect(
            host,
            hubServicePort,
            timeout: _sweepTimeout,
          );
          socket.destroy();
          onFound(DiscoveredDevice(host: host, port: hubServicePort));
        } catch (_) {
          // Not reachable or not a hub — ignore.
        }
      }
    }

    await Future.wait([
      for (var i = 0; i < _sweepConcurrency; i++) worker(),
    ]);
  }
}
