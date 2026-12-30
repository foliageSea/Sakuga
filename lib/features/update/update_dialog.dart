import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';

import '../../shared/localization.dart';
import '../../shared/responsive_button.dart';
import '../../shared/widgets.dart';
import 'update_service.dart';

Future<void> showAppUpdateDialog(
  BuildContext context,
  WidgetRef ref, {
  required ReleaseInfo release,
  required String currentVersion,
}) {
  final l = context.l10n;
  final published = release.publishedAt?.toLocal();
  final dateLabel = published == null
      ? null
      : '${published.year}-${published.month.toString().padLeft(2, '0')}-${published.day.toString().padLeft(2, '0')}';

  return showFDialog<void>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    builder: (dialogContext, style, animation) {
      final theme = dialogContext.theme;
      final colors = theme.colors;
      final baseBody = theme.typography.body.sm.copyWith(
        color: colors.foreground,
        height: 1.55,
      );
      final mutedBody = theme.typography.body.sm.copyWith(
        color: colors.mutedForeground,
        height: 1.5,
      );
      final markdownStyle = MarkdownStyleSheet(
        p: baseBody,
        h1: theme.typography.body.lg.copyWith(
          color: colors.foreground,
          fontWeight: FontWeight.w700,
        ),
        h2: theme.typography.body.md.copyWith(
          color: colors.foreground,
          fontWeight: FontWeight.w700,
        ),
        h3: theme.typography.body.sm.copyWith(
          color: colors.foreground,
          fontWeight: FontWeight.w600,
        ),
        strong: baseBody.copyWith(fontWeight: FontWeight.w600),
        em: baseBody.copyWith(fontStyle: FontStyle.italic),
        a: baseBody.copyWith(
          color: colors.primary,
          decoration: TextDecoration.underline,
        ),
        listBullet: mutedBody,
        code: theme.typography.body.xs.copyWith(
          color: colors.foreground,
          backgroundColor: colors.muted,
          fontFamily: 'monospace',
        ),
        codeblockDecoration: BoxDecoration(
          color: colors.muted,
          borderRadius: theme.style.borderRadius.sm,
          border: Border.all(color: colors.border),
        ),
        codeblockPadding: const EdgeInsets.all(10),
        blockquote: mutedBody,
        blockquoteDecoration: BoxDecoration(
          border: Border(
            left: BorderSide(color: colors.border, width: 3),
          ),
        ),
        blockquotePadding: const EdgeInsets.only(left: 12),
        horizontalRuleDecoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: colors.border, width: 1),
          ),
        ),
        pPadding: const EdgeInsets.only(bottom: 8),
        h1Padding: const EdgeInsets.only(top: 8, bottom: 6),
        h2Padding: const EdgeInsets.only(top: 8, bottom: 6),
        h3Padding: const EdgeInsets.only(top: 6, bottom: 4),
        listIndent: 18,
      );

      final notes = release.body.trim().isEmpty
          ? l.updateNoReleaseNotes
          : release.body.trim();

      return FDialog(
        animation: animation,
        constraints: const BoxConstraints(maxWidth: 520),
        builder: (context, style) => Padding(
          key: const ValueKey('app-update-dialog'),
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                spacing: 10,
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      FLucideIcons.arrowUpCircle,
                      size: 18,
                      color: colors.primary,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        Text(
                          l.updateAvailableTitle,
                          style: theme.typography.body.lg.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Row(
                          spacing: 8,
                          children: [
                            Text(
                              'v$currentVersion → ${release.tagName}',
                              style: theme.typography.body.xs.copyWith(
                                color: colors.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (dateLabel != null)
                              Text(
                                dateLabel,
                                style: theme.typography.body.xs.copyWith(
                                  color: colors.mutedForeground,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.muted.withValues(alpha: 0.35),
                  borderRadius: theme.style.borderRadius.md,
                  border: Border.all(color: colors.border),
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(14),
                    child: MarkdownBody(
                      data: notes,
                      selectable: true,
                      styleSheet: markdownStyle,
                      onTapLink: (_, href, _) {
                        if (href != null && href.isNotEmpty) {
                          unawaited(openDocumentation(dialogContext, href));
                        }
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  FButton(
                    key: const ValueKey('update-dialog-ignore'),
                    builder: responsiveButtonContent,
                    variant: .ghost,
                    mainAxisSize: MainAxisSize.min,
                    onPress: () {
                      unawaited(
                        ref
                            .read(updateControllerProvider.notifier)
                            .dismissRelease(release.version),
                      );
                      Navigator.of(dialogContext).pop();
                    },
                    child: Text(l.updateIgnoreVersion),
                  ),
                  FButton(
                    key: const ValueKey('update-dialog-later'),
                    builder: responsiveButtonContent,
                    variant: .outline,
                    mainAxisSize: MainAxisSize.min,
                    onPress: () => Navigator.of(dialogContext).pop(),
                    child: Text(l.updateRemindLater),
                  ),
                  FButton(
                    key: const ValueKey('update-dialog-download'),
                    builder: responsiveButtonContent,
                    variant: .primary,
                    mainAxisSize: MainAxisSize.min,
                    suffix: const Icon(FLucideIcons.externalLink),
                    onPress: () {
                      Navigator.of(dialogContext).pop();
                      unawaited(openDocumentation(context, release.htmlUrl));
                    },
                    child: Text(l.updateGoToDownload),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}
