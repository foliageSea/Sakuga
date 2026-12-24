import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import '../core/settings/settings.dart';
import '../features/sync/gateway_sync_service.dart';
import '../l10n/generated/app_localizations.dart';
import '../shared/poster_hover_frame.dart';
import 'mouse_back_navigation.dart';
import 'router.dart';
import 'text_scaler.dart';
import 'theme.dart';

const _themeTransitionDuration = Duration(milliseconds: 300);
const _themeTransitionCurve = Curves.easeInOut;

class SakugaApp extends ConsumerStatefulWidget {
  const SakugaApp({super.key});

  @override
  ConsumerState<SakugaApp> createState() => _SakugaAppState();
}

class _SakugaAppState extends ConsumerState<SakugaApp> {
  AppLifecycleListener? _lifecycleListener;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) {
      _lifecycleListener = AppLifecycleListener(
        onResume: () {
          if (!mounted) return;
          ref.read(gatewaySyncProvider.notifier).onAppResumed();
        },
      );
    }
  }

  @override
  void dispose() {
    _lifecycleListener?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final router = ref.watch(routerProvider);
    final (:light, :dark) = ref.watch(appThemesProvider);
    if (!kIsWeb) {
      // Keep the optional gateway sync controller alive for background hooks.
      ref.watch(gatewaySyncProvider.select((s) => s.loaded));
    }
    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
      locale: settings.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...FLocalizations.localizationsDelegates,
      ],
      themeMode: settings.themeMode,
      themeAnimationDuration: _themeTransitionDuration,
      themeAnimationCurve: _themeTransitionCurve,
      theme: light.toApproximateMaterialTheme(),
      darkTheme: dark.toApproximateMaterialTheme(),
      routerConfig: router,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: AppTextScaler(
            MediaQuery.textScalerOf(context),
            resolveFontScale(
              settings.fontScale,
              MediaQuery.devicePixelRatioOf(context),
            ),
          ),
        ),
        child: FTheme(
          // Resolve the target brightness directly: the Material theme's own
          // brightness flips halfway through its animation, which would delay
          // and double up the Forui transition.
          data: switch (settings.themeMode) {
            ThemeMode.dark => dark,
            ThemeMode.light => light,
            ThemeMode.system =>
              MediaQuery.platformBrightnessOf(context) == Brightness.dark
                  ? dark
                  : light,
          },
          motion: const FThemeMotion(
            duration: _themeTransitionDuration,
            curve: _themeTransitionCurve,
          ),
          child: PosterHoverEffectScope(
            effect: settings.posterHoverEffect,
            child: MouseBackNavigation(
              onBack: router.routerDelegate.popRoute,
              child: FToaster(child: FTooltipGroup(child: child!)),
            ),
          ),
        ),
      ),
    );
  }
}
