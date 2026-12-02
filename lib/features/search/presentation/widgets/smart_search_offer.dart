import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/theme/quran_theme.dart';
import '../../../../core/widgets/app_icon.dart';
import '../../../../core/widgets/premium_surface.dart';
import '../../data/services/smart_search_pack.dart';

class SmartSearchOffer extends StatelessWidget {
  const SmartSearchOffer({
    super.key,
    required this.pack,
    required this.showOffer,
  });

  final SmartSearchPack pack;
  final bool showOffer;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: pack,
    builder: (context, _) {
      final status = pack.status;
      if (status == SmartSearchPackStatus.installed ||
          status == SmartSearchPackStatus.removing ||
          status == SmartSearchPackStatus.unsupported ||
          status == SmartSearchPackStatus.checking) {
        return const SizedBox.shrink();
      }
      final downloading = status == SmartSearchPackStatus.downloading;
      final installing = status == SmartSearchPackStatus.installing;
      final busy = downloading || installing;
      final error = pack.error;
      if (!showOffer && !busy && error == null) {
        return const SizedBox.shrink();
      }
      final theme = Theme.of(context);
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: PremiumSurface(
          padding: const EdgeInsets.all(14),
          onTap: busy ? null : () => _showDetails(context),
          child: Row(
            children: [
              AppIcon(
                Icons.auto_awesome_outlined,
                color: theme.colorScheme.primary,
                size: 23,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      downloading
                          ? 'Downloading Smart Search'
                          : installing
                          ? 'Installing Smart Search'
                          : error != null
                          ? 'Retry Smart Search download'
                          : 'Install Smart Search',
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      downloading
                          ? '${(pack.progress * 100).floor()}%'
                          : installing
                          ? 'Verifying and unpacking files'
                          : error ?? 'Search by meaning · $_downloadSize MB',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: QuranTheme.subText(context),
                      ),
                    ),
                    if (busy) ...[
                      const SizedBox(height: 9),
                      LinearProgressIndicator(
                        value: downloading ? pack.progress : null,
                        semanticsLabel: downloading
                            ? 'Smart Search download progress'
                            : 'Installing Smart Search',
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ],
                  ],
                ),
              ),
              if (!busy) ...[
                const SizedBox(width: 8),
                const AppIcon(Icons.download_rounded, size: 21),
              ],
            ],
          ),
        ),
      );
    },
  );

  static final _downloadSize = (SmartSearchPack.downloadBytes / 1000000)
      .round();
  static final _installedSize = (SmartSearchPack.installedBytes / 1000000)
      .round();

  Future<void> _showDetails(BuildContext context) async {
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Smart Search',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 12),
              const Text(
                'Ask in your own words, such as “How can I be patient in '
                'hard times?”',
              ),
              const SizedBox(height: 14),
              for (final detail in const [
                (
                  Icons.menu_book_outlined,
                  'Search by meaning across Quran, Hadith, Azkar, Tafsir, '
                      'and the Names of Allah.',
                ),
                (Icons.translate_rounded, 'Search Arabic and English sources.'),
                (
                  Icons.offline_bolt_outlined,
                  'Works offline after installation. Searches stay on this device.',
                ),
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppIcon(detail.$1, size: 19),
                      const SizedBox(width: 12),
                      Expanded(child: Text(detail.$2)),
                    ],
                  ),
                ),
              const SizedBox(height: 12),
              Text(
                'Uses about $_installedSize MB of storage after installation.',
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => Navigator.of(context).pop(true),
                icon: const AppIcon(Icons.download_rounded, size: 19),
                label: Text('Download $_downloadSize MB'),
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed == true) unawaited(pack.install());
  }
}
