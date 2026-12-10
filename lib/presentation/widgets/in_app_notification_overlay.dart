import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../domain/entities/app_notification.dart';
import '../providers/notification_provider.dart';
import 'in_app_notification_banner.dart';

/// App-wide overlay that listens to [NotificationProvider.activePopup]
/// and renders animated pop-up banners above active screens.
class InAppNotificationOverlay extends StatefulWidget {
  final Widget child;
  final FutureOr<void> Function(AppNotification notification) onNotificationTap;
  final Duration autoDismissDuration;

  const InAppNotificationOverlay({
    super.key,
    required this.child,
    required this.onNotificationTap,
    this.autoDismissDuration = const Duration(seconds: 4),
  });

  @override
  State<InAppNotificationOverlay> createState() =>
      _InAppNotificationOverlayState();
}

class _InAppNotificationOverlayState extends State<InAppNotificationOverlay> {
  Timer? _autoDismissTimer;
  String? _scheduledPopupId;

  @override
  void dispose() {
    _autoDismissTimer?.cancel();
    super.dispose();
  }

  void _syncAutoDismissTimer(
    NotificationProvider provider,
    AppNotification? activePopup,
  ) {
    if (activePopup == null) {
      _autoDismissTimer?.cancel();
      _autoDismissTimer = null;
      _scheduledPopupId = null;
      return;
    }

    if (_scheduledPopupId == activePopup.id) return;
    _scheduledPopupId = activePopup.id;
    _autoDismissTimer?.cancel();
    _autoDismissTimer = Timer(widget.autoDismissDuration, () {
      if (!mounted) return;
      if (provider.activePopup?.id == activePopup.id) {
        provider.dismissActivePopup();
      }
    });
  }

  void _handleDismiss(NotificationProvider provider) {
    _autoDismissTimer?.cancel();
    _autoDismissTimer = null;
    _scheduledPopupId = null;
    provider.dismissActivePopup();
  }

  void _handleTap(
    NotificationProvider provider,
    AppNotification notification,
  ) {
    _handleDismiss(provider);
    widget.onNotificationTap(notification);
  }

  @override
  Widget build(BuildContext context) {
    final notificationProvider = context.watch<NotificationProvider>();
    final activePopup = notificationProvider.activePopup;

    _syncAutoDismissTimer(notificationProvider, activePopup);

    return Stack(
      children: [
        widget.child,
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: IgnorePointer(
            ignoring: activePopup == null,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 260),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) {
                      final slide = Tween<Offset>(
                        begin: const Offset(0, -1),
                        end: Offset.zero,
                      ).animate(animation);
                      return SlideTransition(
                        position: slide,
                        child: FadeTransition(
                          opacity: animation,
                          child: child,
                        ),
                      );
                    },
                    child: activePopup == null
                        ? const SizedBox.shrink()
                        : InAppNotificationBanner(
                            key: ValueKey('overlay_banner_${activePopup.id}'),
                            notification: activePopup,
                            onTap: () => _handleTap(
                              notificationProvider,
                              activePopup,
                            ),
                            onDismiss: () => _handleDismiss(notificationProvider),
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
