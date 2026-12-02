import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quran/app/app.dart';
import 'package:quran/app/di/injection.dart';
import 'package:quran/app/router/app_router.dart';
import 'package:quran/app/router/app_routes.dart';
import 'package:quran/core/storage/settings_store.dart';
import 'package:quran/core/widgets/shell_screen_header.dart';
import 'package:quran/features/hadith/data/stores/hadeeth_enc_store.dart';
import 'package:quran/features/hadith/data/stores/hadith_translation_store.dart';
import 'package:quran/features/hadith/domain/repositories/hadith_repository.dart';
import 'package:quran/features/library/data/stores/library_user_data_store.dart';
import 'package:quran/features/home/domain/entities/home_tile.dart';
import 'package:quran/features/home/presentation/pages/home_page.dart';
import 'package:quran/features/home_screen_widgets/home_widget_content.dart';
import 'package:quran/features/home_screen_widgets/home_widget_snapshot_service.dart';
import 'package:quran/features/prayer_times/domain/repositories/prayer_times_repository.dart';
import 'package:quran/features/quran/data/repositories/quran_interlinear_repository_impl.dart';
import 'package:quran/features/quran/data/stores/quran_interlinear_words_store.dart';
import 'package:quran/features/quran/data/stores/quran_tafsir_store.dart';
import 'package:quran/features/quran/data/stores/quran_translation_store.dart';
import 'package:quran/features/quran/data/stores/quran_user_data_store.dart';
import 'package:quran/features/quran_audio/data/services/quran_audio_download_service.dart';
import 'package:quran/features/quran_audio/data/services/quran_audio_handler.dart';
import 'package:quran/features/quran_audio/data/stores/quran_audio_download_store.dart';
import 'package:quran/features/quran_audio/data/stores/quran_word_timing_store.dart';
import 'package:quran/features/quran_audio/domain/entities/quran_audio_download_item.dart';
import 'package:quran/features/shell/presentation/widgets/app_bottom_nav.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final downloadStore = QuranAudioDownloadStore.memory();
    await configureDependencies(
      settingsStore: SettingsStore.memory({
        'onboarding_complete': true,
        'interlinear_translation_skip_version':
            QuranInterlinearRepositoryImpl.currentCacheVersion,
      }),
      quranUserDataStore: QuranUserDataStore.memory(),
      quranInterlinearWordsStore: QuranInterlinearWordsStore.memory(),
      quranTranslationStore: QuranTranslationStore.memory(),
      quranTafsirStore: QuranTafsirStore.memory(),
      quranAudioHandler: QuranAudioHandler(),
      quranAudioDownloadStore: downloadStore,
      quranWordTimingStore: QuranWordTimingStore.memory(),
      hadeethEncStore: HadeethEncStore.memory(),
      hadithTranslationStore: HadithTranslationStore.memory(),
      libraryUserDataStore: LibraryUserDataStore.memory(),
      quranAudioDownloadService: _NoopDownloadService(downloadStore),
      initializePrayerAlerts: false,
    );
    // Asset parsing uses real isolates, which must complete outside the
    // widget test's fake clock. Reader/data-source tests cover lazy loading.
    await getIt<HadithRepository>().getBooks();
    await getIt<HadithRepository>().getContentSources();
  });

  setUp(() => appRouter.go(AppRoutes.shell));

  testWidgets('app starts on the home dashboard', (tester) async {
    await tester.pumpWidget(const QuranApp());
    await _pumpStable(tester);

    expect(find.text('Assalamu alaikum'), findsOneWidget);
    expect(find.text('Quran'), findsWidgets);
  });

  testWidgets('tab transitions keep the header controls pinned', (
    tester,
  ) async {
    await tester.pumpWidget(const QuranApp());
    await _pumpStable(tester);

    final header = find.byType(ShellScreenHeader);
    final search = find.byTooltip('Search everything');
    final settings = find.byTooltip('Settings');
    final searchElement = tester.element(search);
    final settingsElement = tester.element(settings);
    final headerBounds = tester.getRect(header);
    final searchBounds = tester.getRect(search);
    final settingsBounds = tester.getRect(settings);
    var previousTitle = 'Assalamu alaikum';

    for (final (tab, title) in [
      ('Quran', 'Quran'),
      ('Prayer', 'Prayer'),
      ('Library', 'Library'),
      ('Home', 'Assalamu alaikum'),
    ]) {
      await tester.tap(
        find.descendant(
          of: find.byType(AppBottomNav),
          matching: find.text(tab),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));

      expect(
        find.descendant(of: header, matching: find.text(title)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: header, matching: find.text(previousTitle)),
        findsOneWidget,
      );
      expect(tester.element(search), same(searchElement));
      expect(tester.element(settings), same(settingsElement));
      expect(tester.getRect(header), headerBounds);
      expect(tester.getRect(search), searchBounds);
      expect(tester.getRect(settings), settingsBounds);
      await tester.pump(const Duration(milliseconds: 240));
      previousTitle = title;
    }
  });

  testWidgets('library tab shows hadith and azkar content', (tester) async {
    await tester.pumpWidget(const QuranApp());
    await _pumpStable(tester);

    await tester.tap(find.text('Library').last);
    await _pumpStable(tester);

    expect(find.text('Hadith'), findsWidgets);
    await _pumpUntilVisible(tester, find.text('Sahih al-Bukhari'));
    expect(find.text('Sahih al-Bukhari'), findsOneWidget);

    expect(find.text('Azkar'), findsWidgets);
    expect(find.text('Learn'), findsNothing);
    await tester.tap(find.text('Guide'));
    await _pumpStable(tester);
    expect(find.text('Wudu'), findsOneWidget);
  });

  test('home screen widgets have current content and destinations', () async {
    final snapshot = await HomeWidgetSnapshotService().load();
    final now = DateTime.now();

    expect(snapshot.timelines.keys.toSet(), HomeWidgetKind.values.toSet());
    for (final timeline in snapshot.timelines.values) {
      expect(timeline, isNotEmpty);
      for (var index = 1; index < timeline.length; index++) {
        expect(
          timeline[index].start.isAfter(timeline[index - 1].start),
          isTrue,
        );
      }
    }

    final nextPrayer = snapshot.contentAt(HomeWidgetKind.prayer, now);
    final prayerDay = await getIt<PrayerTimesRepository>().getDailyPrayerTimes(
      date: now,
    );
    expect(nextPrayer.footer, prayerDay.location.name);
    expect(nextPrayer.detail, isNotEmpty);
    expect(nextPrayer.toJson().containsKey('schedule'), isFalse);
    expect(nextPrayer.path, HomeWidgetSnapshotService.prayerPath);

    final dailyAyah = snapshot.contentAt(HomeWidgetKind.ayah, now);
    expect(dailyAyah.arabic, isNotEmpty);
    expect(dailyAyah.path, matches(r'^/quran/\d+\?ayah=\d+'));

    expect(
      snapshot.timelines.keys.map((kind) => kind.id),
      isNot(contains('today')),
    );
    final fasting = snapshot.contentAt(HomeWidgetKind.fasting, now);
    expect(fasting.label, HomeWidgetKind.fasting.label(snapshot.language));
    expect(HomeWidgetKind.fasting.label('en'), 'Fasting');
    expect(fasting.path, AppRoutes.ramadan);
    expect(fasting.footerPath, isNotEmpty);
  });

  testWidgets('search screen accepts a deep search query', (tester) async {
    appRouter.go(AppRoutes.quranSearchPath());
    addTearDown(() => appRouter.go(AppRoutes.shell));

    await tester.pumpWidget(const QuranApp());
    await _pumpStable(tester);

    await tester.enterText(find.byType(EditableText), 'intentions');
    await tester.pump(const Duration(milliseconds: 350));
    await _pumpStable(tester);
    await _pumpStable(tester);

    expect(find.text('intentions'), findsOneWidget);
  });

  testWidgets('home dashboard opens Tasbieh shortcut', (tester) async {
    appRouter.go(AppRoutes.shell);

    await tester.pumpWidget(const QuranApp());
    await _pumpStable(tester);

    await tester.tap(find.text('Home').last);
    await _pumpStable(tester);
    final shortcut = find.byKey(const ValueKey(HomeTile.tasbieh));
    await tester.scrollUntilVisible(
      shortcut,
      200,
      scrollable: find
          .descendant(
            of: find.byType(HomePage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await Scrollable.ensureVisible(tester.element(shortcut), alignment: 0.3);
    await _pumpStable(tester);

    expect(find.text('Tasbieh'), findsOneWidget);

    await tester.tap(find.text('Tasbieh').hitTestable());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byKey(const ValueKey('tasbieh-bead')), findsOneWidget);
  });
}

Future<void> _pumpStable(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 8; i += 1) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

Future<void> _pumpUntilVisible(WidgetTester tester, Finder finder) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(
    finder,
    findsWidgets,
    reason: tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data)
        .join(' | '),
  );
}

class _NoopDownloadService extends QuranAudioDownloadService {
  _NoopDownloadService(QuranAudioDownloadStore store) : super(store: store);

  final StreamController<void> _updates = StreamController<void>.broadcast();

  @override
  Stream<void> get updates => _updates.stream;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> enqueueItems(
    Iterable<QuranAudioDownloadItem> items, {
    bool requiresWiFi = false,
  }) async {}

  @override
  Future<void> pauseItems(Iterable<QuranAudioDownloadItem> items) async {}

  @override
  Future<void> resumeItems(
    Iterable<QuranAudioDownloadItem> items, {
    bool requiresWiFi = false,
  }) async {}

  @override
  Future<void> cancelItems(Iterable<QuranAudioDownloadItem> items) async {}

  @override
  Future<void> retryItems(
    Iterable<QuranAudioDownloadItem> items, {
    bool requiresWiFi = false,
  }) async {}

  @override
  Future<void> dispose() async {
    await _updates.close();
  }
}
