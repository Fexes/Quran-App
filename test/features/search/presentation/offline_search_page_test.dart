import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:quran/app/di/injection.dart';
import 'package:quran/core/localization/locale_cubit.dart';
import 'package:quran/core/search/local_search_revision.dart';
import 'package:quran/core/storage/settings_store.dart';
import 'package:quran/core/theme/quran_theme_cubit.dart';
import 'package:quran/features/quran/domain/entities/quran_translation.dart';
import 'package:quran/features/quran/domain/repositories/quran_translation_repository.dart';
import 'package:quran/features/quran_audio/domain/entities/quran_audio_state.dart';
import 'package:quran/features/quran_audio/presentation/cubit/quran_audio_cubit.dart';
import 'package:quran/features/search/data/services/smart_search_pack.dart';
import 'package:quran/features/search/domain/entities/offline_search_result.dart';
import 'package:quran/features/search/domain/repositories/offline_search_repository.dart';
import 'package:quran/features/search/presentation/pages/offline_search_page.dart';
import 'package:quran/features/settings/presentation/pages/settings_page.dart';
import 'package:quran/l10n/gen/app_localizations.dart';

void main() {
  testWidgets('offers Smart Search as a separate download', (tester) async {
    final pack = _InstallableSmartSearchPack();
    getIt.registerSingleton<SmartSearchPack>(pack);
    addTearDown(() async {
      await getIt.unregister<SmartSearchPack>();
      pack.dispose();
    });
    final audio = _IdleAudioCubit();
    addTearDown(audio.close);
    final repository = _Repository();
    await tester.pumpWidget(_app(repository, audio));

    expect(find.text('Basic Search'), findsOneWidget);
    expect(find.text('Search keywords or references'), findsOneWidget);
    expect(find.text('Try a question'), findsNothing);
    expect(find.text('Install Smart Search'), findsOneWidget);
    expect(pack.installCalls, 0);
    await tester.enterText(find.byType(TextField), 'unfinished query');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.tap(find.text('Install Smart Search'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Search Arabic and English sources'),
      findsOneWidget,
    );
    expect(find.text('Download 127 MB'), findsOneWidget);
    await tester.tap(find.text('Download 127 MB'));
    await tester.pumpAndSettle();

    expect(pack.installCalls, 1);
    expect(find.text('Install Smart Search'), findsNothing);
    expect(find.text('Smart Search'), findsOneWidget);
    expect(find.text('Basic Search'), findsNothing);
    expect(find.text('unfinished query'), findsOneWidget);
    expect(find.text('Try a question'), findsOneWidget);
    expect(repository.queries, isEmpty);
    const example = 'How can I stay patient through hardship?';
    await tester.tap(find.text(example));
    await tester.pumpAndSettle();
    expect(repository.queries, [example]);
    expect(find.text(_quran.reference), findsOneWidget);
  });

  testWidgets('typing does not search until explicitly submitted', (
    tester,
  ) async {
    final repository = _Repository();
    final audio = _IdleAudioCubit();
    addTearDown(audio.close);
    await tester.pumpWidget(_app(repository, audio));

    await tester.enterText(find.byType(TextField), 'patience in hardship');
    LocalSearchRevision.changed(source: 'notes');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 1));
    expect(repository.queries, isEmpty);

    await tester.tap(find.byKey(const Key('offline-search-submit')));
    await tester.pumpAndSettle();
    expect(repository.queries, ['patience in hardship']);
    expect(find.text(_quran.arabic), findsOneWidget);
    expect(find.text(_quran.translations.single.text), findsOneWidget);
    expect(find.text(_quran.reference), findsOneWidget);
  });

  testWidgets('Settings deletes Smart Search and restores Basic Search', (
    tester,
  ) async {
    final pack = _InstallableSmartSearchPack(installed: true);
    final settings = SettingsStore.memory();
    final locale = LocaleCubit(settingsStore: settings);
    final theme = QuranThemeCubit(settingsStore: settings);
    final audio = _IdleAudioCubit();
    getIt.registerSingleton<SmartSearchPack>(pack);
    getIt.registerSingleton<SettingsStore>(settings);
    getIt.registerSingleton<QuranTranslationRepository>(
      _NoTranslationSelection(),
    );
    addTearDown(() async {
      await getIt.unregister<SmartSearchPack>();
      await getIt.unregister<SettingsStore>();
      await getIt.unregister<QuranTranslationRepository>();
      pack.dispose();
    });
    addTearDown(locale.close);
    addTearDown(theme.close);
    addTearDown(audio.close);
    final repository = _Repository();
    await tester.pumpWidget(_app(repository, audio, initialQuery: 'patience'));
    await tester.pumpAndSettle();
    expect(find.text('Smart Search'), findsOneWidget);

    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push<void>(
      MaterialPageRoute(
        builder: (_) => MultiBlocProvider(
          providers: [
            BlocProvider<LocaleCubit>.value(value: locale),
            BlocProvider<QuranThemeCubit>.value(value: theme),
          ],
          child: const SettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final deleteOption = find.text('Delete Smart Search');
    await tester.scrollUntilVisible(
      deleteOption,
      300,
      scrollable: find
          .descendant(
            of: find.byType(SettingsPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(
      tester.element(deleteOption),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    await tester.tap(deleteOption);
    await tester.pumpAndSettle();
    expect(find.text('Delete Smart Search?'), findsOneWidget);
    navigator.pop(false);
    await tester.pumpAndSettle();
    expect(pack.removeCalls, 0);

    await tester.tap(deleteOption);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(pack.removeCalls, 1);
    expect(deleteOption, findsNothing);

    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.text('Basic Search'), findsOneWidget);
    expect(find.text('Smart Search'), findsNothing);
    expect(repository.queries, ['patience', 'patience']);
  });

  testWidgets('installed Smart Search stays usable on a small dark screen', (
    tester,
  ) async {
    final pack = _InstallableSmartSearchPack(installed: true);
    getIt.registerSingleton<SmartSearchPack>(pack);
    addTearDown(() async {
      await getIt.unregister<SmartSearchPack>();
      pack.dispose();
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.view.resetViewInsets);
    final audio = _IdleAudioCubit();
    addTearDown(audio.close);
    final repository = _Repository();
    await tester.pumpWidget(
      _app(repository, audio, brightness: Brightness.dark),
    );

    expect(find.text('Smart Search'), findsOneWidget);
    expect(find.text('Ask in your own words'), findsOneWidget);
    expect(find.text('Install Smart Search'), findsNothing);
    await tester.enterText(
      find.byType(TextField),
      'What does the Quran say about being patient in difficult times?',
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 290);
    await tester.pumpAndSettle();

    expect(find.text('Ask in your own words'), findsNothing);
    expect(
      find.byKey(const Key('offline-search-submit')).hitTestable(),
      findsOneWidget,
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(repository.queries, [
      'What does the Quran say about being patient in difficult times?',
    ]);
    expect(find.text(_quran.reference), findsOneWidget);
  });

  testWidgets(
    'content changes refresh the submitted query, preserving drafts',
    (tester) async {
      final repository = _Repository();
      final audio = _IdleAudioCubit();
      addTearDown(audio.close);
      await tester.pumpWidget(
        _app(repository, audio, initialQuery: 'patience'),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'unfinished new question');

      LocalSearchRevision.changed(source: 'notes');
      LocalSearchRevision.changed(source: 'saved');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(repository.queries, ['patience', 'patience']);
      expect(find.text('unfinished new question'), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(repository.queries, ['patience', 'patience', 'patience']);

      await tester.tap(find.byTooltip('Clear'));
      LocalSearchRevision.changed(source: 'notes');
      await tester.pump(const Duration(milliseconds: 300));
      expect(repository.queries, hasLength(3));
    },
  );

  testWidgets('shows source grades independently of result relevance', (
    tester,
  ) async {
    final repository = _Repository(passage: _hadith);
    final audio = _IdleAudioCubit();
    addTearDown(audio.close);
    await tester.pumpWidget(
      _app(repository, audio, initialQuery: 'intentions'),
    );
    await tester.pumpAndSettle();

    expect(find.text(_hadith.arabic), findsOneWidget);
    expect(find.text('Grade: Sahih (source grader)'), findsOneWidget);
    expect(find.text(_hadith.reference), findsOneWidget);
    expect(find.text(_hadith.canonicalId), findsOneWidget);
    expect(find.textContaining('ranked by relevance'), findsOneWidget);
    expect(find.textContaining('500 Quran verses'), findsNothing);
  });

  testWidgets('shows the downloaded edition that matched the query', (
    tester,
  ) async {
    final repository = _Repository(
      passage: OfflineSearchPassage(
        canonicalId: _quran.canonicalId,
        kind: _quran.kind,
        reference: _quran.reference,
        title: _quran.title,
        arabic: _quran.arabic,
        grades: const [],
        language: 'ur',
        sourceLabel: 'Matched Urdu edition',
        translations: [
          ..._quran.translations,
          const OfflineSearchTranslation(
            language: 'ur',
            text: 'Another downloaded translation',
            source: 'Other Urdu edition',
          ),
          const OfflineSearchTranslation(
            language: 'ur',
            text: 'The matching downloaded translation',
            source: 'Matched Urdu edition',
          ),
        ],
      ),
    );
    final audio = _IdleAudioCubit();
    addTearDown(audio.close);
    await tester.pumpWidget(_app(repository, audio, initialQuery: 'patience'));
    await tester.pumpAndSettle();
    expect(find.text('The matching downloaded translation'), findsOneWidget);
    expect(find.text('Another downloaded translation'), findsNothing);
    expect(find.text(_quran.translations.single.text), findsNothing);
  });

  testWidgets('shows readable downloaded content without HTML markup', (
    tester,
  ) async {
    final repository = _Repository(
      passage: const OfflineSearchPassage(
        canonicalId: 'tafsir:download:1:1',
        kind: 'tafsir',
        reference: 'Quran 1:1',
        title: 'Downloaded tafsir',
        arabic: '',
        body: '<p>Commentary &amp; explanation.</p>',
        language: 'en',
        translations: [
          OfflineSearchTranslation(
            language: 'en',
            text: '<p>Downloaded translation<sup>1</sup>.</p>',
            source: 'Downloaded edition',
          ),
        ],
        grades: [],
      ),
    );
    final audio = _IdleAudioCubit();
    addTearDown(audio.close);
    await tester.pumpWidget(
      _app(repository, audio, initialQuery: 'commentary'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Commentary & explanation.'), findsOneWidget);
    expect(find.textContaining('<p>'), findsNothing);
    expect(find.textContaining('<sup>'), findsNothing);
  });

  for (final passage in [_quran, _hadith, _surah]) {
    testWidgets('opens the exact ${passage.kind} source reference', (
      tester,
    ) async {
      final repository = _Repository(passage: passage);
      final audio = _IdleAudioCubit();
      addTearDown(audio.close);
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => OfflineSearchPage(
              repository: repository,
              initialQuery: 'patience',
            ),
          ),
          GoRoute(
            path: '/quran/:surahNumber',
            builder: (context, state) => Scaffold(
              body: Text('Opened ${state.uri.path}?${state.uri.query}'),
            ),
          ),
          GoRoute(
            path: '/library/hadith/:bookId',
            builder: (context, state) => Scaffold(
              body: Text('Opened ${state.uri.path}?${state.uri.query}'),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        BlocProvider<QuranAudioCubit>.value(
          value: audio,
          child: MaterialApp.router(
            routerConfig: router,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(passage.reference));
      await tester.tap(find.text(passage.reference));
      await tester.pumpAndSettle();

      expect(
        find.text(switch (passage.kind) {
          'quran' => 'Opened /quran/2?ayah=153',
          'surah' => 'Opened /quran/2?',
          _ => 'Opened /library/hadith/bukhari?hadith=1',
        }),
        findsOneWidget,
      );
    });
  }
}

Widget _app(
  _Repository repository,
  QuranAudioCubit audio, {
  String? initialQuery,
  Brightness? brightness,
}) => BlocProvider<QuranAudioCubit>.value(
  value: audio,
  child: MaterialApp(
    theme: brightness == null ? null : ThemeData(brightness: brightness),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: OfflineSearchPage(repository: repository, initialQuery: initialQuery),
  ),
);

class _InstallableSmartSearchPack extends SmartSearchPack {
  _InstallableSmartSearchPack({bool installed = false})
    : _installed = installed;

  bool _installed;
  int installCalls = 0;
  int removeCalls = 0;

  @override
  SmartSearchPackStatus get status => _installed
      ? SmartSearchPackStatus.installed
      : SmartSearchPackStatus.available;

  @override
  String? get installedPath => _installed ? '/test/pack' : null;

  @override
  Future<void> load() async {}

  @override
  Future<void> install() async {
    installCalls++;
    _installed = true;
    notifyListeners();
  }

  @override
  Future<void> remove() async {
    removeCalls++;
    _installed = false;
    notifyListeners();
  }
}

class _NoTranslationSelection implements QuranTranslationRepository {
  @override
  Future<QuranTranslationResource?> selectedTranslation() async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _quran = OfflineSearchPassage(
  canonicalId: 'quran:2:153',
  kind: 'quran',
  reference: 'Quran 2:153',
  title: 'Al-Baqarah',
  arabic: 'إِنَّ اللَّهَ مَعَ الصَّابِرِينَ',
  translations: [
    OfflineSearchTranslation(
      language: 'en',
      text: 'Indeed, Allah is with the patient.',
      source: 'Bundled translation',
    ),
  ],
  grades: [],
  surahNumber: 2,
  ayahNumber: 153,
);

const _hadith = OfflineSearchPassage(
  canonicalId: 'hadith:bukhari:1',
  kind: 'hadith',
  reference: 'Sahih al-Bukhari 1',
  title: 'Revelation',
  arabic: 'إِنَّمَا الْأَعْمَالُ بِالنِّيَّاتِ',
  translations: [
    OfflineSearchTranslation(
      language: 'en',
      text: 'Actions are according to intentions.',
      source: 'Bundled translation',
    ),
  ],
  grades: [OfflineHadithGrade(grade: 'Sahih', grader: 'source grader')],
  itemId: 'hadith:bukhari:1',
);

const _surah = OfflineSearchPassage(
  canonicalId: 'surah:2',
  kind: 'surah',
  reference: 'Surah 2',
  title: 'Al-Baqarah',
  arabic: 'البقرة',
  body: '286 verses',
  route: '/quran/2',
  translations: [],
  grades: [],
);

class _Repository implements OfflineSearchRepository {
  _Repository({this.passage = _quran});

  final OfflineSearchPassage passage;
  final queries = <String>[];

  @override
  Future<void> warmUp() async {}

  @override
  Future<OfflineSearchResponse> search(
    String query, {
    OfflineSearchFilter filter = OfflineSearchFilter.all,
    int limit = 20,
  }) async {
    queries.add(query);
    return OfflineSearchResponse(
      hits: [OfflineSearchHit(passage: passage, score: 0.7)],
      timingsMs: const {},
      semanticAvailable: true,
    );
  }

  @override
  Future<void> dispose() async {}
}

class _IdleAudioCubit extends Cubit<QuranAudioState>
    implements QuranAudioCubit {
  _IdleAudioCubit() : super(const QuranAudioState.initial());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
