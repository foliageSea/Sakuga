part of 'settings_page.dart';

mixin _SettingsAboutTab on _SettingsPageBase {
  Future<void> _showFontNotice(BuildContext context) {
    final l = context.l10n;
    return showFDialog<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      builder: (context, style, animation) => FDialog(
        animation: animation,
        builder: (context, style) => SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l.fonts,
                style: context.theme.typography.body.lg.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                l.fontNotice,
                style: context.theme.typography.body.sm.copyWith(
                  color: context.theme.colors.mutedForeground,
                ),
              ),
              const SizedBox(height: 8),
              FButton(
                key: const ValueKey('font-license-link'),
                builder: responsiveButtonContent,
                variant: .ghost,
                onPress: () => openDocumentation(context, _misansLicenseUrl),
                suffix: const Icon(FLucideIcons.externalLink),
                child: Text(_misansLicenseUrl),
              ),
              const SizedBox(height: 20),
              FButton(
                builder: responsiveButtonContent,
                variant: .outline,
                onPress: () => Navigator.of(context).pop(),
                child: Text(l.close),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _aboutSettings(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final isDark = colors.brightness == Brightness.dark;
    final radius = theme.style.borderRadius.md;
    final packageInfo = ref.watch(packageInfoProvider);
    final showUpdateCheck = isAppUpdateCheckSupported;
    final updateState = showUpdateCheck
        ? ref.watch(updateControllerProvider)
        : const UpdateCheckState();

    Future<void> handleUpdateTap() async {
      final current = ref.read(updateControllerProvider);
      if (current.isAvailable && current.release != null) {
        final currentVer =
            current.currentVersion ?? packageInfo.asData?.value.version ?? '';
        if (mounted) {
          await showAppUpdateDialog(
            context,
            ref,
            release: current.release!,
            currentVersion: currentVer,
          );
        }
        return;
      }
      if (current.status == UpdateCheckStatus.checking) return;
      _updateToast?.dismiss();
      final result = await ref
          .read(updateControllerProvider.notifier)
          .checkNow();
      if (!context.mounted) return;
      switch (result.status) {
        case UpdateCheckStatus.available when result.release != null:
          await showAppUpdateDialog(
            context,
            ref,
            release: result.release!,
            currentVersion:
                result.currentVersion ??
                packageInfo.asData?.value.version ??
                '',
          );
        case UpdateCheckStatus.upToDate:
          _updateToast = showAppToast(
            context,
            l.updateUpToDate,
            type: AppToastType.success,
            messageKey: const ValueKey('update-check-toast'),
          );
        case UpdateCheckStatus.error:
          _updateToast = showAppToast(
            context,
            l.updateCheckFailed,
            type: AppToastType.error,
            messageKey: const ValueKey('update-check-toast'),
          );
        case UpdateCheckStatus.idle:
        case UpdateCheckStatus.checking:
        case UpdateCheckStatus.available:
          break;
      }
    }

    Widget pill(
      String text, {
      Key? key,
      IconData? icon,
      Color? backgroundColor,
      Color? borderColor,
      Color? foregroundColor,
      FontWeight fontWeight = FontWeight.w500,
      VoidCallback? onTap,
    }) {
      final fg = foregroundColor ?? colors.mutedForeground;
      final content = DecoratedBox(
        key: onTap == null ? key : null,
        decoration: BoxDecoration(
          color: backgroundColor ?? colors.muted,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: borderColor ?? colors.border),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 26),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              spacing: 5,
              children: [
                if (icon != null) Icon(icon, size: 12, color: fg),
                Flexible(
                  child: Text(
                    text,
                    style: theme.typography.body.xs.copyWith(
                      color: fg,
                      fontWeight: fontWeight,
                      height: 1.2,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (onTap == null) return content;
      return GestureDetector(
        key: key,
        onTap: onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: content,
        ),
      );
    }

    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide =
                constraints.maxWidth >=
                760 * MediaQuery.textScalerOf(context).scale(14) / 14;
            final compact = constraints.maxWidth < 480;
            final heroPadding = compact ? 16.0 : (wide ? 28.0 : 24.0);

            final iconBox = Container(
              width: wide ? 64 : 58,
              height: wide ? 64 : 58,
              padding: EdgeInsets.all(wide ? 11 : 10),
              decoration: BoxDecoration(
                color: colors.background,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: colors.border),
                boxShadow: [
                  BoxShadow(
                    color: isDark
                        ? const Color(0x40000000)
                        : const Color(0x14000000),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Image.asset(
                isDark
                    ? 'assets/icons/sakuga-dark.png'
                    : 'assets/icons/sakuga.png',
                semanticLabel: l.appTitle,
              ),
            );

            final titleBlock = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(
                  l.appTitle,
                  style: theme.typography.display.sm.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  l.aboutTagline,
                  style: theme.typography.body.sm.copyWith(
                    color: colors.mutedForeground,
                  ),
                ),
              ],
            );

            final meta = packageInfo.when(
              data: (info) => Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  pill('${l.version} ${info.version} (${info.buildNumber})'),
                  if (showUpdateCheck &&
                      updateState.isAvailable &&
                      updateState.release != null)
                    pill(
                      updateState.release!.tagName,
                      key: const ValueKey('about-update-pill'),
                      icon: FLucideIcons.arrowUp,
                      backgroundColor: colors.primary.withValues(alpha: 0.14),
                      borderColor: colors.primary.withValues(alpha: 0.35),
                      foregroundColor: colors.primary,
                      fontWeight: FontWeight.w600,
                      onTap: () => unawaited(handleUpdateTap()),
                    ),
                  pill('Apache-2.0', icon: FLucideIcons.scale),
                ],
              ),
              loading: () => Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  pill(l.loading),
                  pill('Apache-2.0', icon: FLucideIcons.scale),
                ],
              ),
              error: (e, _) => ErrorNotice(
                e,
                onRetry: () => ref.invalidate(packageInfoProvider),
              ),
            );

            final heroCard = Surface(
              key: const ValueKey('about-brand-card'),
              padding: 0,
              child: ClipRRect(
                borderRadius: radius,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        colors.primary.withValues(alpha: isDark ? 0.12 : 0.08),
                        colors.background.withValues(alpha: 0),
                      ],
                    ),
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(heroPadding),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: wide ? 20 : 16,
                      children: [
                        if (wide) ...[
                          iconBox,
                          titleBlock,
                        ] else
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            spacing: 16,
                            children: [
                              iconBox,
                              Expanded(child: titleBlock),
                            ],
                          ),
                        meta,
                      ],
                    ),
                  ),
                ),
              ),
            );

            final updateSubtitle = switch (updateState.status) {
              UpdateCheckStatus.checking => l.updateChecking,
              UpdateCheckStatus.available => l.updateAvailable(
                updateState.release?.tagName ?? '',
              ),
              UpdateCheckStatus.upToDate => l.updateUpToDate,
              UpdateCheckStatus.error => l.updateCheckFailed,
              UpdateCheckStatus.idle => l.updateCheckIdleSubtitle,
            };

            final actionsCard = Surface(
              key: const ValueKey('about-actions-card'),
              padding: 0,
              child: ClipRRect(
                borderRadius: radius,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (showUpdateCheck) ...[
                      _AboutActionRow(
                        key: const ValueKey('check-for-updates'),
                        icon: updateState.isAvailable
                            ? FLucideIcons.arrowUp
                            : FLucideIcons.refreshCw,
                        title: l.checkForUpdates,
                        subtitle: updateSubtitle,
                        trailing: updateState.isAvailable
                            ? FLucideIcons.chevronRight
                            : FLucideIcons.refreshCw,
                        compact: compact,
                        onTap: () => unawaited(handleUpdateTap()),
                      ),
                      Divider(height: 1, thickness: 1, color: colors.border),
                    ],
                    _AboutActionRow(
                      key: const ValueKey('github-repository'),
                      icon: FLucideIcons.code,
                      title: l.githubRepository,
                      subtitle: 'github.com/foliageSea/sakuga',
                      trailing: FLucideIcons.externalLink,
                      compact: compact,
                      onTap: () =>
                          openDocumentation(context, _githubRepositoryUrl),
                    ),
                    Divider(height: 1, thickness: 1, color: colors.border),
                    _AboutActionRow(
                      key: const ValueKey('github-issues'),
                      icon: FLucideIcons.bug,
                      title: l.reportIssue,
                      subtitle: 'github.com/foliageSea/sakuga/issues',
                      trailing: FLucideIcons.externalLink,
                      compact: compact,
                      onTap: () => openDocumentation(context, _githubIssuesUrl),
                    ),
                    Divider(height: 1, thickness: 1, color: colors.border),
                    _AboutActionRow(
                      key: const ValueKey('font-notice'),
                      icon: FLucideIcons.type,
                      title: l.fonts,
                      subtitle: 'MiSans',
                      trailing: FLucideIcons.chevronRight,
                      compact: compact,
                      onTap: () => _showFontNotice(context),
                    ),
                    Divider(height: 1, thickness: 1, color: colors.border),
                    _AboutActionRow(
                      key: const ValueKey('open-source-licenses'),
                      icon: FLucideIcons.scrollText,
                      title: l.openSourceLicenses,
                      subtitle: l.openSourceLicensesSubtitle,
                      trailing: FLucideIcons.chevronRight,
                      compact: compact,
                      onTap: () => showLicensePage(
                        context: context,
                        applicationName: l.appTitle,
                        applicationVersion: packageInfo.asData?.value.version,
                      ),
                    ),
                  ],
                ),
              ),
            );

            if (wide) {
              return Row(
                spacing: 16,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 5, child: heroCard),
                  Expanded(flex: 7, child: actionsCard),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [heroCard, actionsCard],
            );
          },
        ),
      ),
    );
  }
}

