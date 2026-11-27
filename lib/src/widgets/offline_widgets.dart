// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'dart:async';
import '../offline_http_client_impl.dart';
import '../adapters/offline_event.dart';

/// Builder callback for [OfflineBuilder].
typedef OfflineWidgetBuilder = Widget Function(
  BuildContext context,
  bool isOnline,
  int pendingCount,
  Widget? child,
);

/// A reactive widget that rebuilds whenever device network connectivity or
/// offline queue state changes.
///
/// Example:
/// ```dart
/// OfflineBuilder(
///   client: myOfflineClient,
///   builder: (context, isOnline, pendingCount, child) {
///     return Scaffold(
///       appBar: AppBar(
///         title: Text(isOnline ? 'Online' : 'Offline ($pendingCount pending)'),
///       ),
///       body: child,
///     );
///   },
///   child: const MainContent(),
/// )
/// ```
class OfflineBuilder extends StatefulWidget {
  final OfflineHttpClient client;
  final OfflineWidgetBuilder builder;
  final Widget? child;

  const OfflineBuilder({
    super.key,
    required this.client,
    required this.builder,
    this.child,
  });

  @override
  State<OfflineBuilder> createState() => _OfflineBuilderState();
}

class _OfflineBuilderState extends State<OfflineBuilder> {
  late bool _isOnline;
  late int _pendingCount;
  StreamSubscription<OfflineEvent>? _sub;

  @override
  void initState() {
    super.initState();
    _isOnline = widget.client.isOnline;
    _pendingCount = widget.client.queueLength;

    _sub = widget.client.events.listen((event) {
      if (!mounted) return;

      bool shouldRebuild = false;
      if (event is ConnectivityChangedEvent) {
        if (_isOnline != event.isOnline) {
          _isOnline = event.isOnline;
          shouldRebuild = true;
        }
      }

      final currentQueue = widget.client.queueLength;
      if (_pendingCount != currentQueue) {
        _pendingCount = currentQueue;
        shouldRebuild = true;
      }

      if (shouldRebuild) {
        setState(() {});
      }
    });
  }

  @override
  void didUpdateWidget(covariant OfflineBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client) {
      _sub?.cancel();
      _isOnline = widget.client.isOnline;
      _pendingCount = widget.client.queueLength;
      _sub = widget.client.events.listen((event) {
        if (!mounted) return;
        setState(() {
          if (event is ConnectivityChangedEvent) {
            _isOnline = event.isOnline;
          }
          _pendingCount = widget.client.queueLength;
        });
      });
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return widget.builder(context, _isOnline, _pendingCount, widget.child);
  }
}

/// An animated status banner that indicates offline connectivity and queued syncing.
///
/// Easily placed at the top or bottom of a screen or inside a Scaffold body.
class SyncStatusBanner extends StatefulWidget {
  final OfflineHttpClient client;

  /// Optional text to show when completely offline with 0 queued mutations.
  final String offlineText;

  /// Optional background color when offline. Defaults to amber-800.
  final Color? offlineColor;

  /// Optional background color when syncing. Defaults to blue-700.
  final Color? syncingColor;

  /// Optional background color when back online. Defaults to green-700.
  final Color? onlineColor;

  /// Duration for banner slide/fade animations.
  final Duration animationDuration;

  /// Automatically hide the banner after successfully syncing.
  final bool autoHideWhenSynced;

  /// Time to keep the "All synced" message visible before hiding.
  final Duration autoHideDuration;

  const SyncStatusBanner({
    super.key,
    required this.client,
    this.offlineText = 'Offline mode • viewing cached data',
    this.offlineColor,
    this.syncingColor,
    this.onlineColor,
    this.animationDuration = const Duration(milliseconds: 300),
    this.autoHideWhenSynced = true,
    this.autoHideDuration = const Duration(seconds: 3),
  });

  @override
  State<SyncStatusBanner> createState() => _SyncStatusBannerState();
}

class _SyncStatusBannerState extends State<SyncStatusBanner> {
  late bool _isOnline;
  late int _pendingCount;
  bool _isSyncing = false;
  bool _showOnlineSuccess = false;
  Timer? _hideTimer;
  StreamSubscription<OfflineEvent>? _sub;

