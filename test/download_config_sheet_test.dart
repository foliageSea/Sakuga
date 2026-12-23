import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp;
import 'package:sakuga/app/theme.dart';
import 'package:sakuga/core/settings/settings.dart';
import 'package:sakuga/data/media_server/media_models.dart';
import 'package:sakuga/data/media_server/server_profile.dart';
import 'package:sakuga/features/downloads/download_config_sheet.dart';
import 'package:sakuga/features/downloads/download_manager.dart';
import 'package:sakuga/l10n/generated/app_localizations.dart';

class _FakeSettingsNotifier extends SettingsNotifier {
  @override
  AppSettings build() => const AppSettings();
}

class _FakeDownloadManager extends DownloadManagerNotifier {
  @override
  DownloadManagerState build() => const DownloadManagerState();
}

const _server = ServerProfile(
  id: 'server-1',
  name: 'Test Server',
  baseUrl: 'http://127.0.0.1:8096',
  apiKey: 'key',
);

List<MediaItem> _episodes(int count) => [
  for (var i = 1; i <= count; i++)
    MediaItem(
      id: 'ep-$i',
      name: 'Episode $i',
      type: MediaType.episode,
      indexNumber: i,
      runtime: const Duration(minutes: 24),
      played: i == 3,
    ),
];

Widget _harness({required VoidCallback Function(BuildContext) onOpen}) =>
    ProviderScope(
      overrides: [
        settingsProvider.overrideWith(_FakeSettingsNotifier.new),
        downloadManagerProvider.overrideWith(_FakeDownloadManager.new),
        availableStorageBytesProvider.overrideWith(
          (ref) => Future<int?>.value(10 * 1024 * 1024 * 1024),
        ),
      ],
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => FTheme(
          data: createAppTheme(
            const AppSettings(),
            brightness: Brightness.dark,
            touch: false,
          ),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Center(
            child: FButton(
              key: const ValueKey('open-sheet'),
              onPress: onOpen(context),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

void main() {
  testWidgets('widescreen batch uses centered two-column FDialog with compact tiles', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _harness(
        onOpen: (context) => () {
          unawaited(
            showDownloadConfigSheet(
              context: context,
              server: _server,
              userId: 'user-1',
              title: '成长秀~向日葵马戏团~',
              items: _episodes(12),
            ),
          );
        },
      ),
    );

    await tester.tap(find.byKey(const ValueKey('open-sheet')));
    await tester.pumpAndSettle();

    expect(find.byType(FDialog), findsOneWidget);
    final dialogContentRect = tester.getRect(
      find.descendant(
        of: find.byType(FDialog),
        matching: find.byType(LayoutBuilder),
      ),
    );
    expect(dialogContentRect.width, lessThanOrEqualTo(760));
    expect(dialogContentRect.width, greaterThanOrEqualTo(560));

    // Episode grid is positioned to the left of the quality list.
    final ep01Rect = tester.getRect(find.text('01'));
    final quality1080Rect = tester.getRect(find.text('1080p'));
    expect(ep01Rect.right, lessThan(quality1080Rect.left));

    // Episode tiles stay compact in height and multiple rows are visible.
    final ep07Finder = find.text('07');
    expect(ep07Finder, findsOneWidget);
    final ep07Rect = tester.getRect(ep07Finder);
    expect(ep07Rect.top - ep01Rect.top, lessThan(80));

    // Start button is present and compact (not spanning the whole dialog).
    final startRect = tester.getRect(
      find.byKey(const ValueKey('download-sheet-start')),
    );
    expect(startRect.width, lessThan(dialogContentRect.width * 0.5));
  });

  testWidgets('widescreen single item uses compact centered FDialog', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _harness(
        onOpen: (context) => () {
          unawaited(
            showDownloadConfigSheet(
              context: context,
              server: _server,
              userId: 'user-1',
              title: 'Episode 1',
              items: _episodes(1),
            ),
          );
        },
      ),
    );

    await tester.tap(find.byKey(const ValueKey('open-sheet')));
    await tester.pumpAndSettle();

    expect(find.byType(FDialog), findsOneWidget);
    final dialogContentRect = tester.getRect(
      find.descendant(
        of: find.byType(FDialog),
        matching: find.byType(LayoutBuilder),
      ),
    );
    expect(dialogContentRect.width, lessThanOrEqualTo(460));
    expect(find.byKey(const ValueKey('download-sheet-start')), findsOneWidget);
  });

  testWidgets('mobile batch uses bottom sheet stacked layout', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _harness(
        onOpen: (context) => () {
          unawaited(
            showDownloadConfigSheet(
              context: context,
              server: _server,
              userId: 'user-1',
              title: '成长秀~向日葵马戏团~',
              items: _episodes(12),
            ),
          );
        },
      ),
    );

    await tester.tap(find.byKey(const ValueKey('open-sheet')));
    await tester.pumpAndSettle();

    expect(find.byType(FDialog), findsNothing);
    // Episode grid is stacked above the quality section on mobile.
    final ep01Rect = tester.getRect(find.text('01'));
    final quality1080Rect = tester.getRect(find.text('1080p'));
    expect(ep01Rect.bottom, lessThan(quality1080Rect.top));
    expect(find.byKey(const ValueKey('download-sheet-start')), findsOneWidget);
  });
}
