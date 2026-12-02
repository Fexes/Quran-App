import 'package:flutter/material.dart';

import '../../l10n/gen/app_localizations.dart';
import '../theme/quran_theme.dart';
import 'app_icon.dart';
import 'app_settings_button.dart';

class ShellScreenHeader extends StatelessWidget {
  const ShellScreenHeader({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onSearch,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onSearch;

  static double height(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return ((scaler.scale(24) * 1.2).ceilToDouble() +
            3 +
            (scaler.scale(12) * 1.35).ceilToDouble())
        .clamp(44.0, double.infinity);
  }

  @override
  Widget build(BuildContext context) {
    final accent = QuranTheme.text(context);
    final identity = Row(
      key: ValueKey(icon),
      children: [
        SizedBox(
          width: 44,
          height: 44,
          child: AppIcon(icon, color: accent, size: 26),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w500,
                  fontSize: 24,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: QuranTheme.subText(context, 0.68),
                  fontSize: 12,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    return SizedBox(
      height: height(context),
      child: Row(
        children: [
          Expanded(
            child: MediaQuery.disableAnimationsOf(context)
                ? identity
                : ClipRect(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: _transitionIdentity,
                      layoutBuilder: (currentChild, previousChildren) => Stack(
                        fit: StackFit.expand,
                        children: [
                          for (final child in previousChildren)
                            ExcludeSemantics(key: child.key, child: child),
                          ?currentChild,
                        ],
                      ),
                      child: identity,
                    ),
                  ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: AppLocalizations.of(context).searchEverythingTitle,
            onPressed: onSearch,
            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
            icon: AppIcon(Icons.search_rounded, color: accent, size: 22),
          ),
          const AppSettingsButton(),
        ],
      ),
    );
  }

  static Widget _transitionIdentity(Widget child, Animation<double> progress) {
    return FadeTransition(
      opacity: progress,
      child: SlideTransition(
        position: progress.drive(
          Tween(begin: const Offset(0, 0.12), end: Offset.zero),
        ),
        child: child,
      ),
    );
  }
}
