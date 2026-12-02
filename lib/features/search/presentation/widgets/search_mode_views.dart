part of '../pages/offline_search_page.dart';

class _BasicSearchComposer extends StatelessWidget {
  const _BasicSearchComposer({
    required this.controller,
    required this.loading,
    required this.onSubmit,
    required this.onClear,
  });

  final TextEditingController controller;
  final bool loading;
  final VoidCallback onSubmit;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: controller,
        builder: (context, value, _) => TextField(
          key: const Key('offline-search-input'),
          controller: controller,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => onSubmit(),
          decoration: InputDecoration(
            hintText: 'Search keywords or references',
            hintMaxLines: 1,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 14,
            ),
            prefixIcon: AppIcon(
              Icons.search_rounded,
              size: 20,
              color: QuranTheme.subText(context),
            ),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (value.text.isNotEmpty)
                  IconButton(
                    tooltip: 'Clear',
                    onPressed: onClear,
                    icon: const AppIcon(Icons.close_rounded, size: 18),
                  ),
                _SearchSubmitButton(
                  loading: loading,
                  onPressed: value.text.trim().isEmpty ? null : onSubmit,
                ),
              ],
            ),
          ),
        ),
      );
}

class _SmartSearchComposer extends StatelessWidget {
  const _SmartSearchComposer({
    required this.controller,
    required this.loading,
    required this.compact,
    required this.onSubmit,
    required this.onClear,
  });

  final TextEditingController controller;
  final bool loading;
  final bool compact;
  final VoidCallback onSubmit;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final dark = QuranTheme.isDark(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: AlignmentDirectional.topStart,
            end: AlignmentDirectional.bottomEnd,
            colors: dark
                ? const [Color(0xFF243D32), Color(0xFF182B25)]
                : const [Color(0xFFE4F1E6), Color(0xFFF5F8EE)],
          ),
        ),
        child: Stack(
          children: [
            const Positioned.fill(child: HeaderPatternBackdrop()),
            Padding(
              padding: const EdgeInsets.all(10),
              child: ValueListenableBuilder<TextEditingValue>(
                valueListenable: controller,
                builder: (context, value, _) => PremiumSurface(
                  color: QuranTheme.surface(context),
                  radius: 15,
                  padding: const EdgeInsetsDirectional.only(
                    start: 10,
                    end: 6,
                    top: 2,
                    bottom: 2,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: TextField(
                          key: const Key('offline-search-input'),
                          controller: controller,
                          textCapitalization: TextCapitalization.sentences,
                          keyboardType: TextInputType.multiline,
                          textInputAction: TextInputAction.search,
                          minLines: compact ? 1 : 2,
                          maxLines: compact ? 2 : 3,
                          onSubmitted: (_) => onSubmit(),
                          decoration: const InputDecoration(
                            hintText: 'What are you looking for?',
                            hintMaxLines: 2,
                            filled: false,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 12,
                            ),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                          ),
                        ),
                      ),
                      if (value.text.isNotEmpty)
                        IconButton(
                          tooltip: 'Clear',
                          onPressed: onClear,
                          icon: const AppIcon(Icons.close_rounded, size: 18),
                        ),
                      _SearchSubmitButton(
                        smart: true,
                        loading: loading,
                        onPressed: value.text.trim().isEmpty ? null : onSubmit,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchSubmitButton extends StatelessWidget {
  const _SearchSubmitButton({
    required this.loading,
    required this.onPressed,
    this.smart = false,
  });

  final bool loading;
  final bool smart;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final child = loading
        ? const SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : AppIcon(
            smart ? Icons.arrow_upward_rounded : Icons.arrow_forward_rounded,
            size: 20,
          );
    const key = Key('offline-search-submit');
    final label = loading ? 'Searching' : 'Search';
    if (!smart) {
      return IconButton(
        key: key,
        tooltip: label,
        onPressed: loading ? null : onPressed,
        icon: child,
      );
    }
    return IconButton.filled(
      key: key,
      tooltip: label,
      onPressed: loading ? null : onPressed,
      style: IconButton.styleFrom(
        minimumSize: const Size.square(48),
        backgroundColor: const Color(0xFF22553D),
        foregroundColor: Colors.white,
      ),
      icon: child,
    );
  }
}

class _BasicSearchShortcuts extends StatelessWidget {
  const _BasicSearchShortcuts({required this.onSearch});

  final ValueChanged<String> onSearch;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 6),
      Text('Try a search', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 6),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final example in const [
            (Icons.search_rounded, 'Patience'),
            (Icons.menu_book_outlined, 'Quran 2:255'),
            (Icons.schedule_rounded, 'Next prayer'),
          ])
            ActionChip(
              avatar: AppIcon(example.$1, size: 17),
              label: Text(example.$2),
              onPressed: () => onSearch(example.$2),
            ),
        ],
      ),
    ],
  );
}

const _smartSearchPrompts = [
  (Icons.menu_book_outlined, 'How can I stay patient through hardship?'),
  (Icons.favorite_border_rounded, 'What does the Quran say about forgiveness?'),
  (Icons.home_outlined, 'Is there a dua for leaving home?'),
];

class _SmartSearchDiscovery extends StatelessWidget {
  const _SmartSearchDiscovery({required this.onSearch});

  final ValueChanged<String> onSearch;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'Ask in your own words',
        style: Theme.of(
          context,
        ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 5),
      Text(
        'Find passages by meaning, even if you only remember the idea.',
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: QuranTheme.subText(context),
          height: 1.4,
        ),
      ),
      const SizedBox(height: 18),
      Text('Try a question', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 10),
      for (final prompt in _smartSearchPrompts)
        PremiumSurface(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 14),
          onTap: () => onSearch(prompt.$2),
          child: Row(
            children: [
              AppIcon(
                prompt.$1,
                size: 19,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(prompt.$2)),
              const SizedBox(width: 8),
              AppIcon(
                Icons.arrow_forward_rounded,
                size: 17,
                color: QuranTheme.subText(context),
              ),
            ],
          ),
        ),
    ],
  );
}
