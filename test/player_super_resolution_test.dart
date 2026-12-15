import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sakuga/app/theme.dart';
import 'package:sakuga/core/settings/settings.dart';
import 'package:sakuga/features/player/player_assets.dart';
import 'package:sakuga/features/player/player_page.dart';
import 'package:sakuga/l10n/generated/app_localizations.dart';

void main() {
  testWidgets('super resolution button shows the active mode at phone width', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var mode = SuperResolutionMode.off;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...FLocalizations.localizationsDelegates,
        ],
        builder: (context, child) => FTheme(
          data: createAppTheme(
            const AppSettings(),
            brightness: Brightness.dark,
            touch: true,
          ),
          child: child!,
        ),
        home: StatefulBuilder(
          builder: (context, setState) => Align(
            alignment: Alignment.topRight,
            child: PlayerSuperResolutionMenu(
              mode: mode,
              onChanged: (value) async => setState(() => mode = value),
            ),
          ),
        ),
      ),
    );
    final button = find.byKey(const ValueKey('super-resolution-menu'));
    expect(find.text('Anime4K · 效率'), findsNothing);

    Future<void> select(SuperResolutionMode target, String? activeLabel) async {
      await tester.tap(button);
      await tester.pumpAndSettle();
      final item = find.byKey(ValueKey('super-resolution-${target.name}'));
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
      if (activeLabel != null) {
        expect(find.text(activeLabel), findsOneWidget);
      }
    }

    await select(SuperResolutionMode.efficiency, 'Anime4K · 效率');
    await select(SuperResolutionMode.quality, 'Anime4K · 质量');
    expect(find.text('Anime4K · 效率'), findsNothing);
    await select(SuperResolutionMode.artCnnEfficiency, 'ArtCNN · 效率');
    await select(SuperResolutionMode.artCnnQuality, 'ArtCNN · 质量');
    await select(SuperResolutionMode.fsrcnnxEfficiency, 'FSRCNNX · 效率');
    await select(SuperResolutionMode.fsrcnnxQuality, 'FSRCNNX · 质量');
    await select(SuperResolutionMode.off, null);
    expect(find.text('FSRCNNX · 质量'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('super resolution menu constrains maxHeight to short viewports', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 320);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    var mode = SuperResolutionMode.off;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...FLocalizations.localizationsDelegates,
        ],
        builder: (context, child) => FTheme(
          data: createAppTheme(
            const AppSettings(),
            brightness: Brightness.dark,
            touch: true,
          ),
          child: child!,
        ),
        home: StatefulBuilder(
          builder: (context, setState) => Align(
            alignment: Alignment.topRight,
            child: PlayerSuperResolutionMenu(
              mode: mode,
              onChanged: (value) async => setState(() => mode = value),
            ),
          ),
        ),
      ),
    );

    final popover = tester.widget<FPopoverMenu>(find.byType(FPopoverMenu));
    expect(popover.maxHeight, closeTo(320 * 0.65, 0.01));
    expect(popover.maxHeight, lessThan(420));

    await tester.tap(find.byKey(const ValueKey('super-resolution-menu')));
    await tester.pumpAndSettle();

    final lastItem = find.byKey(
      const ValueKey('super-resolution-fsrcnnxQuality'),
    );
    await tester.ensureVisible(lastItem);
    await tester.pumpAndSettle();
    await tester.tap(lastItem);
    await tester.pumpAndSettle();

    expect(mode, SuperResolutionMode.fsrcnnxQuality);
    expect(tester.takeException(), isNull);
  });
}
