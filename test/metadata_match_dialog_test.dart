import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sakuga/features/metadata/metadata_match_dialog.dart';
import 'package:sakuga/l10n/generated/app_localizations.dart';
import 'package:sakuga_media/data/metadata/metadata_models.dart';

void main() {
  testWidgets('MetadataMatchDialog searches, applies candidate, and clears match', (
    tester,
  ) async {
    MetadataSearchCandidate? applied;
    var cleared = false;
    final queries = <String>[];

    Future<List<MetadataSearchCandidate>> fakeSearch(
      String query, {
      required MetadataMediaKind kind,
      MetadataProviderKind? provider,
    }) async {
      queries.add(query);
      return const [
        MetadataSearchCandidate(
          provider: MetadataProviderKind.bangumi,
          externalId: '400602',
          mediaKind: MetadataMediaKind.series,
          title: '葬送的芙莉莲',
          originalTitle: '葬送のフリーレン',
          year: 2023,
          rating: 8.6,
          overview: '勇者一行打倒魔王之后的故事。',
        ),
      ];
    }

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...FLocalizations.localizationsDelegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => FTheme(
            data: FTheme.neutral.light.touch,
            child: FToaster(child: FTooltipGroup(child: child!)),
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FButton(
                  key: const ValueKey('open-match-dialog'),
                  onPress: () => showMetadataMatchDialog(
                    context,
                    serverId: 'wd-1',
                    normalizedPath: '/Anime/[ANi] 葬送的芙莉莲 (2023)',
                    isDirectory: true,
                    mediaKind: MetadataMediaKind.series,
                    displayName: '[ANi] 葬送的芙莉莲 (2023)',
                    searchOverride: fakeSearch,
                    applyOverride: (c) async => applied = c,
                    clearOverride: () async => cleared = true,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('open-match-dialog')));
    await tester.pumpAndSettle();

    // Auto-searched with cleaned title.
    expect(queries, ['葬送的芙莉莲']);
    expect(find.text('葬送的芙莉莲'), findsWidgets);

    // Tap candidate -> applies and closes dialog.
    await tester.tap(
      find.byKey(const ValueKey('metadata-candidate-bangumi-400602')),
    );
    await tester.pumpAndSettle();
    expect(applied?.externalId, '400602');

    // Re-open and test clear match button.
    await tester.tap(find.byKey(const ValueKey('open-match-dialog')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('metadata-match-clear-button')));
    await tester.pumpAndSettle();
    expect(cleared, isTrue);
  });
}
