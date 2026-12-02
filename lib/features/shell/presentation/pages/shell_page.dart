import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../../app/router/app_routes.dart';
import '../../../../core/widgets/daily_refresh.dart';
import '../../../../core/widgets/header_pattern_backdrop.dart';
import '../../../../core/widgets/scroll_under_header_shadow.dart';
import '../../../../core/widgets/shell_screen_header.dart';
import '../../../../l10n/gen/app_localizations.dart';

import '../../../home/presentation/pages/home_page.dart';
import '../../../library/presentation/pages/library_page.dart';
import '../../../prayer/presentation/pages/prayer_page.dart';
import '../../../quran/presentation/pages/quran_page.dart';
import '../../../quran_audio/presentation/widgets/quran_floating_audio_player.dart';
import '../bloc/shell_cubit.dart';
import '../bloc/shell_state.dart';
import '../widgets/app_bottom_nav.dart';

class ShellPage extends StatefulWidget {
  const ShellPage({super.key});

  @override
  State<ShellPage> createState() => _ShellPageState();
}

class _ShellPageState extends State<ShellPage> {
  String _librarySubtitle = LibraryPage.defaultSubtitle;

  void _updateLibrarySubtitle(String subtitle) {
    if (_librarySubtitle == subtitle) return;
    setState(() => _librarySubtitle = subtitle);
  }

  Widget _buildHeader(BuildContext context, ShellDestination destination) {
    final l10n = AppLocalizations.of(context);
    final (icon, title, subtitle) = switch (destination) {
      ShellDestination.home => (
        Icons.home_rounded,
        'Assalamu alaikum',
        DateFormat('EEEE, d MMMM').format(DateTime.now()),
      ),
      ShellDestination.quran => (
        Icons.menu_book_rounded,
        l10n.quranTitle,
        l10n.quranSubtitle,
      ),
      ShellDestination.prayer => (
        Icons.mosque_rounded,
        l10n.prayerTitle,
        l10n.prayerSubtitle,
      ),
      ShellDestination.library => (
        Icons.local_library_rounded,
        l10n.tabLibrary,
        _librarySubtitle,
      ),
    };
    return ShellScreenHeader(
      icon: icon,
      title: title,
      subtitle: subtitle,
      onSearch: () => context.push(AppRoutes.searchPath()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ShellCubit, ShellState>(
      builder: (context, state) {
        final headerPadding = EdgeInsets.fromLTRB(
          18,
          MediaQuery.paddingOf(context).top + 18,
          18,
          16,
        );
        final headerExtent =
            headerPadding.vertical + ShellScreenHeader.height(context);
        return Scaffold(
          body: Column(
            children: [
              Stack(
                children: [
                  const Positioned.fill(child: HeaderPatternBackdrop()),
                  Padding(
                    padding: headerPadding,
                    child: DailyRefresh(
                      builder: (context) =>
                          _buildHeader(context, state.destination),
                    ),
                  ),
                ],
              ),
              Expanded(
                child: MediaQuery.removePadding(
                  context: context,
                  removeTop: true,
                  removeBottom: true,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: _ShellTabTransition(
                          index: state.index,
                          child: IndexedStack(
                            index: state.index,
                            children: [
                              for (final (index, page) in [
                                const HomePage(),
                                QuranPage(headerExtent: headerExtent),
                                const PrayerPage(),
                                LibraryPage(
                                  onSubtitleChanged: _updateLibrarySubtitle,
                                ),
                              ].indexed)
                                TickerMode(
                                  enabled: index == state.index,
                                  child: ScrollUnderHeaderShadow(
                                    headerExtent: 0,
                                    child: page,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: QuranFloatingAudioPlayer(bottomInset: 12),
                      ),
                    ],
                  ),
                ),
              ),
              AppBottomNav(
                currentDestination: state.destination,
                onDestinationSelected: context
                    .read<ShellCubit>()
                    .setDestination,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ShellTabTransition extends StatefulWidget {
  const _ShellTabTransition({required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  State<_ShellTabTransition> createState() => _ShellTabTransitionState();
}

class _ShellTabTransitionState extends State<_ShellTabTransition>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    value: 1,
  );
  late final _curve = _controller.drive(CurveTween(curve: Curves.easeOutCubic));
  late final _opacity = _curve.drive(Tween<double>(begin: 0.55, end: 1));
  double _direction = 1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) _controller.value = 1;
  }

  @override
  void didUpdateWidget(covariant _ShellTabTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index == widget.index) return;
    _direction = widget.index > oldWidget.index ? 1 : -1;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: FadeTransition(
        opacity: _opacity,
        child: SlideTransition(
          textDirection: Directionality.of(context),
          position: _curve.drive(
            Tween<Offset>(
              begin: Offset(0.035 * _direction, 0),
              end: Offset.zero,
            ),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