  @override
  void initState() {
    super.initState();
    _isOnline = widget.client.isOnline;
    _pendingCount = widget.client.queueLength;

    _sub = widget.client.events.listen((event) {
      if (!mounted) return;

      if (event is ConnectivityChangedEvent) {
        final wasOffline = !_isOnline;
        _isOnline = event.isOnline;
        if (wasOffline && _isOnline) {
          _isSyncing = widget.client.queueLength > 0;
          if (!_isSyncing && widget.autoHideWhenSynced) {
            _triggerSuccessNotice();
          }
        }
      } else if (event is QueueFlushedEvent) {
        _isSyncing = false;
        _pendingCount = widget.client.queueLength;
        if (_isOnline && widget.autoHideWhenSynced) {
          _triggerSuccessNotice();
        }
      }

      setState(() {
        _pendingCount = widget.client.queueLength;
      });
    });
  }

  void _triggerSuccessNotice() {
    _hideTimer?.cancel();
    _showOnlineSuccess = true;
    _hideTimer = Timer(widget.autoHideDuration, () {
      if (mounted) {
        setState(() {
          _showOnlineSuccess = false;
        });
      }
    });
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shouldShow = !_isOnline || _isSyncing || _showOnlineSuccess;

    return AnimatedCrossFade(
      firstChild: const SizedBox(width: double.infinity, height: 0),
      secondChild: _buildBannerContent(context),
      crossFadeState:
          shouldShow ? CrossFadeState.showSecond : CrossFadeState.showFirst,
      duration: widget.animationDuration,
    );
  }

  Widget _buildBannerContent(BuildContext context) {
    final Color bgColor;
    final IconData iconData;
    final String message;

    if (!_isOnline) {
      bgColor = widget.offlineColor ?? Colors.amber.shade900;
      iconData = Icons.cloud_off_rounded;
      message = _pendingCount > 0
          ? 'Offline • $_pendingCount change${_pendingCount == 1 ? '' : 's'} queued'
          : widget.offlineText;
    } else if (_isSyncing) {
      bgColor = widget.syncingColor ?? Colors.blue.shade700;
      iconData = Icons.sync_rounded;
      message =
          'Syncing $_pendingCount queued item${_pendingCount == 1 ? '' : 's'}...';
    } else {
      bgColor = widget.onlineColor ?? Colors.green.shade700;
      iconData = Icons.cloud_done_rounded;
      message = 'Online • All changes synced';
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: bgColor,
      child: SafeArea(
        top: false,
        bottom: false,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(iconData, color: Colors.white, size: 16),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                message,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A badge widget that wraps any child widget (e.g. an [IconButton]) and renders
/// a reactive count of pending offline mutations.
class QueueBadge extends StatelessWidget {
  final OfflineHttpClient client;
  final Widget child;

  /// Optional background color of the badge. Defaults to theme error or orange.
  final Color? badgeColor;

  /// Optional text color of the badge counter. Defaults to white.
  final Color textColor;

  /// Whether to hide the badge when pending count is 0.
  final bool hideWhenEmpty;

  const QueueBadge({
    super.key,
    required this.client,
    required this.child,
    this.badgeColor,
    this.textColor = Colors.white,
    this.hideWhenEmpty = true,
  });

  @override
  Widget build(BuildContext context) {
    return OfflineBuilder(
      client: client,
      builder: (context, isOnline, pendingCount, staticChild) {
        if (pendingCount == 0 && hideWhenEmpty) {
          return staticChild ?? const SizedBox.shrink();
        }

        final color =
            badgeColor ?? (isOnline ? Colors.deepOrange : Colors.red.shade700);

        return Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            staticChild ?? const SizedBox.shrink(),
            Positioned(
              top: 2,
              right: 2,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black26,
                      blurRadius: 4,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
                constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                child: Text(
                  pendingCount > 99 ? '99+' : pendingCount.toString(),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: textColor,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ],
        );
      },
      child: child,
    );
  }
}
