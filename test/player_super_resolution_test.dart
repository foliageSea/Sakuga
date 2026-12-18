import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sakuga/app/theme.dart';
import 'package:sakuga/core/settings/settings.dart';
import 'package:sakuga/features/player/controls/player_super_resolution_effect.dart';
import 'package:sakuga/features/player/native/player_assets.dart';
import 'package:sakuga/features/player/native/player_page.dart';
import 'package:sakuga/features/player/native/player_super_resolution.dart';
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

  group('SuperResolutionController', () {
    test('serializes concurrent switches and skips superseded modes', () async {
      final applied = <SuperResolutionMode>[];
      final completers = <Completer<void>>[];
      final controller = SuperResolutionController(
        applyShader: (mode) {
          applied.add(mode);
          final completer = Completer<void>();
          completers.add(completer);
          return completer.future;
        },
      );
      addTearDown(controller.dispose);

      final first = controller.setMode(SuperResolutionMode.efficiency);
      await Future<void>.delayed(Duration.zero);
      expect(controller.switching, isTrue);
      expect(applied, [SuperResolutionMode.efficiency]);
      expect(controller.mode, SuperResolutionMode.off);

      final second = controller.setMode(SuperResolutionMode.quality);
      final third = controller.setMode(SuperResolutionMode.artCnnQuality);

      completers[0].complete();
      await Future<void>.delayed(Duration.zero);
      expect(await first, isFalse);
      expect(await second, isFalse);
      // Intermediate `quality` was skipped; only `artCnnQuality` runs next.
      expect(applied, [
        SuperResolutionMode.efficiency,
        SuperResolutionMode.artCnnQuality,
      ]);
      expect(controller.switching, isTrue);
      expect(controller.mode, SuperResolutionMode.off);

      completers[1].complete();
      expect(await third, isTrue);
      expect(controller.switching, isFalse);
      expect(controller.mode, SuperResolutionMode.artCnnQuality);
    });

    test('reverting to current mode while switching still applies off', () async {
      final applied = <SuperResolutionMode>[];
      final completers = <Completer<void>>[];
      final controller = SuperResolutionController(
        applyShader: (mode) {
          applied.add(mode);
          final completer = Completer<void>();
          completers.add(completer);
          return completer.future;
        },
      );
      addTearDown(controller.dispose);

      final first = controller.setMode(SuperResolutionMode.efficiency);
      await Future<void>.delayed(Duration.zero);
      expect(applied, [SuperResolutionMode.efficiency]);

      final revert = controller.setMode(SuperResolutionMode.off);

      completers[0].complete();
      await Future<void>.delayed(Duration.zero);
      expect(await first, isFalse);
      expect(applied, [SuperResolutionMode.efficiency, SuperResolutionMode.off]);

      completers[1].complete();
      expect(await revert, isTrue);
      expect(controller.mode, SuperResolutionMode.off);
      expect(controller.switching, isFalse);
    });

    test('suppresses stale errors and recovers queue for latest switch', () async {
      final completers = <Completer<void>>[];
      final controller = SuperResolutionController(
        applyShader: (mode) {
          final completer = Completer<void>();
          completers.add(completer);
          return completer.future;
        },
      );
      addTearDown(controller.dispose);

      final stale = controller.setMode(SuperResolutionMode.efficiency);
      await Future<void>.delayed(Duration.zero);
      final latest = controller.setMode(SuperResolutionMode.fsrcnnxQuality);

      completers[0].completeError(StateError('stale failure'));
      expect(await stale, isFalse);

      await Future<void>.delayed(Duration.zero);
      completers[1].complete();
      expect(await latest, isTrue);
      expect(controller.mode, SuperResolutionMode.fsrcnnxQuality);

      // A failure on the latest request still propagates and keeps prior mode.
      final failing = controller.setMode(SuperResolutionMode.quality);
      await Future<void>.delayed(Duration.zero);
      completers[2].completeError(StateError('latest failure'));
      await expectLater(failing, throwsStateError);
      expect(controller.mode, SuperResolutionMode.fsrcnnxQuality);
      expect(controller.switching, isFalse);
    });

    test('syncCurrent skips when a switch is in flight and applies when idle', () async {
      final applied = <SuperResolutionMode>[];
      final completers = <Completer<void>>[];
      final controller = SuperResolutionController(
        applyShader: (mode) {
          applied.add(mode);
          final completer = Completer<void>();
          completers.add(completer);
          return completer.future;
        },
      );
      addTearDown(controller.dispose);

      final inFlight = controller.setMode(SuperResolutionMode.artCnnEfficiency);
      expect(await controller.syncCurrent(), isFalse);

      await Future<void>.delayed(Duration.zero);
      completers[0].complete();
      expect(await inFlight, isTrue);

      final synced = controller.syncCurrent();
      await Future<void>.delayed(Duration.zero);
      expect(applied, [
        SuperResolutionMode.artCnnEfficiency,
        SuperResolutionMode.artCnnEfficiency,
      ]);
      completers[1].complete();
      expect(await synced, isTrue);
    });

    test('dispose cancels pending updates cleanly', () async {
      final completer = Completer<void>();
      var notifications = 0;
      final controller = SuperResolutionController(
        applyShader: (_) => completer.future,
      )..addListener(() => notifications++);

      final pending = controller.setMode(SuperResolutionMode.quality);
      await Future<void>.delayed(Duration.zero);
      final countBeforeDispose = notifications;

      controller.dispose();
      completer.complete();
      expect(await pending, isFalse);
      expect(notifications, countBeforeDispose);
    });
  });

  group('PlayerSuperResolutionOverlay', () {
    Widget buildHarness({
      required ValueNotifier<SuperResolutionTransitionEvent?> effect,
      bool disableAnimations = false,
      AppThemeColor themeColor = AppThemeColor.blue,
      VoidCallback? onUnderlyingTap,
    }) {
      return MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...FLocalizations.localizationsDelegates,
        ],
        builder: (context, child) {
          final themed = FTheme(
            data: createAppTheme(
              AppSettings(themeColor: themeColor),
              brightness: Brightness.dark,
              touch: false,
            ),
            child: child!,
          );
          if (!disableAnimations) return themed;
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: themed,
          );
        },
        home: Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: GestureDetector(
                key: const ValueKey('underlying-target'),
                behavior: HitTestBehavior.opaque,
                onTap: onUnderlyingTap,
                child: const SizedBox(width: 120, height: 60),
              ),
            ),
            Positioned.fill(child: PlayerSuperResolutionOverlay(effect: effect)),
          ],
        ),
      );
    }

    testWidgets(
      'plays enabled, switched, and disabled radial animations and cleans up',
      (tester) async {
        final effect = ValueNotifier<SuperResolutionTransitionEvent?>(null);
        addTearDown(effect.dispose);

        await tester.pumpWidget(buildHarness(effect: effect));
        expect(
          find.byKey(const ValueKey('super-resolution-effect-overlay')),
          findsNothing,
        );

        // Enable
        effect.value = const SuperResolutionTransitionEvent(
          id: 1,
          kind: SuperResolutionTransitionKind.enabled,
          title: '超分已开启',
          subtitle: 'Anime4K · 质量',
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          find.byKey(const ValueKey('super-resolution-effect-overlay')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('super-resolution-effect-wave')),
          findsOneWidget,
        );
        expect(find.text('超分已开启'), findsOneWidget);
        expect(find.text('Anime4K · 质量'), findsOneWidget);

        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('super-resolution-effect-overlay')),
          findsNothing,
        );

        // Switch mode
        effect.value = const SuperResolutionTransitionEvent(
          id: 2,
          kind: SuperResolutionTransitionKind.switched,
          title: '超分已切换',
          subtitle: 'ArtCNN · 质量',
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('超分已切换'), findsOneWidget);
        expect(find.text('ArtCNN · 质量'), findsOneWidget);

        // Rapidly interrupt with disable before switch finishes
        effect.value = const SuperResolutionTransitionEvent(
          id: 3,
          kind: SuperResolutionTransitionKind.disabled,
          title: '超分已关闭',
          subtitle: '已恢复原始画质',
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('超分已关闭'), findsOneWidget);
        expect(find.text('已恢复原始画质'), findsOneWidget);

        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('super-resolution-effect-overlay')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'does not replay a historical event when remounted (e.g. fullscreen)',
      (tester) async {
        final effect = ValueNotifier<SuperResolutionTransitionEvent?>(
          const SuperResolutionTransitionEvent(
            id: 42,
            kind: SuperResolutionTransitionKind.enabled,
            title: '超分已开启',
            subtitle: 'Anime4K · 质量',
          ),
        );
        addTearDown(effect.dispose);

        await tester.pumpWidget(buildHarness(effect: effect));
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          find.byKey(const ValueKey('super-resolution-effect-overlay')),
          findsNothing,
        );
      },
    );

    testWidgets('skips wave painter under disableAnimations and stays pass-through', (
      tester,
    ) async {
      var taps = 0;
      final effect = ValueNotifier<SuperResolutionTransitionEvent?>(null);
      addTearDown(effect.dispose);

      await tester.pumpWidget(
        buildHarness(
          effect: effect,
          disableAnimations: true,
          themeColor: AppThemeColor.neutral,
          onUnderlyingTap: () => taps++,
        ),
      );

      effect.value = const SuperResolutionTransitionEvent(
        id: 1,
        kind: SuperResolutionTransitionKind.enabled,
        title: '超分已开启',
        subtitle: 'Anime4K · 效率',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));

      expect(
        find.byKey(const ValueKey('super-resolution-effect-overlay')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('super-resolution-effect-wave')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('super-resolution-effect-badge')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('underlying-target')));
      expect(taps, 1);

      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('super-resolution-effect-overlay')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
