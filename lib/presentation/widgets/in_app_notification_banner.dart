import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/entities/app_notification.dart';

/// Floating in-app notification pop-up card styled with [AppThemeTokens].
class InAppNotificationBanner extends StatelessWidget {
  final AppNotification notification;
  final VoidCallback onTap;
  final VoidCallback onDismiss;

  const InAppNotificationBanner({
    super.key,
    required this.notification,
    required this.onTap,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final surfaceColor = isDark ? const Color(0xFF1D2028) : Colors.white;
    final borderColor = colorScheme.outline.withValues(alpha: isDark ? 0.6 : 0.75);
    final visual = _BannerVisual.fromType(notification.type, colorScheme);

    return Material(
      color: Colors.transparent,
      child: Dismissible(
        key: ValueKey('in_app_banner_${notification.id}'),
        direction: DismissDirection.up,
        onDismissed: (_) => onDismiss(),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 520),
          decoration: BoxDecoration(
            color: surfaceColor,
            borderRadius: BorderRadius.circular(AppThemeTokens.radiusLg),
            border: Border.all(color: borderColor),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.38 : 0.14),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppThemeTokens.radiusLg),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      gradient: visual.gradient,
                      color: visual.gradient == null ? visual.background : null,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      visual.icon,
                      color: visual.iconColor,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          notification.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          notification.body,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.textTheme.bodyMedium?.color?.withValues(
                              alpha: 0.78,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  Semantics(
                    label: 'Dismiss notification',
                    button: true,
                    child: IconButton(
                      icon: Icon(
                        Icons.close_rounded,
                        size: 20,
                        color: theme.textTheme.bodyMedium?.color?.withValues(
                          alpha: 0.65,
                        ),
                      ),
                      visualDensity: VisualDensity.compact,
                      onPressed: onDismiss,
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

class _BannerVisual {
  final IconData icon;
  final Color iconColor;
  final Color? background;
  final Gradient? gradient;

  const _BannerVisual({
    required this.icon,
    required this.iconColor,
    this.background,
    this.gradient,
  });

  factory _BannerVisual.fromType(
    AppNotificationType type,
    ColorScheme colorScheme,
  ) {
    switch (type) {
      case AppNotificationType.match:
        return const _BannerVisual(
          icon: Icons.favorite_rounded,
          iconColor: Colors.white,
          gradient: LinearGradient(
            colors: [AppThemeTokens.primary, Color(0xFFFF8E53)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        );
      case AppNotificationType.message:
        return _BannerVisual(
          icon: Icons.chat_bubble_rounded,
          iconColor: Colors.white,
          background: colorScheme.primary,
        );
      case AppNotificationType.like:
        return const _BannerVisual(
          icon: Icons.local_fire_department_rounded,
          iconColor: Colors.white,
          gradient: LinearGradient(
            colors: [Color(0xFFFF9800), AppThemeTokens.primary],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        );
      case AppNotificationType.engagement:
      case AppNotificationType.general:
        return _BannerVisual(
          icon: Icons.notifications_active_rounded,
          iconColor: colorScheme.primary,
          background: colorScheme.primary.withValues(alpha: 0.14),
        );
    }
  }
}