class _AboutActionRow extends StatefulWidget {
  const _AboutActionRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.trailing,
    required this.onTap,
    this.compact = false,
    super.key,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final IconData trailing;
  final VoidCallback onTap;
  final bool compact;

  @override
  State<_AboutActionRow> createState() => _AboutActionRowState();
}

class _AboutActionRowState extends State<_AboutActionRow> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    final highlighted = _hovered || _focused;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      button: true,
      label: widget.title,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowFocusHighlight: (value) => setState(() => _focused = value),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 140),
              color: highlighted
                  ? colors.muted.withValues(alpha: 0.7)
                  : colors.background.withValues(alpha: 0),
              padding: EdgeInsets.symmetric(
                horizontal: widget.compact ? 16 : 20,
                vertical: widget.compact ? 14 : 16,
              ),
              child: Row(
                spacing: 14,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: colors.muted,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: colors.border),
                    ),
                    child: Icon(
                      widget.icon,
                      size: 17,
                      color: colors.foreground,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        Text(
                          widget.title,
                          style: theme.typography.body.md.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Text(
                          widget.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.typography.body.xs.copyWith(
                            color: colors.mutedForeground,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    widget.trailing,
                    size: 16,
                    color: highlighted
                        ? colors.foreground
                        : colors.mutedForeground,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
