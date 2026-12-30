// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get webSignIn => 'Sign in';

  @override
  String get webSignInSubtitle =>
      'Enter the site password to access your media library.';

  @override
  String get webSignOut => 'Sign out';

  @override
  String get webSitePassword => 'Site password';

  @override
  String get webSignInRejected => 'That site password was not accepted.';

  @override
  String get webSignInRateLimited =>
      'Too many attempts. Try again in a moment.';

  @override
  String get webConnectionNotAllowed =>
      'The gateway blocks this server address. Check the URL and the gateway’s network policy.';

  @override
  String get webAuthorizeOriginTitle => 'Allow this server origin?';

  @override
  String get webAuthorizeOriginBody =>
      'Allow the gateway to connect to this origin now and in the future. Continue only if you recognize and trust it.';

  @override
  String get webAuthorizeOriginAllow => 'Allow origin';

  @override
  String get webServerConflict =>
      'The server settings changed. Reopen this editor and try again.';

  @override
  String get webSelectMediaUser => 'Media user';

  @override
  String get webTestForUsers =>
      'Test the connection to choose a Jellyfin user.';

  @override
  String get webUnsupportedPlayback =>
      'Your browser cannot play this video format.';

  @override
  String get appTitle => 'Sakuga';

  @override
  String get home => 'Home';

  @override
  String get library => 'Library';

  @override
  String get backToLibrary => 'Back to library';

  @override
  String get search => 'Search';

  @override
  String get downloads => 'Downloads';

  @override
  String get noServer => 'No server connected';

  @override
  String get emptyLibrary => 'No items';

  @override
  String get emptySearch => 'Search your library';

  @override
  String get emptyDownloads => 'No downloads';

  @override
  String get servers => 'Servers';

  @override
  String get addServer => 'Add server';

  @override
  String get editServer => 'Edit server';

  @override
  String get currentServer => 'Current';

  @override
  String get switchServer => 'Switch';

  @override
  String get switchServerTitle => 'Switch server?';

  @override
  String switchServerBody(String name) {
    return 'Switch to $name?';
  }

  @override
  String get librarySwitchServer => 'Switch server';

  @override
  String get serverName => 'Name';

  @override
  String get serverUrl => 'Server address';

  @override
  String get secureConnection => 'Secure connection';

  @override
  String get serverType => 'Server type';

  @override
  String get serverTypeFnMovie => 'fnOS Media';

  @override
  String get serverTypeUgreen => 'UGREEN Theater';

  @override
  String get ugreenFingerprint => 'Certificate SHA-256 fingerprint (optional)';

  @override
  String get ugreenFingerprintHelp =>
      'HTTPS only. Verify self-signed certificates on a trusted network before entering the fingerprint. Leave blank for a system-trusted certificate.';

  @override
  String get ugreenFingerprintTitle => 'Certificate SHA-256 fingerprint';

  @override
  String get ugreenFingerprintCopy => 'Copy fingerprint';

  @override
  String get ugreenFingerprintCopyError => 'Could not copy the fingerprint.';

  @override
  String get ugreenFingerprintFetch => 'Get fingerprint';

  @override
  String get ugreenFingerprintFetching => 'Reading certificate…';

  @override
  String get ugreenFingerprintUnverified =>
      'Unverified fingerprint. Compare it with the certificate from your trusted local network before using it.';

  @override
  String get ugreenFingerprintUse => 'Use fingerprint';

  @override
  String get ugreenFingerprintFetchError =>
      'Could not read the certificate. Check the address, HTTPS port, and network connection.';

  @override
  String get ugreenFingerprintInvalid =>
      'Enter a 64-digit hexadecimal SHA-256 fingerprint, with or without colons.';

  @override
  String get ugreenCertificateError =>
      'Could not verify the UGREEN Theater certificate. Check the server address and fingerprint.';

  @override
  String get ugreenAccountHelp =>
      'Use the Theater media library account. The password is not saved; leave it blank if the account has no password.';

  @override
  String get ugreenRelogin => 'Sign in again';

  @override
  String get serverAuthMethod => 'Authentication method';

  @override
  String get serverAccountPassword => 'Account/password';

  @override
  String get serverUsername => 'Username';

  @override
  String get serverPassword => 'Password';

  @override
  String get serverUsernameRequired => 'Enter a username.';

  @override
  String get serverPasswordHelp =>
      'Your password is used only to sign in and is never saved. Leave it blank to keep an existing session.';

  @override
  String get serverLoginRequired =>
      'Sign-in failed or your session expired. Enter your password and save to sign in again.';

  @override
  String get apiKey => 'API key';

  @override
  String get noApiKey => 'Add an API key for this server.';

  @override
  String get refresh => 'Refresh';

  @override
  String get loadMore => 'Load more';

  @override
  String get continueWatching => 'Continue watching';

  @override
  String get recentlyAdded => 'Recently added';

  @override
  String get searchHint => 'Search movies and series';

  @override
  String get libraryFilters => 'Filters';

  @override
  String get libraryProgress => 'Progress';

  @override
  String get libraryUnwatched => 'Unwatched';

  @override
  String get libraryWatched => 'Watched';

  @override
  String get markAsPlayed => 'Mark as played';

  @override
  String markAsPlayedConfirm(String name) {
    return 'Mark “$name” as played?';
  }

  @override
  String get markAsUnplayed => 'Mark as unplayed';

  @override
  String markAsUnplayedConfirm(String name) {
    return 'Mark “$name” as unplayed?';
  }

  @override
  String get markUpToHerePlayed => 'Mark up to here as played';

  @override
  String markUpToHerePlayedConfirm(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count episodes',
      one: '1 episode',
    );
    return 'Mark $_temp0 up to here as played?';
  }

  @override
  String libraryDuration(int count) {
    return '$count min';
  }

  @override
  String get libraryYear => 'Year';

  @override
  String get librarySort => 'Sort';

  @override
  String get librarySortName => 'Name';

  @override
  String get librarySortNewest => 'Recently added';

  @override
  String get librarySortYear => 'Release year';

  @override
  String get librarySortRating => 'Rating';

  @override
  String get librarySortAscending => 'Ascending';

  @override
  String get librarySortDescending => 'Descending';

  @override
  String librarySeasonCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count seasons',
      one: '1 season',
    );
    return '$_temp0';
  }

  @override
  String libraryEpisodeCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count episodes',
      one: '1 episode',
    );
    return '$_temp0';
  }

  @override
  String get libraryYearsLoadError => 'Could not load years. Try again';

  @override
  String get libraryMoreYears => 'More years';

  @override
  String get libraryFewerYears => 'Fewer years';

  @override
  String get genre => 'Genre';

  @override
  String get allGenres => 'All genres';

  @override
  String get genresLoadError => 'Could not load genres. Try again';

  @override
  String get synopsis => 'Synopsis';

  @override
  String get cast => 'Cast';

  @override
  String get showCastAvatars => 'Show cast and crew avatars';

  @override
  String get seasons => 'Seasons';

  @override
  String get season => 'Season';

  @override
  String get specials => 'Specials';

  @override
  String seasonNumber(int number) {
    return 'Season $number';
  }

  @override
  String episodeTitle(int number, String title) {
    return '$number. $title';
  }

  @override
  String get episodes => 'Episodes';

  @override
  String get studios => 'Studio';

  @override
  String playEpisodeNumber(int number) {
    return 'Episode $number';
  }

  @override
  String resumeEpisodeNumber(int number) {
    return 'Resume episode $number';
  }

  @override
  String playSeasonEpisode(int season, int episode) {
    return 'S$season E$episode';
  }

  @override
  String resumeSeasonEpisode(int season, int episode) {
    return 'Resume S$season E$episode';
  }

  @override
  String get showMore => 'More';

  @override
  String get noItems => 'No items';

  @override
  String get testConnection => 'Test';

  @override
  String get serverNameRequired => 'Enter a name.';

  @override
  String get serverUrlInvalid => 'Enter a valid IP address or domain.';

  @override
  String get serverUnreachable => 'Could not reach the server.';

  @override
  String get noServers => 'No servers';

  @override
  String get serverConfigMenu => 'Server configuration actions';

  @override
  String get serverImport => 'Import server configuration';

  @override
  String get serverExport => 'Export server configuration';

  @override
  String get serverImportAction => 'Import';

  @override
  String get serverExportAction => 'Export';

  @override
  String get serverExportCredentials => 'Include login credentials';

  @override
  String get serverExportCredentialsWarning =>
      'The JSON file will contain unencrypted API keys or login tokens. Store it securely.';

  @override
  String get serverExportSaved => 'Server configuration saved.';

  @override
  String get serverExportError => 'Could not export the server configuration.';

  @override
  String get serverImportInvalid =>
      'Invalid, oversized, or unsupported server configuration file.';

  @override
  String get serverImportError => 'Could not import the server configuration.';

  @override
  String serverImportNew(int count) {
    return 'To add: $count';
  }

  @override
  String serverImportSkipped(int count) {
    return 'Duplicates to skip: $count';
  }

  @override
  String serverImportDone(int added, int skipped) {
    return 'Added: $added · Skipped: $skipped';
  }

  @override
  String get deleteServer => 'Delete server?';

  @override
  String get deleteServerBody => 'This removes the saved server.';

  @override
  String get connectedServer => 'Connected';

  @override
  String get authError =>
      'Authentication expired or rejected. Edit the server in Settings to sign in again or update its API key.';

  @override
  String get permissionError =>
      'This account does not have permission to access this resource.';

  @override
  String get overview => 'Overview';

  @override
  String get components => 'Components';

  @override
  String get examples => 'Examples';

  @override
  String get settings => 'Settings';

  @override
  String get general => 'General';

  @override
  String get explore => 'Explore components';

  @override
  String get openTasks => 'Open task workspace';

  @override
  String get allTasks => 'All tasks';

  @override
  String get completed => 'Completed';

  @override
  String get pending => 'In progress';

  @override
  String get taskWorkspace => 'Task workspace';

  @override
  String get newTask => 'New task';

  @override
  String get editTask => 'Edit task';

  @override
  String get title => 'Title';

  @override
  String get description => 'Description';

  @override
  String get dueDate => 'Due date';

  @override
  String get save => 'Save';

  @override
  String get saving => 'Saving…';

  @override
  String get cancel => 'Cancel';

  @override
  String get delete => 'Delete';

  @override
  String get edit => 'Edit';

  @override
  String get requiredTitle => 'Enter a title.';

  @override
  String get searchTasks => 'Search tasks…';

  @override
  String get emptyTasks => 'No tasks yet';

  @override
  String get noResults => 'No matching results';

  @override
  String get clearFilters => 'Clear filters';

  @override
  String get deleteTitle => 'Delete this task?';

  @override
  String get deleteBody => 'This task will be removed from this device.';

  @override
  String get noDate => 'No due date';

  @override
  String get errorTitle => 'Something needs attention';

  @override
  String get retry => 'Try again';

  @override
  String get storageError =>
      'Could not save or read local data. Your current input is preserved. Please try again.';

  @override
  String get networkError =>
      'Connection failed. Check your network and try again.';

  @override
  String get timeoutError => 'The request timed out. Please try again.';

  @override
  String get serverError => 'The server returned an error. Please try again.';

  @override
  String get invalidDataError => 'The response or configuration is invalid.';

  @override
  String get cancelledError => 'Request cancelled.';

  @override
  String get searchComponents => 'Search components…';

  @override
  String get all => 'All';

  @override
  String get basic => 'Essentials';

  @override
  String get input => 'Forms';

  @override
  String get content => 'Content';

  @override
  String get navigation => 'Navigation';

  @override
  String get feedback => 'Feedback';

  @override
  String get preview => 'Live preview';

  @override
  String get source => 'Source code';

  @override
  String get copyCode => 'Copy code';

  @override
  String get copied => 'Copied to clipboard';

  @override
  String get documentation => 'Documentation';

  @override
  String get back => 'Back';

  @override
  String get defaultState => 'Default';

  @override
  String get disabled => 'Disabled';

  @override
  String get loading => 'Loading…';

  @override
  String get playbackError => 'Unable to play this video.';

  @override
  String get superResolution => 'Video super resolution';

  @override
  String get gpuSystemUsage => 'System GPU usage';

  @override
  String get superResolutionOff => 'Super resolution off';

  @override
  String get superResolutionEfficiency => 'Anime4K · Efficiency';

  @override
  String get superResolutionQuality => 'Anime4K · Quality';

  @override
  String get superResolutionArtCnnEfficiency => 'ArtCNN · Efficiency';

  @override
  String get superResolutionArtCnnQuality => 'ArtCNN · Quality';

  @override
  String get superResolutionFsrcnnxEfficiency => 'FSRCNNX · Efficiency';

  @override
  String get superResolutionFsrcnnxQuality => 'FSRCNNX · Quality';

  @override
  String get superResolutionAnime4kEfficiencySubtitle =>
      'Sharp anime · Low load';

  @override
  String get superResolutionAnime4kQualitySubtitle => 'Sharp anime · High load';

  @override
  String get superResolutionArtCnnEfficiencySubtitle => 'Natural anime · C4F16';

  @override
  String get superResolutionArtCnnQualitySubtitle => 'Natural anime · C4F32';

  @override
  String get superResolutionFsrcnnxEfficiencySubtitle =>
      'Live-action & general · 8-0-4-1';

  @override
  String get superResolutionFsrcnnxQualitySubtitle =>
      'Live-action & general · 16-0-4-1';

  @override
  String get superResolutionEfficiencyActive => 'Anime4K · Eff';

  @override
  String get superResolutionQualityActive => 'Anime4K · HQ';

  @override
  String get superResolutionArtCnnEfficiencyActive => 'ArtCNN · Eff';

  @override
  String get superResolutionArtCnnQualityActive => 'ArtCNN · HQ';

  @override
  String get superResolutionFsrcnnxEfficiencyActive => 'FSRCNNX · Eff';

  @override
  String get superResolutionFsrcnnxQualityActive => 'FSRCNNX · HQ';

  @override
  String get superResolutionWebGpuEfficiencySubtitle =>
      'WebGPU · Anime4K light';

  @override
  String get superResolutionWebGpuQualitySubtitle =>
      'WebGPU · Anime4K high quality';

  @override
  String get superResolutionEnabled => 'Super resolution enabled';

  @override
  String get superResolutionSwitched => 'Super resolution switched';

  @override
  String get superResolutionDisabled => 'Super resolution off';

  @override
  String get superResolutionOriginalQuality => 'Original quality restored';

  @override
  String get superResolutionError => 'Could not change super resolution mode.';

  @override
  String get audioTracks => 'Audio tracks';

  @override
  String get audioTrack => 'Audio track';

  @override
  String get audioAutomatic => 'Automatic';

  @override
  String get audioOff => 'Audio off';

  @override
  String get noAudioTracks => 'No audio tracks';

  @override
  String get audioTrackError => 'Could not switch audio tracks.';

  @override
  String get playbackQuality => 'Playback quality';

  @override
  String get playbackQualityMaximum => 'Maximum';

  @override
  String get trackLanguageChinese => 'Chinese';

  @override
  String get trackLanguageChineseSimplified => 'Chinese (Simplified)';

  @override
  String get trackLanguageChineseTraditional => 'Chinese (Traditional)';

  @override
  String get trackLanguageJapanese => 'Japanese';

  @override
  String get trackLanguageEnglish => 'English';

  @override
  String get trackLanguageKorean => 'Korean';

  @override
  String get trackLanguageCantonese => 'Cantonese';

  @override
  String get trackLanguageFrench => 'French';

  @override
  String get trackLanguageGerman => 'German';

  @override
  String get trackLanguageSpanish => 'Spanish';

  @override
  String get trackLanguagePortuguese => 'Portuguese';

  @override
  String get trackLanguageRussian => 'Russian';

  @override
  String get trackLanguageItalian => 'Italian';

  @override
  String get trackLanguageArabic => 'Arabic';

  @override
  String get trackLanguageThai => 'Thai';

  @override
  String get trackLanguageVietnamese => 'Vietnamese';

  @override
  String get trackMono => 'Mono';

  @override
  String get trackStereo => 'Stereo';

  @override
  String trackChannelCount(int count) {
    return '$count channels';
  }

  @override
  String get subtitles => 'Subtitles';

  @override
  String get subtitlesOff => 'Subtitles off';

  @override
  String get subtitlesAutomatic => 'Automatic';

  @override
  String get subtitleTrack => 'Subtitle';

  @override
  String get externalSubtitle => 'External subtitle';

  @override
  String get subtitleError => 'Could not switch subtitles.';

  @override
  String get selectEpisode => 'Select episode';

  @override
  String get nextEpisode => 'Next episode';

  @override
  String get playPlayback => 'Play';

  @override
  String get pausePlayback => 'Pause';

  @override
  String get mute => 'Mute';

  @override
  String get unmute => 'Unmute';

  @override
  String get enterFullscreen => 'Enter fullscreen';

  @override
  String get exitFullscreen => 'Exit fullscreen';

  @override
  String get playbackPosition => 'Playback position';

  @override
  String get playerBrightness => 'Brightness';

  @override
  String get playerVolume => 'Volume';

  @override
  String get playerAdjustmentError => 'Could not adjust playback settings.';

  @override
  String get subtitleStyle => 'Subtitle style';

  @override
  String get subtitleBackgroundOpacity => 'Background opacity';

  @override
  String get subtitleVerticalPosition => 'Vertical position';

  @override
  String get subtitleShadow => 'Text shadow';

  @override
  String get selected => 'Selected';

  @override
  String get action => 'Try it';

  @override
  String get success => 'Success';

  @override
  String get sampleText => 'Every frame, worth a closer look.';

  @override
  String get name => 'Name';

  @override
  String get email => 'Email';

  @override
  String get emailInvalid => 'Enter a valid email address.';

  @override
  String get submit => 'Submit';

  @override
  String get submitted => 'Form submitted';

  @override
  String get optionA => 'Design';

  @override
  String get optionB => 'Develop';

  @override
  String get optionC => 'Ship';

  @override
  String get openOverlay => 'Open overlay';

  @override
  String get close => 'Close';

  @override
  String get appearance => 'Appearance';

  @override
  String get fontSize => 'Font size';

  @override
  String get fontSizeSmall => 'Small';

  @override
  String get fontSizeStandard => 'Standard';

  @override
  String get fontSizeLarge => 'Large';

  @override
  String get fontSizePreview => 'Preview';

  @override
  String get theme => 'Theme';

  @override
  String get system => 'System';

  @override
  String get light => 'Light';

  @override
  String get dark => 'Dark';

  @override
  String get language => 'Language';

  @override
  String get compactSidebar => 'Compact sidebar';

  @override
  String get about => 'About Sakuga';

  @override
  String get version => 'Version';

  @override
  String get openSourceLicenses => 'Third-party notices';

  @override
  String get fonts => 'Font notice';

  @override
  String get fontNotice =>
      'This app uses the MiSans font. © Xiaomi Technology Co., Ltd. Used under the MiSans Font Intellectual Property License Agreement.';

  @override
  String get runtimeEnvironment => 'Runtime environment';

  @override
  String get operatingSystem => 'Operating system';

  @override
  String get systemVersion => 'System version';

  @override
  String get dartVersion => 'Dart version';

  @override
  String get buildMode => 'Build mode';

  @override
  String get buildModeDebug => 'Debug';

  @override
  String get buildModeProfile => 'Profile';

  @override
  String get buildModeRelease => 'Release';

  @override
  String get processorCount => 'Logical processors';

  @override
  String get windowSize => 'Window size (logical pixels)';

  @override
  String get devicePixelRatio => 'Device pixel ratio';

  @override
  String get systemLocale => 'System locale';

  @override
  String get appLocale => 'App language';

  @override
  String get linkError => 'Could not open the link.';

  @override
  String get networkDemo => 'Network playground';

  @override
  String get mockMode => 'Offline mock';

  @override
  String get liveMode => 'Live API';

  @override
  String get empty => 'Empty';

  @override
  String get timeout => 'Timeout';

  @override
  String get serverFailure => 'Server error';

  @override
  String get reload => 'Reload';

  @override
  String get emptyNetwork => 'The request succeeded with no items.';

  @override
  String get tasks => 'Tasks';

  @override
  String get network => 'Network';

  @override
  String get minimize => 'Minimize';

  @override
  String get maximize => 'Maximize';

  @override
  String get restore => 'Restore';

  @override
  String get notFound => 'Page not found';

  @override
  String get goHome => 'Go to overview';

  @override
  String get themeColor => 'Theme color';

  @override
  String get radiusScale => 'Corner radius scale';

  @override
  String get colorNeutral => 'Neutral';

  @override
  String get colorBlue => 'Blue';

  @override
  String get colorGreen => 'Green';

  @override
  String get colorViolet => 'Violet';

  @override
  String get colorOrange => 'Orange';

  @override
  String get colorRose => 'Rose';

  @override
  String get logs => 'Logs';

  @override
  String get searchLogs => 'Search logs…';

  @override
  String get pauseLogs => 'Pause';

  @override
  String get resumeLogs => 'Resume';

  @override
  String get autoScrollLogs => 'Auto-scroll';

  @override
  String get copyVisibleLogs => 'Copy results';

  @override
  String get copyLogEntry => 'Copy log entry';

  @override
  String get clearLogView => 'Clear view';

  @override
  String get noLiveLogs => 'No logs to display';

  @override
  String get logCopyError => 'Could not copy logs. Please try again.';

  @override
  String logEntryCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count entries',
      one: '1 entry',
    );
    return '$_temp0';
  }

  @override
  String get exportLogs => 'Export logs';

  @override
  String get exportingLogs => 'Exporting logs…';

  @override
  String get noLogsToExport => 'No logs available to export.';

  @override
  String get logsExported => 'Log archive saved.';

  @override
  String get logsShared => 'Log archive shared.';

  @override
  String get logShareOpened =>
      'Log sharing opened. Complete the export in the system share sheet.';

  @override
  String get logExportError =>
      'Could not export logs. Check available storage and try again.';

  @override
  String get playbackShortcuts => 'Playback shortcuts';

  @override
  String get playbackBuffer => 'Playback buffer';

  @override
  String get playbackBufferStandard => 'Standard';

  @override
  String get playbackBufferLarge => 'Large';

  @override
  String get playbackBufferExtraLarge => 'Extra large';

  @override
  String get seekBackwardSeconds => 'Backward seconds (←)';

  @override
  String get seekForwardSeconds => 'Forward seconds (→)';

  @override
  String seekStepperValue(int count) {
    return '$count s';
  }

  @override
  String get screenshotShortcut => 'Copy screenshot with subtitles';

  @override
  String get copyScreenshot => 'Copy screenshot with subtitles (S)';

  @override
  String get screenshotPreview => 'Screenshot preview';

  @override
  String get screenshotPreviewHint =>
      'Right-click or touch and hold the image to copy it if your browser allows it.';

  @override
  String get downloadScreenshot => 'Download PNG';

  @override
  String get screenshotCopied => 'Screenshot copied to clipboard.';

  @override
  String get screenshotFailed =>
      'Could not copy the screenshot. Please try again.';

  @override
  String get saveScreenshot => 'Save screenshot with subtitles to gallery (S)';

  @override
  String get saveScreenshotShortcut =>
      'Save screenshot with subtitles to gallery';

  @override
  String get screenshotSaved => 'Screenshot saved to gallery.';

  @override
  String get screenshotSaveFailed =>
      'Could not save the screenshot. Check storage permission and available space, then try again.';

  @override
  String get posterHoverEffect => 'Poster hover effect';

  @override
  String get posterHoverEffectNone => 'None';

  @override
  String get posterHoverEffectZoom => 'Zoom';

  @override
  String get posterHoverEffectLift => 'Lift';

  @override
  String get posterHoverEffectTilt => '3D tilt';

  @override
  String get posterHoverEffectTiltGloss => '3D gloss';

  @override
  String get posterHoverEffectGlow => 'Glow';

  @override
  String get posterHoverPreviewHint =>
      'Hover over the poster card to preview the effect';

  @override
  String get githubRepository => 'GitHub repository';

  @override
  String get aboutTagline => 'Cross-platform self-hosted media player';

  @override
  String get reportIssue => 'Report an issue';

  @override
  String get openSourceLicensesSubtitle =>
      'View third-party packages and licenses';

  @override
  String get playerStyle => 'Player style';

  @override
  String get playerStyleClassic => 'Classic';

  @override
  String get playerStyleFloatingGlass => 'Floating glass';

  @override
  String get playerStyleCinema => 'Cinema';

  @override
  String get playerStyleStudio => 'Studio';

  @override
  String get playerStyleSplitIsland => 'Split island';

  @override
  String get moreControls => 'More controls';

  @override
  String get seekBackward => 'Seek backward';

  @override
  String get seekForward => 'Seek forward';

  @override
  String get playerStats => 'Playback stats';

  @override
  String get playerStatsPlayMethod => 'Play method';

  @override
  String get playerStatsDirectPlay => 'Direct Play';

  @override
  String get playerStatsDirectStream => 'Direct Stream';

  @override
  String get playerStatsTranscode => 'Transcode';

  @override
  String get playerStatsVideo => 'Video';

  @override
  String get playerStatsAudio => 'Audio';

  @override
  String get playerStatsDecoder => 'Decoder';

  @override
  String get playerStatsSoftwareDecode => 'Software';

  @override
  String get playerStatsDroppedFrames => 'Dropped';

  @override
  String get playerStatsNetwork => 'Buffer';

  @override
  String get playerStatsShaders => 'Shaders';

  @override
  String get playerStatsShadersNone => 'Off';

  @override
  String get chapters => 'Chapters';

  @override
  String chapterNumber(int number) {
    return 'Chapter $number';
  }

  @override
  String get playbackSpeed => 'Playback speed';

  @override
  String get playbackSpeedNormal => 'Normal';

  @override
  String get longPressSpeed => 'Long-press speed';

  @override
  String get videoDisplayMode => 'Aspect ratio & zoom';

  @override
  String get videoDisplayFit => 'Fit';

  @override
  String get videoDisplayFitSubtitle => 'Original aspect ratio';

  @override
  String get videoDisplayCover => 'Fill (crop)';

  @override
  String get videoDisplayCoverSubtitle => 'Zoom to fill screen';

  @override
  String get videoDisplayStretch => 'Stretch';

  @override
  String get videoDisplayStretchSubtitle => 'Stretch to fill screen';

  @override
  String get videoDisplayRatio16x9 => '16:9';

  @override
  String get videoDisplayRatio4x3 => '4:3';

  @override
  String get videoDisplayRatio21x9 => '21:9';

  @override
  String get downloadAction => 'Download';

  @override
  String get downloadCached => 'Downloaded';

  @override
  String get downloadBatch => 'Batch download';

  @override
  String get downloadSeason => 'Download season';

  @override
  String get downloadEpisodesTitle => 'Download episodes';

  @override
  String get downloadSelectAll => 'Select season';

  @override
  String get downloadSelectUnwatched => 'Select unwatched';

  @override
  String get downloadClearSelection => 'Clear';

  @override
  String get downloadQualityLabel => 'Quality & stream';

  @override
  String get downloadQualityOriginal => 'Original direct';

  @override
  String get downloadQualityOriginalDesc =>
      'Keep all original audio & subtitle tracks';

  @override
  String downloadQualityTranscodeDesc(String bitrate) {
    return 'Progressive MP4 transcode · $bitrate';
  }

  @override
  String get downloadServerOriginalOnly =>
      'This server supports original direct caching only';

  @override
  String downloadEstimatedSummary(int count, String size) {
    return '$count selected · ~$size';
  }

  @override
  String downloadStorageAvailable(String size) {
    return '$size free';
  }

  @override
  String get downloadStorageInsufficient => 'Not enough free storage';

  @override
  String downloadStartCount(int count) {
    return 'Download ($count)';
  }

  @override
  String downloadQueuedToast(String quality) {
    return 'Added to downloads · $quality';
  }

  @override
  String get downloadTabCompleted => 'Downloaded';

  @override
  String get downloadTabQueue => 'Queue';

  @override
  String downloadUsedSpace(String size) {
    return 'Used $size';
  }

  @override
  String get downloadPauseAll => 'Pause all';

  @override
  String get downloadResumeAll => 'Resume all';

  @override
  String get downloadStatusQueued => 'Queued';

  @override
  String get downloadStatusPreparing => 'Preparing server transcode…';

  @override
  String get downloadStatusPaused => 'Paused';

  @override
  String get downloadStatusWaitingWifi => 'Waiting for Wi-Fi';

  @override
  String get downloadStatusFailed => 'Failed';

  @override
  String get downloadUseCellularTitle => 'On cellular network';

  @override
  String downloadUseCellularBody(String size) {
    return 'This download will use about $size of mobile data. Continue?';
  }

  @override
  String get downloadWaitForWifi => 'Wait for Wi-Fi';

  @override
  String get downloadUseCellularOnce => 'Download over cellular once';

  @override
  String get downloadManage => 'Manage';

  @override
  String get downloadDone => 'Done';

  @override
  String downloadDeleteSelected(String size) {
    return 'Delete selected ($size)';
  }

  @override
  String get downloadDeleteConfirmTitle => 'Delete downloads?';

  @override
  String downloadDeleteConfirmBody(int count, String size) {
    return 'Delete $count downloaded items and free $size?';
  }

  @override
  String downloadDeleteItemConfirmBody(String name, String size) {
    return 'Delete \"$name\" and free $size?';
  }

  @override
  String get downloadDeleteWatched => 'Clean watched episodes';

  @override
  String get downloadClearAll => 'Clear all downloads';

  @override
  String get downloadClearAllConfirm =>
      'Remove all offline downloads? This cannot be undone.';

  @override
  String get downloadOfflineBadge => 'Offline';

  @override
  String get downloadOfflineBanner =>
      'Offline · Only downloaded items can be played';

  @override
  String get downloadGoToDownloads => 'Downloads';

  @override
  String downloadSyncPendingBanner(int count) {
    return '$count offline progress updates pending sync';
  }

  @override
  String get downloadSyncRetry => 'Sync now';

  @override
  String get downloadNextNotCached => 'Next episode is not downloaded.';

  @override
  String get downloadSettingsTitle => 'Offline Downloads';

  @override
  String get downloadDefaultQuality => 'Default quality';

  @override
  String get downloadWifiOnly => 'Wi-Fi only';

  @override
  String get downloadWifiOnlyHelp =>
      'Automatically pause downloads on cellular networks';

  @override
  String get downloadMaxConcurrent => 'Concurrent downloads';

  @override
  String get downloadAutoClean => 'Auto-clean after watching';

  @override
  String get downloadAutoCleanOff => 'Off';

  @override
  String get downloadAutoCleanAfterWatched => 'Delete when watched';

  @override
  String get downloadAutoCleanKeepLatest3 =>
      'Keep latest 3 episodes per series';

  @override
  String downloadCachedCount(int count) {
    return '$count downloaded';
  }

  @override
  String get webdavAccountHelp =>
      'Leave username and password blank for anonymous access. The password is saved for WebDAV authentication (Basic / Digest); leave blank when editing to keep the saved password.';

  @override
  String get webdavRootFolder => 'Root';

  @override
  String get webdavParentFolder => 'Up';

  @override
  String get webdavEmptyFolder => 'No videos or subfolders in this directory';

  @override
  String get openlistAccountHelp =>
      'Leave username and password blank for guest access. Only the session token is saved; re-enter your password if the session expires.';

  @override
  String get openlistToken => 'Static Token';

  @override
  String get openlistTokenHelp =>
      'Copy the permanent token from OpenList / AList Settings → Other → Token to avoid token expiration.';

  @override
  String get metadataSettingsTitle => 'Online Metadata (WebDAV / OpenList)';

  @override
  String get metadataScrapingEnable => 'Enable metadata scraping';

  @override
  String get metadataScrapingEnableHelp =>
      'Off by default. Sends cleaned WebDAV folder/file names to Bangumi or TMDB to fetch posters and synopses. Local NFO and artwork always take priority.';

  @override
  String get metadataSourceMode => 'Source';

  @override
  String get metadataSourceAuto => 'Auto';

  @override
  String get metadataSourceBangumi => 'Bangumi';

  @override
  String get metadataSourceTmdb => 'TMDB';

  @override
  String get metadataConfigureSources => 'Tokens & proxy';

  @override
  String get metadataTmdbToken => 'TMDB API Key / Token (optional)';

  @override
  String get metadataTmdbTokenPlaceholder => 'Leave blank to use Bangumi only';

  @override
  String get metadataTmdbApiBaseUrl => 'TMDB API proxy URL (optional)';

  @override
  String get metadataTmdbImageBaseUrl => 'TMDB image proxy URL (optional)';

  @override
  String get metadataBangumiToken => 'Bangumi Access Token (optional)';

  @override
  String metadataCacheSummary(int entities, int bindings) {
    return '$entities titles · $bindings paths cached';
  }

  @override
  String get metadataClearCache => 'Clear cache';

  @override
  String get metadataClearCacheConfirm =>
      'Clear all locally cached online metadata?';

  @override
  String get metadataMatchAction => 'Fix match';

  @override
  String get metadataClearMatchAction => 'Clear match';

  @override
  String get metadataMatchDialogTitle => 'Match metadata';

  @override
  String get metadataMatchSearchPlaceholder => 'Search title';

  @override
  String get metadataMatchEmpty =>
      'No matching titles found. Try another keyword or source.';

  @override
  String get metadataMatchProviderAll => 'All';

  @override
  String get metadataMatchApplied => 'Metadata match updated';

  @override
  String get metadataMatchCleared => 'Match cleared; restored local info';

  @override
  String get directoryLibraries => 'Media library directories';

  @override
  String get directoryLibrariesHelp =>
      'No directories selected — defaults to the root directory (/).';

  @override
  String get directoryLibrariesSelect => 'Select directories';

  @override
  String get directoryLibrariesManage => 'Manage directories';

  @override
  String get directoryLibrariesPickerTitle => 'Select media directories';

  @override
  String get directoryLibrariesEmpty => 'No subdirectories in this folder';

  @override
  String directoryLibrariesSelectedCount(int count) {
    return '$count selected';
  }

  @override
  String get directoryLibrariesRenameTitle => 'Rename category';

  @override
  String get directoryLibrariesRenameHint => 'Leave blank to use folder name';

  @override
  String get directoryLibrariesRename => 'Rename';

  @override
  String get directoryLibrariesRemove => 'Remove';

  @override
  String get directoryLibrariesReorder => 'Drag to reorder';

  @override
  String get directoryLibrariesConfirm => 'Confirm';

  @override
  String get castAction => 'Cast';

  @override
  String get castToDevice => 'Cast to device';

  @override
  String get castSelectDevice => 'Select casting device';

  @override
  String get castSelectDeviceSubtitle =>
      'DLNA renderers on the same local network';

  @override
  String get castScanning => 'Scanning local network…';

  @override
  String get castNoDevices => 'No DLNA devices found';

  @override
  String get castNoDevicesHint =>
      'Make sure this device and your TV or player are on the same Wi-Fi network with DLNA enabled.';

  @override
  String get castPreparing => 'Preparing media';

  @override
  String get castBuffering => 'Buffering';

  @override
  String get castSeeking => 'Seeking';

  @override
  String get castSwitching => 'Switching';

  @override
  String get castReconnecting => 'Reconnecting';

  @override
  String get castRecovering => 'Trying compatibility mode';

  @override
  String get castRetry => 'Cast again';

  @override
  String get castCompatible => 'Compatibility mode';

  @override
  String get castNetwork => 'Device disconnected';

  @override
  String get castOtherMedia => 'Other media playing';

  @override
  String get castUnverified => 'Unverified media';

  @override
  String get castStartup => 'Playback timed out';

  @override
  String get castIncompatible => 'Cannot play media';

  @override
  String get castSeekFailed => 'Seek failed';

  @override
  String get castConnected => 'Connected';

  @override
  String get castPlaying => 'Casting';

  @override
  String get castPaused => 'Paused';

  @override
  String get castConnecting => 'Connecting…';

  @override
  String get castStopped => 'Stopped';

  @override
  String castDirectRoute(String server) {
    return 'Direct · $server';
  }

  @override
  String castRelayRoute(String ip) {
    return 'LAN relay · $ip';
  }

  @override
  String get castDirectBadge => 'Direct';

  @override
  String get castRelayBadge => 'Relay';

  @override
  String get castProgressAutoSync => 'Auto progress sync';

  @override
  String get castSwitchToLocal => 'Play on this device';

  @override
  String get castStop => 'Stop casting';

  @override
  String get castCollapse => 'Minimize remote';

  @override
  String get castExpand => 'Open remote';

  @override
  String get castDiagnostics => 'Playback diagnostics';

  @override
  String get castStatusLabel => 'Status';

  @override
  String get castMethod => 'Playback mode';

  @override
  String get castServerTranscode => 'Server transcode';

  @override
  String get castGatewayTranscode => 'Gateway transcode';

  @override
  String get castOriginal => 'Original stream';

  @override
  String get castRemux => 'Video copy · audio transcode';

  @override
  String get castVideoCodec => 'Video codec';

  @override
  String get castAudioCodec => 'Audio codec';

  @override
  String get castResolution => 'Resolution';

  @override
  String get castInputRate => 'Source bitrate';

  @override
  String get castOutputRate => 'Output bitrate';

  @override
  String get castEncoder => 'Video encoder';

  @override
  String get castSpeed => 'Encoding speed';

  @override
  String get castBurned => 'Burned in';

  @override
  String get castExternal => 'External';

  @override
  String get castFallbacks => 'Fallbacks';

  @override
  String get castDeviceLabel => 'Device';

  @override
  String get castRouteLabel => 'Stream route';

  @override
  String get castMediaHostLabel => 'Media host';

  @override
  String get castAudioTrackTitle => 'Audio track';

  @override
  String get castAudioTrackSubtitle =>
      'Switching resumes casting from the current position';

  @override
  String get castAudioTrackHint =>
      'Jellyfin / Emby can switch server audio tracks; direct file streams follow your TV\'s audio track selection.';

  @override
  String get castAudioDefault => 'Default';

  @override
  String get castSubtitleTitle => 'Subtitles';

  @override
  String get castSubtitleSubtitle =>
      'Sends external subtitle metadata to the DLNA renderer';

  @override
  String get castSubtitleHint =>
      'External SRT subtitles have the best TV compatibility; ASS styling depends on the receiving player.';

  @override
  String get castSubtitleOff => 'Off';

  @override
  String get castSubtitleNone => 'No external subtitles available';

  @override
  String get castAutoPlayNext => 'Auto-play next episode';

  @override
  String castFailed(String device) {
    return 'Failed to cast to $device';
  }

  @override
  String get castPreviousEpisode => 'Previous episode';

  @override
  String get castNextEpisode => 'Next episode';

  @override
  String get castSeekBack15 => 'Rewind 15s';

  @override
  String get castSeekForward15 => 'Forward 15s';

  @override
  String get castMute => 'Mute';

  @override
  String get castUnmute => 'Unmute';

  @override
  String get castVolumeUnsupported =>
      'Remote volume control is not supported by this device';

  @override
  String castSwitchedDevice(String device) {
    return 'Casting to $device';
  }

  @override
  String get syncSectionTitle => 'Gateway Sync';

  @override
  String get syncWebDevicesTitle => 'Connected Sync Devices';

  @override
  String get syncStatusConnected => 'Connected';

  @override
  String get syncStatusDisconnected => 'Not connected';

  @override
  String get syncStatusSyncing => 'Syncing…';

  @override
  String get syncConnectAction => 'Connect Gateway';

  @override
  String get syncNowAction => 'Sync Now';

  @override
  String get syncDisconnectAction => 'Disconnect';

  @override
  String get syncDevicesAction => 'Devices';

  @override
  String get syncDevicesTitle => 'Sync Devices';

  @override
  String get syncDevicesEmpty => 'No connected native devices';

  @override
  String get syncDeviceCurrent => 'This device';

  @override
  String get syncDeviceRevoke => 'Revoke';

  @override
  String syncDeviceRevoked(String device) {
    return 'Revoked $device';
  }

  @override
  String get syncConnectDialogTitle => 'Connect to Sakuga Gateway';

  @override
  String get syncGatewayUrlLabel => 'Gateway URL';

  @override
  String get syncGatewayUrlPlaceholder =>
      'https://sakuga.example.com or http://192.168.1.2:8080';

  @override
  String get syncSitePasswordLabel => 'Site password';

  @override
  String get syncDeviceNameLabel => 'Device name';

  @override
  String get syncConnectSubmit => 'Connect & Sync';

  @override
  String get syncConnecting => 'Connecting…';

  @override
  String get syncDisconnectTitle => 'Disconnect gateway sync?';

  @override
  String get syncDisconnectConfirm => 'Disconnect';

  @override
  String get syncServersToggle => 'Sync server profiles';

  @override
  String get syncCredentialsToggle => 'Sync login credentials';

  @override
  String get syncProgressToggle => 'Sync local playback progress';

  @override
  String get syncMetadataBindingsToggle => 'Sync manual metadata matches';

  @override
  String syncLastSyncedAt(String time) {
    return 'Last synced: $time';
  }

  @override
  String get syncNeverSynced => 'Not synced yet';

  @override
  String get syncErrorInvalidUrl => 'Invalid gateway URL';

  @override
  String get syncErrorInsecureHttp =>
      'HTTPS is required for public hosts; HTTP is allowed on LAN only';

  @override
  String get syncErrorAuth => 'Invalid site password or revoked sync token';

  @override
  String get syncErrorRateLimited => 'Too many requests; try again later';

  @override
  String get syncErrorNetwork => 'Cannot reach gateway; check URL or network';

  @override
  String get syncErrorTimeout => 'Gateway request timed out';

  @override
  String get syncErrorGeneric => 'Sync failed; try again later';

  @override
  String get syncDiscoverTitle => 'LAN Gateways';

  @override
  String get syncDiscoverScanning => 'Scanning LAN for gateways…';

  @override
  String get syncDiscoverEmpty =>
      'No LAN gateways found. Ensure you are on the same LAN, enable network_mode: host for Docker deployments, or enter the URL manually.';

  @override
  String get syncDiscoverRescan => 'Rescan';

  @override
  String get castTranscodeLabel => 'Transcoding';

  @override
  String get castFfmpegTitle => 'Local Cast Transcoding (FFmpeg)';

  @override
  String get castFfmpegDescription =>
      'Uses local FFmpeg/FFprobe to detect embedded tracks and burn in embedded or ASS/SSA subtitles when casting WebDAV, OpenList, or offline files.';

  @override
  String get castFfmpegEnable => 'Enable local FFmpeg transcoding';

  @override
  String get castFfmpegPathLabel => 'FFmpeg executable path';

  @override
  String get castFfmpegPathHint =>
      'Leave empty to auto-detect from system PATH';

  @override
  String get castFfmpegBrowse => 'Browse';

  @override
  String get castFfmpegRedetect => 'Detect';

  @override
  String get castFfmpegStatusChecking => 'Checking FFmpeg…';

  @override
  String castFfmpegStatusReady(String version, String encoder) {
    return 'Ready · $version · Encoder: $encoder';
  }

  @override
  String get castFfmpegStatusMissing =>
      'FFmpeg not found. Install FFmpeg or specify its path below.';

  @override
  String get externalLinks => 'Related Links';

  @override
  String get libraryScrapeMetadata => 'Scrape metadata';

  @override
  String get libraryScrapeMetadataCancel => 'Scraping metadata (tap to cancel)';

  @override
  String libraryScrapeDone(int matched, int total) {
    return 'Scrape complete: $matched / $total matched';
  }

  @override
  String get libraryScrapeCancelled => 'Metadata scraping cancelled';

  @override
  String get libraryScrapeFailed => 'Metadata scraping failed';

  @override
  String get libraryScrapeModeMissingTitle => 'Scrape missing only';

  @override
  String get libraryScrapeModeMissingDesc =>
      'Skip items that already have metadata and only fill missing or unmatched ones.';

  @override
  String get libraryScrapeModeFullTitle => 'Full rescrape';

  @override
  String get libraryScrapeModeFullDesc =>
      'Re-fetch metadata for all items while keeping manual matches.';

  @override
  String get libraryScrapeStartAction => 'Start Scraping';

  @override
  String get libraryScrapeScanning => 'Scanning library directories…';

  @override
  String libraryScrapeProgress(int completed, int total) {
    return 'Scraping $completed / $total';
  }

  @override
  String libraryScrapeStats(int matched, int skipped) {
    return 'Matched $matched · Skipped $skipped';
  }

  @override
  String libraryScrapeCurrentItem(String name) {
    return 'Processing: $name';
  }

  @override
  String get libraryScrapeRunInBackground => 'Run in background';

  @override
  String get libraryScrapeStopAction => 'Stop';

  @override
  String get libraryScrapeAgainAction => 'Scrape again';

  @override
  String get libraryScrapeSummaryEmpty =>
      'No scrapable items found in this library.';

  @override
  String get serverTypeLocal => 'Local Mount';

  @override
  String get serverLocalPathLabel => 'Local directory path';

  @override
  String get serverLocalPathHint => 'e.g. D:\\Anime or /media';

  @override
  String get serverLocalBrowseFolder => 'Choose folder';

  @override
  String get serverLocalGatewayBadge => 'Gateway';

  @override
  String get serverLocalGatewayHint =>
      'Only read-only directories inside the gateway SAKUGA_MEDIA_ROOTS allowlist can be mounted.';

  @override
  String get serverLocalGatewayDisabled =>
      'Local mount is disabled on this gateway. Set SAKUGA_MEDIA_ROOTS (e.g. /media) in Docker and mount your media directory read-only.';

  @override
  String get serverLocalGatewayRootsLabel => 'Allowed mount roots';

  @override
  String get serverLocalGatewayReadOnlyHint =>
      'This library is hosted on your connected Sakuga Gateway. Manage its path and folders from the gateway Web UI.';

  @override
  String get serverLocalNativeOnlyHint =>
      'Device-local mounts only work on this computer and are not synced across devices. Add them on your Docker gateway to share across devices.';

  @override
  String get metadataProxyUrl => 'HTTP proxy URL';

  @override
  String get metadataProxyUrlHint =>
      'Used only for scraping & artwork, e.g. http://127.0.0.1:7890';

  @override
  String get metadataProxyUrlInvalid =>
      'Invalid proxy URL; expected http://host:port';

  @override
  String get metadataTestSuccess => 'Connection succeeded';

  @override
  String get metadataTestFailed => 'Connection failed';

  @override
  String get skipIntro => 'Skip Intro';

  @override
  String get skipOutro => 'Skip Outro';

  @override
  String get skipRecap => 'Skip Recap';

  @override
  String get skipPreview => 'Skip Preview';

  @override
  String get skippedIntro => 'Intro skipped';

  @override
  String get skippedOutro => 'Outro skipped';

  @override
  String get skipUndo => 'Undo';

  @override
  String get skipIntroSetting => 'Skip intro';

  @override
  String get skipOutroSetting => 'Skip outro';

  @override
  String get skipBehaviorPrompt => 'Show button';

  @override
  String get skipBehaviorAuto => 'Auto skip';

  @override
  String get skipBehaviorOff => 'Off';

  @override
  String get autoPlayNextEpisode => 'Auto-play next episode';

  @override
  String get nextUpTitle => 'Up Next';

  @override
  String get nextUpPlayNow => 'Play now';

  @override
  String nextUpCountdown(int seconds) {
    return 'Playing in ${seconds}s';
  }

  @override
  String get seriesSkipRuleTitle => 'Intro & Outro Skip';

  @override
  String get seriesSkipIntroLabel => 'Intro duration (seconds)';

  @override
  String get seriesSkipOutroLabel => 'Outro lead time (seconds)';

  @override
  String get seriesSkipUseCurrent => 'Use current time';

  @override
  String get seriesSkipClear => 'Clear rule';

  @override
  String get seriesSkipSaved => 'Skip timings saved';

  @override
  String get checkForUpdates => 'Check for updates';

  @override
  String get updateChecking => 'Checking for updates…';

  @override
  String get updateUpToDate => 'You\'re up to date';

  @override
  String updateAvailable(String version) {
    return 'Update available: $version';
  }

  @override
  String get updateAvailableTitle => 'Update Available';

  @override
  String get updateCheckFailed => 'Failed to check for updates. Tap to retry';

  @override
  String get updateCheckIdleSubtitle => 'GitHub Releases';

  @override
  String get updateGoToDownload => 'Download';

  @override
  String get updateIgnoreVersion => 'Skip this version';

  @override
  String get updateRemindLater => 'Later';

  @override
  String get updateNoReleaseNotes => 'No release notes provided.';
}
