import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('zh'),
  ];

  /// No description provided for @webSignIn.
  ///
  /// In en, this message translates to:
  /// **'Sign in'**
  String get webSignIn;

  /// No description provided for @webSignInSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Enter the site password to access your media library.'**
  String get webSignInSubtitle;

  /// No description provided for @webSignOut.
  ///
  /// In en, this message translates to:
  /// **'Sign out'**
  String get webSignOut;

  /// No description provided for @webSitePassword.
  ///
  /// In en, this message translates to:
  /// **'Site password'**
  String get webSitePassword;

  /// No description provided for @webSignInRejected.
  ///
  /// In en, this message translates to:
  /// **'That site password was not accepted.'**
  String get webSignInRejected;

  /// No description provided for @webSignInRateLimited.
  ///
  /// In en, this message translates to:
  /// **'Too many attempts. Try again in a moment.'**
  String get webSignInRateLimited;

  /// No description provided for @webConnectionNotAllowed.
  ///
  /// In en, this message translates to:
  /// **'The gateway blocks this server address. Check the URL and the gateway’s network policy.'**
  String get webConnectionNotAllowed;

  /// No description provided for @webAuthorizeOriginTitle.
  ///
  /// In en, this message translates to:
  /// **'Allow this server origin?'**
  String get webAuthorizeOriginTitle;

  /// No description provided for @webAuthorizeOriginBody.
  ///
  /// In en, this message translates to:
  /// **'Allow the gateway to connect to this origin now and in the future. Continue only if you recognize and trust it.'**
  String get webAuthorizeOriginBody;

  /// No description provided for @webAuthorizeOriginAllow.
  ///
  /// In en, this message translates to:
  /// **'Allow origin'**
  String get webAuthorizeOriginAllow;

  /// No description provided for @webServerConflict.
  ///
  /// In en, this message translates to:
  /// **'The server settings changed. Reopen this editor and try again.'**
  String get webServerConflict;

  /// No description provided for @webSelectMediaUser.
  ///
  /// In en, this message translates to:
  /// **'Media user'**
  String get webSelectMediaUser;

  /// No description provided for @webTestForUsers.
  ///
  /// In en, this message translates to:
  /// **'Test the connection to choose a Jellyfin user.'**
  String get webTestForUsers;

  /// No description provided for @webUnsupportedPlayback.
  ///
  /// In en, this message translates to:
  /// **'Your browser cannot play this video format.'**
  String get webUnsupportedPlayback;

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'Sakuga'**
  String get appTitle;

  /// No description provided for @home.
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get home;

  /// No description provided for @library.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get library;

  /// No description provided for @backToLibrary.
  ///
  /// In en, this message translates to:
  /// **'Back to library'**
  String get backToLibrary;

  /// No description provided for @search.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get search;

  /// No description provided for @downloads.
  ///
  /// In en, this message translates to:
  /// **'Downloads'**
  String get downloads;

  /// No description provided for @noServer.
  ///
  /// In en, this message translates to:
  /// **'No server connected'**
  String get noServer;

  /// No description provided for @emptyLibrary.
  ///
  /// In en, this message translates to:
  /// **'No items'**
  String get emptyLibrary;

  /// No description provided for @emptySearch.
  ///
  /// In en, this message translates to:
  /// **'Search your library'**
  String get emptySearch;

  /// No description provided for @emptyDownloads.
  ///
  /// In en, this message translates to:
  /// **'No downloads'**
  String get emptyDownloads;

  /// No description provided for @servers.
  ///
  /// In en, this message translates to:
  /// **'Servers'**
  String get servers;

  /// No description provided for @addServer.
  ///
  /// In en, this message translates to:
  /// **'Add server'**
  String get addServer;

  /// No description provided for @editServer.
  ///
  /// In en, this message translates to:
  /// **'Edit server'**
  String get editServer;

  /// No description provided for @currentServer.
  ///
  /// In en, this message translates to:
  /// **'Current'**
  String get currentServer;

  /// No description provided for @switchServer.
  ///
  /// In en, this message translates to:
  /// **'Switch'**
  String get switchServer;

  /// No description provided for @switchServerTitle.
  ///
  /// In en, this message translates to:
  /// **'Switch server?'**
  String get switchServerTitle;

  /// No description provided for @switchServerBody.
  ///
  /// In en, this message translates to:
  /// **'Switch to {name}?'**
  String switchServerBody(String name);

  /// No description provided for @librarySwitchServer.
  ///
  /// In en, this message translates to:
  /// **'Switch server'**
  String get librarySwitchServer;

  /// No description provided for @serverName.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get serverName;

  /// No description provided for @serverUrl.
  ///
  /// In en, this message translates to:
  /// **'Server address'**
  String get serverUrl;

  /// No description provided for @secureConnection.
  ///
  /// In en, this message translates to:
  /// **'Secure connection'**
  String get secureConnection;

  /// No description provided for @serverType.
  ///
  /// In en, this message translates to:
  /// **'Server type'**
  String get serverType;

  /// No description provided for @serverTypeFnMovie.
  ///
  /// In en, this message translates to:
  /// **'fnOS Media'**
  String get serverTypeFnMovie;

  /// No description provided for @serverTypeUgreen.
  ///
  /// In en, this message translates to:
  /// **'UGREEN Theater'**
  String get serverTypeUgreen;

  /// No description provided for @ugreenFingerprint.
  ///
  /// In en, this message translates to:
  /// **'Certificate SHA-256 fingerprint (optional)'**
  String get ugreenFingerprint;

  /// No description provided for @ugreenFingerprintHelp.
  ///
  /// In en, this message translates to:
  /// **'HTTPS only. Verify self-signed certificates on a trusted network before entering the fingerprint. Leave blank for a system-trusted certificate.'**
  String get ugreenFingerprintHelp;

  /// No description provided for @ugreenFingerprintTitle.
  ///
  /// In en, this message translates to:
  /// **'Certificate SHA-256 fingerprint'**
  String get ugreenFingerprintTitle;

  /// No description provided for @ugreenFingerprintCopy.
  ///
  /// In en, this message translates to:
  /// **'Copy fingerprint'**
  String get ugreenFingerprintCopy;

  /// No description provided for @ugreenFingerprintCopyError.
  ///
  /// In en, this message translates to:
  /// **'Could not copy the fingerprint.'**
  String get ugreenFingerprintCopyError;

  /// No description provided for @ugreenFingerprintFetch.
  ///
  /// In en, this message translates to:
  /// **'Get fingerprint'**
  String get ugreenFingerprintFetch;

  /// No description provided for @ugreenFingerprintFetching.
  ///
  /// In en, this message translates to:
  /// **'Reading certificate…'**
  String get ugreenFingerprintFetching;

  /// No description provided for @ugreenFingerprintUnverified.
  ///
  /// In en, this message translates to:
  /// **'Unverified fingerprint. Compare it with the certificate from your trusted local network before using it.'**
  String get ugreenFingerprintUnverified;

  /// No description provided for @ugreenFingerprintUse.
  ///
  /// In en, this message translates to:
  /// **'Use fingerprint'**
  String get ugreenFingerprintUse;

  /// No description provided for @ugreenFingerprintFetchError.
  ///
  /// In en, this message translates to:
  /// **'Could not read the certificate. Check the address, HTTPS port, and network connection.'**
  String get ugreenFingerprintFetchError;

  /// No description provided for @ugreenFingerprintInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a 64-digit hexadecimal SHA-256 fingerprint, with or without colons.'**
  String get ugreenFingerprintInvalid;

  /// No description provided for @ugreenCertificateError.
  ///
  /// In en, this message translates to:
  /// **'Could not verify the UGREEN Theater certificate. Check the server address and fingerprint.'**
  String get ugreenCertificateError;

  /// No description provided for @ugreenAccountHelp.
  ///
  /// In en, this message translates to:
  /// **'Use the Theater media library account. The password is not saved; leave it blank if the account has no password.'**
  String get ugreenAccountHelp;

  /// No description provided for @ugreenRelogin.
  ///
  /// In en, this message translates to:
  /// **'Sign in again'**
  String get ugreenRelogin;

  /// No description provided for @serverAuthMethod.
  ///
  /// In en, this message translates to:
  /// **'Authentication method'**
  String get serverAuthMethod;

  /// No description provided for @serverAccountPassword.
  ///
  /// In en, this message translates to:
  /// **'Account/password'**
  String get serverAccountPassword;

  /// No description provided for @serverUsername.
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get serverUsername;

  /// No description provided for @serverPassword.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get serverPassword;

  /// No description provided for @serverUsernameRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter a username.'**
  String get serverUsernameRequired;

  /// No description provided for @serverPasswordHelp.
  ///
  /// In en, this message translates to:
  /// **'Your password is used only to sign in and is never saved. Leave it blank to keep an existing session.'**
  String get serverPasswordHelp;

  /// No description provided for @serverLoginRequired.
  ///
  /// In en, this message translates to:
  /// **'Sign-in failed or your session expired. Enter your password and save to sign in again.'**
  String get serverLoginRequired;

  /// No description provided for @apiKey.
  ///
  /// In en, this message translates to:
  /// **'API key'**
  String get apiKey;

  /// No description provided for @noApiKey.
  ///
  /// In en, this message translates to:
  /// **'Add an API key for this server.'**
  String get noApiKey;

  /// No description provided for @refresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get refresh;

  /// No description provided for @loadMore.
  ///
  /// In en, this message translates to:
  /// **'Load more'**
  String get loadMore;

  /// No description provided for @continueWatching.
  ///
  /// In en, this message translates to:
  /// **'Continue watching'**
  String get continueWatching;

  /// No description provided for @recentlyAdded.
  ///
  /// In en, this message translates to:
  /// **'Recently added'**
  String get recentlyAdded;

  /// No description provided for @searchHint.
  ///
  /// In en, this message translates to:
  /// **'Search movies and series'**
  String get searchHint;

  /// No description provided for @libraryFilters.
  ///
  /// In en, this message translates to:
  /// **'Filters'**
  String get libraryFilters;

  /// No description provided for @libraryProgress.
  ///
  /// In en, this message translates to:
  /// **'Progress'**
  String get libraryProgress;

  /// No description provided for @libraryUnwatched.
  ///
  /// In en, this message translates to:
  /// **'Unwatched'**
  String get libraryUnwatched;

  /// No description provided for @libraryWatched.
  ///
  /// In en, this message translates to:
  /// **'Watched'**
  String get libraryWatched;

  /// No description provided for @markAsPlayed.
  ///
  /// In en, this message translates to:
  /// **'Mark as played'**
  String get markAsPlayed;

  /// No description provided for @markAsPlayedConfirm.
  ///
  /// In en, this message translates to:
  /// **'Mark “{name}” as played?'**
  String markAsPlayedConfirm(String name);

  /// No description provided for @markAsUnplayed.
  ///
  /// In en, this message translates to:
  /// **'Mark as unplayed'**
  String get markAsUnplayed;

  /// No description provided for @markAsUnplayedConfirm.
  ///
  /// In en, this message translates to:
  /// **'Mark “{name}” as unplayed?'**
  String markAsUnplayedConfirm(String name);

  /// No description provided for @markUpToHerePlayed.
  ///
  /// In en, this message translates to:
  /// **'Mark up to here as played'**
  String get markUpToHerePlayed;

  /// No description provided for @markUpToHerePlayedConfirm.
  ///
  /// In en, this message translates to:
  /// **'Mark {count, plural, =1{1 episode} other{{count} episodes}} up to here as played?'**
  String markUpToHerePlayedConfirm(int count);

  /// No description provided for @libraryDuration.
  ///
  /// In en, this message translates to:
  /// **'{count} min'**
  String libraryDuration(int count);

  /// No description provided for @libraryYear.
  ///
  /// In en, this message translates to:
  /// **'Year'**
  String get libraryYear;

  /// No description provided for @librarySort.
  ///
  /// In en, this message translates to:
  /// **'Sort'**
  String get librarySort;

  /// No description provided for @librarySortName.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get librarySortName;

  /// No description provided for @librarySortNewest.
  ///
  /// In en, this message translates to:
  /// **'Recently added'**
  String get librarySortNewest;

  /// No description provided for @librarySortYear.
  ///
  /// In en, this message translates to:
  /// **'Release year'**
  String get librarySortYear;

  /// No description provided for @librarySortRating.
  ///
  /// In en, this message translates to:
  /// **'Rating'**
  String get librarySortRating;

  /// No description provided for @librarySortAscending.
  ///
  /// In en, this message translates to:
  /// **'Ascending'**
  String get librarySortAscending;

  /// No description provided for @librarySortDescending.
  ///
  /// In en, this message translates to:
  /// **'Descending'**
  String get librarySortDescending;

  /// No description provided for @librarySeasonCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 season} other{{count} seasons}}'**
  String librarySeasonCount(int count);

  /// No description provided for @libraryEpisodeCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 episode} other{{count} episodes}}'**
  String libraryEpisodeCount(int count);

  /// No description provided for @libraryYearsLoadError.
  ///
  /// In en, this message translates to:
  /// **'Could not load years. Try again'**
  String get libraryYearsLoadError;

  /// No description provided for @libraryMoreYears.
  ///
  /// In en, this message translates to:
  /// **'More years'**
  String get libraryMoreYears;

  /// No description provided for @libraryFewerYears.
  ///
  /// In en, this message translates to:
  /// **'Fewer years'**
  String get libraryFewerYears;

  /// No description provided for @genre.
  ///
  /// In en, this message translates to:
  /// **'Genre'**
  String get genre;

  /// No description provided for @allGenres.
  ///
  /// In en, this message translates to:
  /// **'All genres'**
  String get allGenres;

  /// No description provided for @genresLoadError.
  ///
  /// In en, this message translates to:
  /// **'Could not load genres. Try again'**
  String get genresLoadError;

  /// No description provided for @synopsis.
  ///
  /// In en, this message translates to:
  /// **'Synopsis'**
  String get synopsis;

  /// No description provided for @cast.
  ///
  /// In en, this message translates to:
  /// **'Cast'**
  String get cast;

  /// No description provided for @showCastAvatars.
  ///
  /// In en, this message translates to:
  /// **'Show cast and crew avatars'**
  String get showCastAvatars;

  /// No description provided for @seasons.
  ///
  /// In en, this message translates to:
  /// **'Seasons'**
  String get seasons;

  /// No description provided for @season.
  ///
  /// In en, this message translates to:
  /// **'Season'**
  String get season;

  /// No description provided for @specials.
  ///
  /// In en, this message translates to:
  /// **'Specials'**
  String get specials;

  /// No description provided for @seasonNumber.
  ///
  /// In en, this message translates to:
  /// **'Season {number}'**
  String seasonNumber(int number);

  /// No description provided for @episodeTitle.
  ///
  /// In en, this message translates to:
  /// **'{number}. {title}'**
  String episodeTitle(int number, String title);

  /// No description provided for @episodes.
  ///
  /// In en, this message translates to:
  /// **'Episodes'**
  String get episodes;

  /// No description provided for @studios.
  ///
  /// In en, this message translates to:
  /// **'Studio'**
  String get studios;

  /// No description provided for @playEpisodeNumber.
  ///
  /// In en, this message translates to:
  /// **'Episode {number}'**
  String playEpisodeNumber(int number);

  /// No description provided for @resumeEpisodeNumber.
  ///
  /// In en, this message translates to:
  /// **'Resume episode {number}'**
  String resumeEpisodeNumber(int number);

  /// No description provided for @playSeasonEpisode.
  ///
  /// In en, this message translates to:
  /// **'S{season} E{episode}'**
  String playSeasonEpisode(int season, int episode);

  /// No description provided for @resumeSeasonEpisode.
  ///
  /// In en, this message translates to:
  /// **'Resume S{season} E{episode}'**
  String resumeSeasonEpisode(int season, int episode);

  /// No description provided for @showMore.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get showMore;

  /// No description provided for @noItems.
  ///
  /// In en, this message translates to:
  /// **'No items'**
  String get noItems;

  /// No description provided for @testConnection.
  ///
  /// In en, this message translates to:
  /// **'Test'**
  String get testConnection;

  /// No description provided for @serverNameRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter a name.'**
  String get serverNameRequired;

  /// No description provided for @serverUrlInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid IP address or domain.'**
  String get serverUrlInvalid;

  /// No description provided for @serverUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Could not reach the server.'**
  String get serverUnreachable;

  /// No description provided for @noServers.
  ///
  /// In en, this message translates to:
  /// **'No servers'**
  String get noServers;

  /// No description provided for @serverConfigMenu.
  ///
  /// In en, this message translates to:
  /// **'Server configuration actions'**
  String get serverConfigMenu;

  /// No description provided for @serverImport.
  ///
  /// In en, this message translates to:
  /// **'Import server configuration'**
  String get serverImport;

  /// No description provided for @serverExport.
  ///
  /// In en, this message translates to:
  /// **'Export server configuration'**
  String get serverExport;

  /// No description provided for @serverImportAction.
  ///
  /// In en, this message translates to:
  /// **'Import'**
  String get serverImportAction;

  /// No description provided for @serverExportAction.
  ///
  /// In en, this message translates to:
  /// **'Export'**
  String get serverExportAction;

  /// No description provided for @serverExportCredentials.
  ///
  /// In en, this message translates to:
  /// **'Include login credentials'**
  String get serverExportCredentials;

  /// No description provided for @serverExportCredentialsWarning.
  ///
  /// In en, this message translates to:
  /// **'The JSON file will contain unencrypted API keys or login tokens. Store it securely.'**
  String get serverExportCredentialsWarning;

  /// No description provided for @serverExportSaved.
  ///
  /// In en, this message translates to:
  /// **'Server configuration saved.'**
  String get serverExportSaved;

  /// No description provided for @serverExportError.
  ///
  /// In en, this message translates to:
  /// **'Could not export the server configuration.'**
  String get serverExportError;

  /// No description provided for @serverImportInvalid.
  ///
  /// In en, this message translates to:
  /// **'Invalid, oversized, or unsupported server configuration file.'**
  String get serverImportInvalid;

  /// No description provided for @serverImportError.
  ///
  /// In en, this message translates to:
  /// **'Could not import the server configuration.'**
  String get serverImportError;

  /// No description provided for @serverImportNew.
  ///
  /// In en, this message translates to:
  /// **'To add: {count}'**
  String serverImportNew(int count);

  /// No description provided for @serverImportSkipped.
  ///
  /// In en, this message translates to:
  /// **'Duplicates to skip: {count}'**
  String serverImportSkipped(int count);

  /// No description provided for @serverImportDone.
  ///
  /// In en, this message translates to:
  /// **'Added: {added} · Skipped: {skipped}'**
  String serverImportDone(int added, int skipped);

  /// No description provided for @deleteServer.
  ///
  /// In en, this message translates to:
  /// **'Delete server?'**
  String get deleteServer;

  /// No description provided for @deleteServerBody.
  ///
  /// In en, this message translates to:
  /// **'This removes the saved server.'**
  String get deleteServerBody;

  /// No description provided for @connectedServer.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get connectedServer;

  /// No description provided for @authError.
  ///
  /// In en, this message translates to:
  /// **'Authentication expired or rejected. Edit the server in Settings to sign in again or update its API key.'**
  String get authError;

  /// No description provided for @permissionError.
  ///
  /// In en, this message translates to:
  /// **'This account does not have permission to access this resource.'**
  String get permissionError;

  /// No description provided for @overview.
  ///
  /// In en, this message translates to:
  /// **'Overview'**
  String get overview;

  /// No description provided for @components.
  ///
  /// In en, this message translates to:
  /// **'Components'**
  String get components;

  /// No description provided for @examples.
  ///
  /// In en, this message translates to:
  /// **'Examples'**
  String get examples;

  /// No description provided for @settings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// No description provided for @general.
  ///
  /// In en, this message translates to:
  /// **'General'**
  String get general;

  /// No description provided for @explore.
  ///
  /// In en, this message translates to:
  /// **'Explore components'**
  String get explore;

  /// No description provided for @openTasks.
  ///
  /// In en, this message translates to:
  /// **'Open task workspace'**
  String get openTasks;

  /// No description provided for @allTasks.
  ///
  /// In en, this message translates to:
  /// **'All tasks'**
  String get allTasks;

  /// No description provided for @completed.
  ///
  /// In en, this message translates to:
  /// **'Completed'**
  String get completed;

  /// No description provided for @pending.
  ///
  /// In en, this message translates to:
  /// **'In progress'**
  String get pending;

  /// No description provided for @taskWorkspace.
  ///
  /// In en, this message translates to:
  /// **'Task workspace'**
  String get taskWorkspace;

  /// No description provided for @newTask.
  ///
  /// In en, this message translates to:
  /// **'New task'**
  String get newTask;

  /// No description provided for @editTask.
  ///
  /// In en, this message translates to:
  /// **'Edit task'**
  String get editTask;

  /// No description provided for @title.
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get title;

  /// No description provided for @description.
  ///
  /// In en, this message translates to:
  /// **'Description'**
  String get description;

  /// No description provided for @dueDate.
  ///
  /// In en, this message translates to:
  /// **'Due date'**
  String get dueDate;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @saving.
  ///
  /// In en, this message translates to:
  /// **'Saving…'**
  String get saving;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// No description provided for @edit.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get edit;

  /// No description provided for @requiredTitle.
  ///
  /// In en, this message translates to:
  /// **'Enter a title.'**
  String get requiredTitle;

  /// No description provided for @searchTasks.
  ///
  /// In en, this message translates to:
  /// **'Search tasks…'**
  String get searchTasks;

  /// No description provided for @emptyTasks.
  ///
  /// In en, this message translates to:
  /// **'No tasks yet'**
  String get emptyTasks;

  /// No description provided for @noResults.
  ///
  /// In en, this message translates to:
  /// **'No matching results'**
  String get noResults;

  /// No description provided for @clearFilters.
  ///
  /// In en, this message translates to:
  /// **'Clear filters'**
  String get clearFilters;

  /// No description provided for @deleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete this task?'**
  String get deleteTitle;

  /// No description provided for @deleteBody.
  ///
  /// In en, this message translates to:
  /// **'This task will be removed from this device.'**
  String get deleteBody;

  /// No description provided for @noDate.
  ///
  /// In en, this message translates to:
  /// **'No due date'**
  String get noDate;

  /// No description provided for @errorTitle.
  ///
  /// In en, this message translates to:
  /// **'Something needs attention'**
  String get errorTitle;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get retry;

  /// No description provided for @storageError.
  ///
  /// In en, this message translates to:
  /// **'Could not save or read local data. Your current input is preserved. Please try again.'**
  String get storageError;

  /// No description provided for @networkError.
  ///
  /// In en, this message translates to:
  /// **'Connection failed. Check your network and try again.'**
  String get networkError;

  /// No description provided for @timeoutError.
  ///
  /// In en, this message translates to:
  /// **'The request timed out. Please try again.'**
  String get timeoutError;

  /// No description provided for @serverError.
  ///
  /// In en, this message translates to:
  /// **'The server returned an error. Please try again.'**
  String get serverError;

  /// No description provided for @invalidDataError.
  ///
  /// In en, this message translates to:
  /// **'The response or configuration is invalid.'**
  String get invalidDataError;

  /// No description provided for @cancelledError.
  ///
  /// In en, this message translates to:
  /// **'Request cancelled.'**
  String get cancelledError;

  /// No description provided for @searchComponents.
  ///
  /// In en, this message translates to:
  /// **'Search components…'**
  String get searchComponents;

  /// No description provided for @all.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get all;

  /// No description provided for @basic.
  ///
  /// In en, this message translates to:
  /// **'Essentials'**
  String get basic;

  /// No description provided for @input.
  ///
  /// In en, this message translates to:
  /// **'Forms'**
  String get input;

  /// No description provided for @content.
  ///
  /// In en, this message translates to:
  /// **'Content'**
  String get content;

  /// No description provided for @navigation.
  ///
  /// In en, this message translates to:
  /// **'Navigation'**
  String get navigation;

  /// No description provided for @feedback.
  ///
  /// In en, this message translates to:
  /// **'Feedback'**
  String get feedback;

  /// No description provided for @preview.
  ///
  /// In en, this message translates to:
  /// **'Live preview'**
  String get preview;

  /// No description provided for @source.
  ///
  /// In en, this message translates to:
  /// **'Source code'**
  String get source;

  /// No description provided for @copyCode.
  ///
  /// In en, this message translates to:
  /// **'Copy code'**
  String get copyCode;

  /// No description provided for @copied.
  ///
  /// In en, this message translates to:
  /// **'Copied to clipboard'**
  String get copied;

  /// No description provided for @documentation.
  ///
  /// In en, this message translates to:
  /// **'Documentation'**
  String get documentation;

  /// No description provided for @back.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get back;

  /// No description provided for @defaultState.
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get defaultState;

  /// No description provided for @disabled.
  ///
  /// In en, this message translates to:
  /// **'Disabled'**
  String get disabled;

  /// No description provided for @loading.
  ///
  /// In en, this message translates to:
  /// **'Loading…'**
  String get loading;

  /// No description provided for @playbackError.
  ///
  /// In en, this message translates to:
  /// **'Unable to play this video.'**
  String get playbackError;

  /// No description provided for @superResolution.
  ///
  /// In en, this message translates to:
  /// **'Video super resolution'**
  String get superResolution;

  /// No description provided for @gpuSystemUsage.
  ///
  /// In en, this message translates to:
  /// **'System GPU usage'**
  String get gpuSystemUsage;

  /// No description provided for @superResolutionOff.
  ///
  /// In en, this message translates to:
  /// **'Super resolution off'**
  String get superResolutionOff;

  /// No description provided for @superResolutionEfficiency.
  ///
  /// In en, this message translates to:
  /// **'Anime4K · Efficiency'**
  String get superResolutionEfficiency;

  /// No description provided for @superResolutionQuality.
  ///
  /// In en, this message translates to:
  /// **'Anime4K · Quality'**
  String get superResolutionQuality;

  /// No description provided for @superResolutionArtCnnEfficiency.
  ///
  /// In en, this message translates to:
  /// **'ArtCNN · Efficiency'**
  String get superResolutionArtCnnEfficiency;

  /// No description provided for @superResolutionArtCnnQuality.
  ///
  /// In en, this message translates to:
  /// **'ArtCNN · Quality'**
  String get superResolutionArtCnnQuality;

  /// No description provided for @superResolutionFsrcnnxEfficiency.
  ///
  /// In en, this message translates to:
  /// **'FSRCNNX · Efficiency'**
  String get superResolutionFsrcnnxEfficiency;

  /// No description provided for @superResolutionFsrcnnxQuality.
  ///
  /// In en, this message translates to:
  /// **'FSRCNNX · Quality'**
  String get superResolutionFsrcnnxQuality;

  /// No description provided for @superResolutionAnime4kEfficiencySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Sharp anime · Low load'**
  String get superResolutionAnime4kEfficiencySubtitle;

  /// No description provided for @superResolutionAnime4kQualitySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Sharp anime · High load'**
  String get superResolutionAnime4kQualitySubtitle;

  /// No description provided for @superResolutionArtCnnEfficiencySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Natural anime · C4F16'**
  String get superResolutionArtCnnEfficiencySubtitle;

  /// No description provided for @superResolutionArtCnnQualitySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Natural anime · C4F32'**
  String get superResolutionArtCnnQualitySubtitle;

  /// No description provided for @superResolutionFsrcnnxEfficiencySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Live-action & general · 8-0-4-1'**
  String get superResolutionFsrcnnxEfficiencySubtitle;

  /// No description provided for @superResolutionFsrcnnxQualitySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Live-action & general · 16-0-4-1'**
  String get superResolutionFsrcnnxQualitySubtitle;

  /// No description provided for @superResolutionEfficiencyActive.
  ///
  /// In en, this message translates to:
  /// **'Anime4K · Eff'**
  String get superResolutionEfficiencyActive;

  /// No description provided for @superResolutionQualityActive.
  ///
  /// In en, this message translates to:
  /// **'Anime4K · HQ'**
  String get superResolutionQualityActive;

  /// No description provided for @superResolutionArtCnnEfficiencyActive.
  ///
  /// In en, this message translates to:
  /// **'ArtCNN · Eff'**
  String get superResolutionArtCnnEfficiencyActive;

  /// No description provided for @superResolutionArtCnnQualityActive.
  ///
  /// In en, this message translates to:
  /// **'ArtCNN · HQ'**
  String get superResolutionArtCnnQualityActive;

  /// No description provided for @superResolutionFsrcnnxEfficiencyActive.
  ///
  /// In en, this message translates to:
  /// **'FSRCNNX · Eff'**
  String get superResolutionFsrcnnxEfficiencyActive;

  /// No description provided for @superResolutionFsrcnnxQualityActive.
  ///
  /// In en, this message translates to:
  /// **'FSRCNNX · HQ'**
  String get superResolutionFsrcnnxQualityActive;

  /// No description provided for @superResolutionWebGpuEfficiencySubtitle.
  ///
  /// In en, this message translates to:
  /// **'WebGPU · Anime4K light'**
  String get superResolutionWebGpuEfficiencySubtitle;

  /// No description provided for @superResolutionWebGpuQualitySubtitle.
  ///
  /// In en, this message translates to:
  /// **'WebGPU · Anime4K high quality'**
  String get superResolutionWebGpuQualitySubtitle;

  /// No description provided for @superResolutionEnabled.
  ///
  /// In en, this message translates to:
  /// **'Super resolution enabled'**
  String get superResolutionEnabled;

  /// No description provided for @superResolutionSwitched.
  ///
  /// In en, this message translates to:
  /// **'Super resolution switched'**
  String get superResolutionSwitched;

  /// No description provided for @superResolutionDisabled.
  ///
  /// In en, this message translates to:
  /// **'Super resolution off'**
  String get superResolutionDisabled;

  /// No description provided for @superResolutionOriginalQuality.
  ///
  /// In en, this message translates to:
  /// **'Original quality restored'**
  String get superResolutionOriginalQuality;

  /// No description provided for @superResolutionError.
  ///
  /// In en, this message translates to:
  /// **'Could not change super resolution mode.'**
  String get superResolutionError;

  /// No description provided for @audioTracks.
  ///
  /// In en, this message translates to:
  /// **'Audio tracks'**
  String get audioTracks;

  /// No description provided for @audioTrack.
  ///
  /// In en, this message translates to:
  /// **'Audio track'**
  String get audioTrack;

  /// No description provided for @audioAutomatic.
  ///
  /// In en, this message translates to:
  /// **'Automatic'**
  String get audioAutomatic;

  /// No description provided for @audioOff.
  ///
  /// In en, this message translates to:
  /// **'Audio off'**
  String get audioOff;

  /// No description provided for @noAudioTracks.
  ///
  /// In en, this message translates to:
  /// **'No audio tracks'**
  String get noAudioTracks;

  /// No description provided for @audioTrackError.
  ///
  /// In en, this message translates to:
  /// **'Could not switch audio tracks.'**
  String get audioTrackError;

  /// No description provided for @playbackQuality.
  ///
  /// In en, this message translates to:
  /// **'Playback quality'**
  String get playbackQuality;

  /// No description provided for @playbackQualityMaximum.
  ///
  /// In en, this message translates to:
  /// **'Maximum'**
  String get playbackQualityMaximum;

  /// No description provided for @trackLanguageChinese.
  ///
  /// In en, this message translates to:
  /// **'Chinese'**
  String get trackLanguageChinese;

  /// No description provided for @trackLanguageChineseSimplified.
  ///
  /// In en, this message translates to:
  /// **'Chinese (Simplified)'**
  String get trackLanguageChineseSimplified;

  /// No description provided for @trackLanguageChineseTraditional.
  ///
  /// In en, this message translates to:
  /// **'Chinese (Traditional)'**
  String get trackLanguageChineseTraditional;

  /// No description provided for @trackLanguageJapanese.
  ///
  /// In en, this message translates to:
  /// **'Japanese'**
  String get trackLanguageJapanese;

  /// No description provided for @trackLanguageEnglish.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get trackLanguageEnglish;

  /// No description provided for @trackLanguageKorean.
  ///
  /// In en, this message translates to:
  /// **'Korean'**
  String get trackLanguageKorean;

  /// No description provided for @trackLanguageCantonese.
  ///
  /// In en, this message translates to:
  /// **'Cantonese'**
  String get trackLanguageCantonese;

  /// No description provided for @trackLanguageFrench.
  ///
  /// In en, this message translates to:
  /// **'French'**
  String get trackLanguageFrench;

  /// No description provided for @trackLanguageGerman.
  ///
  /// In en, this message translates to:
  /// **'German'**
  String get trackLanguageGerman;

  /// No description provided for @trackLanguageSpanish.
  ///
  /// In en, this message translates to:
  /// **'Spanish'**
  String get trackLanguageSpanish;

  /// No description provided for @trackLanguagePortuguese.
  ///
  /// In en, this message translates to:
  /// **'Portuguese'**
  String get trackLanguagePortuguese;

  /// No description provided for @trackLanguageRussian.
  ///
  /// In en, this message translates to:
  /// **'Russian'**
  String get trackLanguageRussian;

  /// No description provided for @trackLanguageItalian.
  ///
  /// In en, this message translates to:
  /// **'Italian'**
  String get trackLanguageItalian;

  /// No description provided for @trackLanguageArabic.
  ///
  /// In en, this message translates to:
  /// **'Arabic'**
  String get trackLanguageArabic;

  /// No description provided for @trackLanguageThai.
  ///
  /// In en, this message translates to:
  /// **'Thai'**
  String get trackLanguageThai;

  /// No description provided for @trackLanguageVietnamese.
  ///
  /// In en, this message translates to:
  /// **'Vietnamese'**
  String get trackLanguageVietnamese;

  /// No description provided for @trackMono.
  ///
  /// In en, this message translates to:
  /// **'Mono'**
  String get trackMono;

  /// No description provided for @trackStereo.
  ///
  /// In en, this message translates to:
  /// **'Stereo'**
  String get trackStereo;

  /// No description provided for @trackChannelCount.
  ///
  /// In en, this message translates to:
  /// **'{count} channels'**
  String trackChannelCount(int count);

  /// No description provided for @subtitles.
  ///
  /// In en, this message translates to:
  /// **'Subtitles'**
  String get subtitles;

  /// No description provided for @subtitlesOff.
  ///
  /// In en, this message translates to:
  /// **'Subtitles off'**
  String get subtitlesOff;

  /// No description provided for @subtitlesAutomatic.
  ///
  /// In en, this message translates to:
  /// **'Automatic'**
  String get subtitlesAutomatic;

  /// No description provided for @subtitleTrack.
  ///
  /// In en, this message translates to:
  /// **'Subtitle'**
  String get subtitleTrack;

  /// No description provided for @externalSubtitle.
  ///
  /// In en, this message translates to:
  /// **'External subtitle'**
  String get externalSubtitle;

  /// No description provided for @subtitleError.
  ///
  /// In en, this message translates to:
  /// **'Could not switch subtitles.'**
  String get subtitleError;

  /// No description provided for @selectEpisode.
  ///
  /// In en, this message translates to:
  /// **'Select episode'**
  String get selectEpisode;

  /// No description provided for @nextEpisode.
  ///
  /// In en, this message translates to:
  /// **'Next episode'**
  String get nextEpisode;

  /// No description provided for @playPlayback.
  ///
  /// In en, this message translates to:
  /// **'Play'**
  String get playPlayback;

  /// No description provided for @pausePlayback.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get pausePlayback;

  /// No description provided for @mute.
  ///
  /// In en, this message translates to:
  /// **'Mute'**
  String get mute;

  /// No description provided for @unmute.
  ///
  /// In en, this message translates to:
  /// **'Unmute'**
  String get unmute;

  /// No description provided for @enterFullscreen.
  ///
  /// In en, this message translates to:
  /// **'Enter fullscreen'**
  String get enterFullscreen;

  /// No description provided for @exitFullscreen.
  ///
  /// In en, this message translates to:
  /// **'Exit fullscreen'**
  String get exitFullscreen;

  /// No description provided for @playbackPosition.
  ///
  /// In en, this message translates to:
  /// **'Playback position'**
  String get playbackPosition;

  /// No description provided for @playerBrightness.
  ///
  /// In en, this message translates to:
  /// **'Brightness'**
  String get playerBrightness;

  /// No description provided for @playerVolume.
  ///
  /// In en, this message translates to:
  /// **'Volume'**
  String get playerVolume;

  /// No description provided for @playerAdjustmentError.
  ///
  /// In en, this message translates to:
  /// **'Could not adjust playback settings.'**
  String get playerAdjustmentError;

  /// No description provided for @subtitleStyle.
  ///
  /// In en, this message translates to:
  /// **'Subtitle style'**
  String get subtitleStyle;

  /// No description provided for @subtitleBackgroundOpacity.
  ///
  /// In en, this message translates to:
  /// **'Background opacity'**
  String get subtitleBackgroundOpacity;

  /// No description provided for @subtitleVerticalPosition.
  ///
  /// In en, this message translates to:
  /// **'Vertical position'**
  String get subtitleVerticalPosition;

  /// No description provided for @subtitleShadow.
  ///
  /// In en, this message translates to:
  /// **'Text shadow'**
  String get subtitleShadow;

  /// No description provided for @selected.
  ///
  /// In en, this message translates to:
  /// **'Selected'**
  String get selected;

  /// No description provided for @action.
  ///
  /// In en, this message translates to:
  /// **'Try it'**
  String get action;

  /// No description provided for @success.
  ///
  /// In en, this message translates to:
  /// **'Success'**
  String get success;

  /// No description provided for @sampleText.
  ///
  /// In en, this message translates to:
  /// **'Every frame, worth a closer look.'**
  String get sampleText;

  /// No description provided for @name.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get name;

  /// No description provided for @email.
  ///
  /// In en, this message translates to:
  /// **'Email'**
  String get email;

  /// No description provided for @emailInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid email address.'**
  String get emailInvalid;

  /// No description provided for @submit.
  ///
  /// In en, this message translates to:
  /// **'Submit'**
  String get submit;

  /// No description provided for @submitted.
  ///
  /// In en, this message translates to:
  /// **'Form submitted'**
  String get submitted;

  /// No description provided for @optionA.
  ///
  /// In en, this message translates to:
  /// **'Design'**
  String get optionA;

  /// No description provided for @optionB.
  ///
  /// In en, this message translates to:
  /// **'Develop'**
  String get optionB;

  /// No description provided for @optionC.
  ///
  /// In en, this message translates to:
  /// **'Ship'**
  String get optionC;

  /// No description provided for @openOverlay.
  ///
  /// In en, this message translates to:
  /// **'Open overlay'**
  String get openOverlay;

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @appearance.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get appearance;

  /// No description provided for @fontSize.
  ///
  /// In en, this message translates to:
  /// **'Font size'**
  String get fontSize;

  /// No description provided for @fontSizeSmall.
  ///
  /// In en, this message translates to:
  /// **'Small'**
  String get fontSizeSmall;

  /// No description provided for @fontSizeStandard.
  ///
  /// In en, this message translates to:
  /// **'Standard'**
  String get fontSizeStandard;

  /// No description provided for @fontSizeLarge.
  ///
  /// In en, this message translates to:
  /// **'Large'**
  String get fontSizeLarge;

  /// No description provided for @fontSizePreview.
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get fontSizePreview;

  /// No description provided for @theme.
  ///
  /// In en, this message translates to:
  /// **'Theme'**
  String get theme;

  /// No description provided for @system.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get system;

  /// No description provided for @light.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get light;

  /// No description provided for @dark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get dark;

  /// No description provided for @language.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get language;

  /// No description provided for @compactSidebar.
  ///
  /// In en, this message translates to:
  /// **'Compact sidebar'**
  String get compactSidebar;

  /// No description provided for @about.
  ///
  /// In en, this message translates to:
  /// **'About Sakuga'**
  String get about;

  /// No description provided for @version.
  ///
  /// In en, this message translates to:
  /// **'Version'**
  String get version;

  /// No description provided for @openSourceLicenses.
  ///
  /// In en, this message translates to:
  /// **'Third-party notices'**
  String get openSourceLicenses;

  /// No description provided for @fonts.
  ///
  /// In en, this message translates to:
  /// **'Font notice'**
  String get fonts;

  /// No description provided for @fontNotice.
  ///
  /// In en, this message translates to:
  /// **'This app uses the MiSans font. © Xiaomi Technology Co., Ltd. Used under the MiSans Font Intellectual Property License Agreement.'**
  String get fontNotice;

  /// No description provided for @runtimeEnvironment.
  ///
  /// In en, this message translates to:
  /// **'Runtime environment'**
  String get runtimeEnvironment;

  /// No description provided for @operatingSystem.
  ///
  /// In en, this message translates to:
  /// **'Operating system'**
  String get operatingSystem;

  /// No description provided for @systemVersion.
  ///
  /// In en, this message translates to:
  /// **'System version'**
  String get systemVersion;

  /// No description provided for @dartVersion.
  ///
  /// In en, this message translates to:
  /// **'Dart version'**
  String get dartVersion;

  /// No description provided for @buildMode.
  ///
  /// In en, this message translates to:
  /// **'Build mode'**
  String get buildMode;

  /// No description provided for @buildModeDebug.
  ///
  /// In en, this message translates to:
  /// **'Debug'**
  String get buildModeDebug;

  /// No description provided for @buildModeProfile.
  ///
  /// In en, this message translates to:
  /// **'Profile'**
  String get buildModeProfile;

  /// No description provided for @buildModeRelease.
  ///
  /// In en, this message translates to:
  /// **'Release'**
  String get buildModeRelease;

  /// No description provided for @processorCount.
  ///
  /// In en, this message translates to:
  /// **'Logical processors'**
  String get processorCount;

  /// No description provided for @windowSize.
  ///
  /// In en, this message translates to:
  /// **'Window size (logical pixels)'**
  String get windowSize;

  /// No description provided for @devicePixelRatio.
  ///
  /// In en, this message translates to:
  /// **'Device pixel ratio'**
  String get devicePixelRatio;

  /// No description provided for @systemLocale.
  ///
  /// In en, this message translates to:
  /// **'System locale'**
  String get systemLocale;

  /// No description provided for @appLocale.
  ///
  /// In en, this message translates to:
  /// **'App language'**
  String get appLocale;

  /// No description provided for @linkError.
  ///
  /// In en, this message translates to:
  /// **'Could not open the link.'**
  String get linkError;

  /// No description provided for @networkDemo.
  ///
  /// In en, this message translates to:
  /// **'Network playground'**
  String get networkDemo;

  /// No description provided for @mockMode.
  ///
  /// In en, this message translates to:
  /// **'Offline mock'**
  String get mockMode;

  /// No description provided for @liveMode.
  ///
  /// In en, this message translates to:
  /// **'Live API'**
  String get liveMode;

  /// No description provided for @empty.
  ///
  /// In en, this message translates to:
  /// **'Empty'**
  String get empty;

  /// No description provided for @timeout.
  ///
  /// In en, this message translates to:
  /// **'Timeout'**
  String get timeout;

  /// No description provided for @serverFailure.
  ///
  /// In en, this message translates to:
  /// **'Server error'**
  String get serverFailure;

  /// No description provided for @reload.
  ///
  /// In en, this message translates to:
  /// **'Reload'**
  String get reload;

  /// No description provided for @emptyNetwork.
  ///
  /// In en, this message translates to:
  /// **'The request succeeded with no items.'**
  String get emptyNetwork;

  /// No description provided for @tasks.
  ///
  /// In en, this message translates to:
  /// **'Tasks'**
  String get tasks;

  /// No description provided for @network.
  ///
  /// In en, this message translates to:
  /// **'Network'**
  String get network;

  /// No description provided for @minimize.
  ///
  /// In en, this message translates to:
  /// **'Minimize'**
  String get minimize;

  /// No description provided for @maximize.
  ///
  /// In en, this message translates to:
  /// **'Maximize'**
  String get maximize;

  /// No description provided for @restore.
  ///
  /// In en, this message translates to:
  /// **'Restore'**
  String get restore;

  /// No description provided for @notFound.
  ///
  /// In en, this message translates to:
  /// **'Page not found'**
  String get notFound;

  /// No description provided for @goHome.
  ///
  /// In en, this message translates to:
  /// **'Go to overview'**
  String get goHome;

  /// No description provided for @themeColor.
  ///
  /// In en, this message translates to:
  /// **'Theme color'**
  String get themeColor;

  /// No description provided for @radiusScale.
  ///
  /// In en, this message translates to:
  /// **'Corner radius scale'**
  String get radiusScale;

  /// No description provided for @colorNeutral.
  ///
  /// In en, this message translates to:
  /// **'Neutral'**
  String get colorNeutral;

  /// No description provided for @colorBlue.
  ///
  /// In en, this message translates to:
  /// **'Blue'**
  String get colorBlue;

  /// No description provided for @colorGreen.
  ///
  /// In en, this message translates to:
  /// **'Green'**
  String get colorGreen;

  /// No description provided for @colorViolet.
  ///
  /// In en, this message translates to:
  /// **'Violet'**
  String get colorViolet;

  /// No description provided for @colorOrange.
  ///
  /// In en, this message translates to:
  /// **'Orange'**
  String get colorOrange;

  /// No description provided for @colorRose.
  ///
  /// In en, this message translates to:
  /// **'Rose'**
  String get colorRose;

  /// No description provided for @logs.
  ///
  /// In en, this message translates to:
  /// **'Logs'**
  String get logs;

  /// No description provided for @searchLogs.
  ///
  /// In en, this message translates to:
  /// **'Search logs…'**
  String get searchLogs;

  /// No description provided for @pauseLogs.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get pauseLogs;

  /// No description provided for @resumeLogs.
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get resumeLogs;

  /// No description provided for @autoScrollLogs.
  ///
  /// In en, this message translates to:
  /// **'Auto-scroll'**
  String get autoScrollLogs;

  /// No description provided for @copyVisibleLogs.
  ///
  /// In en, this message translates to:
  /// **'Copy results'**
  String get copyVisibleLogs;

  /// No description provided for @copyLogEntry.
  ///
  /// In en, this message translates to:
  /// **'Copy log entry'**
  String get copyLogEntry;

  /// No description provided for @clearLogView.
  ///
  /// In en, this message translates to:
  /// **'Clear view'**
  String get clearLogView;

  /// No description provided for @noLiveLogs.
  ///
  /// In en, this message translates to:
  /// **'No logs to display'**
  String get noLiveLogs;

  /// No description provided for @logCopyError.
  ///
  /// In en, this message translates to:
  /// **'Could not copy logs. Please try again.'**
  String get logCopyError;

  /// No description provided for @logEntryCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 entry} other{{count} entries}}'**
  String logEntryCount(int count);

  /// No description provided for @exportLogs.
  ///
  /// In en, this message translates to:
  /// **'Export logs'**
  String get exportLogs;

  /// No description provided for @exportingLogs.
  ///
  /// In en, this message translates to:
  /// **'Exporting logs…'**
  String get exportingLogs;

  /// No description provided for @noLogsToExport.
  ///
  /// In en, this message translates to:
  /// **'No logs available to export.'**
  String get noLogsToExport;

  /// No description provided for @logsExported.
  ///
  /// In en, this message translates to:
  /// **'Log archive saved.'**
  String get logsExported;

  /// No description provided for @logsShared.
  ///
  /// In en, this message translates to:
  /// **'Log archive shared.'**
  String get logsShared;

  /// No description provided for @logShareOpened.
  ///
  /// In en, this message translates to:
  /// **'Log sharing opened. Complete the export in the system share sheet.'**
  String get logShareOpened;

  /// No description provided for @logExportError.
  ///
  /// In en, this message translates to:
  /// **'Could not export logs. Check available storage and try again.'**
  String get logExportError;

  /// No description provided for @playbackShortcuts.
  ///
  /// In en, this message translates to:
  /// **'Playback shortcuts'**
  String get playbackShortcuts;

  /// No description provided for @playbackBuffer.
  ///
  /// In en, this message translates to:
  /// **'Playback buffer'**
  String get playbackBuffer;

  /// No description provided for @playbackBufferStandard.
  ///
  /// In en, this message translates to:
  /// **'Standard'**
  String get playbackBufferStandard;

  /// No description provided for @playbackBufferLarge.
  ///
  /// In en, this message translates to:
  /// **'Large'**
  String get playbackBufferLarge;

  /// No description provided for @playbackBufferExtraLarge.
  ///
  /// In en, this message translates to:
  /// **'Extra large'**
  String get playbackBufferExtraLarge;

  /// No description provided for @seekBackwardSeconds.
  ///
  /// In en, this message translates to:
  /// **'Backward seconds (←)'**
  String get seekBackwardSeconds;

  /// No description provided for @seekForwardSeconds.
  ///
  /// In en, this message translates to:
  /// **'Forward seconds (→)'**
  String get seekForwardSeconds;

  /// No description provided for @seekStepperValue.
  ///
  /// In en, this message translates to:
  /// **'{count} s'**
  String seekStepperValue(int count);

  /// No description provided for @screenshotShortcut.
  ///
  /// In en, this message translates to:
  /// **'Copy screenshot with subtitles'**
  String get screenshotShortcut;

  /// No description provided for @copyScreenshot.
  ///
  /// In en, this message translates to:
  /// **'Copy screenshot with subtitles (S)'**
  String get copyScreenshot;

  /// No description provided for @screenshotPreview.
  ///
  /// In en, this message translates to:
  /// **'Screenshot preview'**
  String get screenshotPreview;

  /// No description provided for @screenshotPreviewHint.
  ///
  /// In en, this message translates to:
  /// **'Right-click or touch and hold the image to copy it if your browser allows it.'**
  String get screenshotPreviewHint;

  /// No description provided for @downloadScreenshot.
  ///
  /// In en, this message translates to:
  /// **'Download PNG'**
  String get downloadScreenshot;

  /// No description provided for @screenshotCopied.
  ///
  /// In en, this message translates to:
  /// **'Screenshot copied to clipboard.'**
  String get screenshotCopied;

  /// No description provided for @screenshotFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not copy the screenshot. Please try again.'**
  String get screenshotFailed;

  /// No description provided for @saveScreenshot.
  ///
  /// In en, this message translates to:
  /// **'Save screenshot with subtitles to gallery (S)'**
  String get saveScreenshot;

  /// No description provided for @saveScreenshotShortcut.
  ///
  /// In en, this message translates to:
  /// **'Save screenshot with subtitles to gallery'**
  String get saveScreenshotShortcut;

  /// No description provided for @screenshotSaved.
  ///
  /// In en, this message translates to:
  /// **'Screenshot saved to gallery.'**
  String get screenshotSaved;

  /// No description provided for @screenshotSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not save the screenshot. Check storage permission and available space, then try again.'**
  String get screenshotSaveFailed;

  /// No description provided for @posterHoverEffect.
  ///
  /// In en, this message translates to:
  /// **'Poster hover effect'**
  String get posterHoverEffect;

  /// No description provided for @posterHoverEffectNone.
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get posterHoverEffectNone;

  /// No description provided for @posterHoverEffectZoom.
  ///
  /// In en, this message translates to:
  /// **'Zoom'**
  String get posterHoverEffectZoom;

  /// No description provided for @posterHoverEffectLift.
  ///
  /// In en, this message translates to:
  /// **'Lift'**
  String get posterHoverEffectLift;

  /// No description provided for @posterHoverEffectTilt.
  ///
  /// In en, this message translates to:
  /// **'3D tilt'**
  String get posterHoverEffectTilt;

  /// No description provided for @posterHoverEffectTiltGloss.
  ///
  /// In en, this message translates to:
  /// **'3D gloss'**
  String get posterHoverEffectTiltGloss;

  /// No description provided for @posterHoverEffectGlow.
  ///
  /// In en, this message translates to:
  /// **'Glow'**
  String get posterHoverEffectGlow;

  /// No description provided for @posterHoverPreviewHint.
  ///
  /// In en, this message translates to:
  /// **'Hover over the poster card to preview the effect'**
  String get posterHoverPreviewHint;

  /// No description provided for @githubRepository.
  ///
  /// In en, this message translates to:
  /// **'GitHub repository'**
  String get githubRepository;

  /// No description provided for @aboutTagline.
  ///
  /// In en, this message translates to:
  /// **'Cross-platform self-hosted media player'**
  String get aboutTagline;

  /// No description provided for @reportIssue.
  ///
  /// In en, this message translates to:
  /// **'Report an issue'**
  String get reportIssue;

  /// No description provided for @openSourceLicensesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'View third-party packages and licenses'**
  String get openSourceLicensesSubtitle;

  /// No description provided for @playerStyle.
  ///
  /// In en, this message translates to:
  /// **'Player style'**
  String get playerStyle;

  /// No description provided for @playerStyleClassic.
  ///
  /// In en, this message translates to:
  /// **'Classic'**
  String get playerStyleClassic;

  /// No description provided for @playerStyleFloatingGlass.
  ///
  /// In en, this message translates to:
  /// **'Floating glass'**
  String get playerStyleFloatingGlass;

  /// No description provided for @playerStyleCinema.
  ///
  /// In en, this message translates to:
  /// **'Cinema'**
  String get playerStyleCinema;

  /// No description provided for @playerStyleStudio.
  ///
  /// In en, this message translates to:
  /// **'Studio'**
  String get playerStyleStudio;

  /// No description provided for @playerStyleSplitIsland.
  ///
  /// In en, this message translates to:
  /// **'Split island'**
  String get playerStyleSplitIsland;

  /// No description provided for @moreControls.
  ///
  /// In en, this message translates to:
  /// **'More controls'**
  String get moreControls;

  /// No description provided for @seekBackward.
  ///
  /// In en, this message translates to:
  /// **'Seek backward'**
  String get seekBackward;

  /// No description provided for @seekForward.
  ///
  /// In en, this message translates to:
  /// **'Seek forward'**
  String get seekForward;

  /// No description provided for @playerStats.
  ///
  /// In en, this message translates to:
  /// **'Playback stats'**
  String get playerStats;

  /// No description provided for @playerStatsPlayMethod.
  ///
  /// In en, this message translates to:
  /// **'Play method'**
  String get playerStatsPlayMethod;

  /// No description provided for @playerStatsDirectPlay.
  ///
  /// In en, this message translates to:
  /// **'Direct Play'**
  String get playerStatsDirectPlay;

  /// No description provided for @playerStatsDirectStream.
  ///
  /// In en, this message translates to:
  /// **'Direct Stream'**
  String get playerStatsDirectStream;

  /// No description provided for @playerStatsTranscode.
  ///
  /// In en, this message translates to:
  /// **'Transcode'**
  String get playerStatsTranscode;

  /// No description provided for @playerStatsVideo.
  ///
  /// In en, this message translates to:
  /// **'Video'**
  String get playerStatsVideo;

  /// No description provided for @playerStatsAudio.
  ///
  /// In en, this message translates to:
  /// **'Audio'**
  String get playerStatsAudio;

  /// No description provided for @playerStatsDecoder.
  ///
  /// In en, this message translates to:
  /// **'Decoder'**
  String get playerStatsDecoder;

  /// No description provided for @playerStatsSoftwareDecode.
  ///
  /// In en, this message translates to:
  /// **'Software'**
  String get playerStatsSoftwareDecode;

  /// No description provided for @playerStatsDroppedFrames.
  ///
  /// In en, this message translates to:
  /// **'Dropped'**
  String get playerStatsDroppedFrames;

  /// No description provided for @playerStatsNetwork.
  ///
  /// In en, this message translates to:
  /// **'Buffer'**
  String get playerStatsNetwork;

  /// No description provided for @playerStatsShaders.
  ///
  /// In en, this message translates to:
  /// **'Shaders'**
  String get playerStatsShaders;

  /// No description provided for @playerStatsShadersNone.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get playerStatsShadersNone;

  /// No description provided for @chapters.
  ///
  /// In en, this message translates to:
  /// **'Chapters'**
  String get chapters;

  /// No description provided for @chapterNumber.
  ///
  /// In en, this message translates to:
  /// **'Chapter {number}'**
  String chapterNumber(int number);

  /// No description provided for @playbackSpeed.
  ///
  /// In en, this message translates to:
  /// **'Playback speed'**
  String get playbackSpeed;

  /// No description provided for @playbackSpeedNormal.
  ///
  /// In en, this message translates to:
  /// **'Normal'**
  String get playbackSpeedNormal;

  /// No description provided for @longPressSpeed.
  ///
  /// In en, this message translates to:
  /// **'Long-press speed'**
  String get longPressSpeed;

  /// No description provided for @videoDisplayMode.
  ///
  /// In en, this message translates to:
  /// **'Aspect ratio & zoom'**
  String get videoDisplayMode;

  /// No description provided for @videoDisplayFit.
  ///
  /// In en, this message translates to:
  /// **'Fit'**
  String get videoDisplayFit;

  /// No description provided for @videoDisplayFitSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Original aspect ratio'**
  String get videoDisplayFitSubtitle;

  /// No description provided for @videoDisplayCover.
  ///
  /// In en, this message translates to:
  /// **'Fill (crop)'**
  String get videoDisplayCover;

  /// No description provided for @videoDisplayCoverSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Zoom to fill screen'**
  String get videoDisplayCoverSubtitle;

  /// No description provided for @videoDisplayStretch.
  ///
  /// In en, this message translates to:
  /// **'Stretch'**
  String get videoDisplayStretch;

  /// No description provided for @videoDisplayStretchSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Stretch to fill screen'**
  String get videoDisplayStretchSubtitle;

  /// No description provided for @videoDisplayRatio16x9.
  ///
  /// In en, this message translates to:
  /// **'16:9'**
  String get videoDisplayRatio16x9;

  /// No description provided for @videoDisplayRatio4x3.
  ///
  /// In en, this message translates to:
  /// **'4:3'**
  String get videoDisplayRatio4x3;

  /// No description provided for @videoDisplayRatio21x9.
  ///
  /// In en, this message translates to:
  /// **'21:9'**
  String get videoDisplayRatio21x9;

  /// No description provided for @downloadAction.
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get downloadAction;

  /// No description provided for @downloadCached.
  ///
  /// In en, this message translates to:
  /// **'Downloaded'**
  String get downloadCached;

  /// No description provided for @downloadBatch.
  ///
  /// In en, this message translates to:
  /// **'Batch download'**
  String get downloadBatch;

  /// No description provided for @downloadSeason.
  ///
  /// In en, this message translates to:
  /// **'Download season'**
  String get downloadSeason;

  /// No description provided for @downloadEpisodesTitle.
  ///
  /// In en, this message translates to:
  /// **'Download episodes'**
  String get downloadEpisodesTitle;

  /// No description provided for @downloadSelectAll.
  ///
  /// In en, this message translates to:
  /// **'Select season'**
  String get downloadSelectAll;

  /// No description provided for @downloadSelectUnwatched.
  ///
  /// In en, this message translates to:
  /// **'Select unwatched'**
  String get downloadSelectUnwatched;

  /// No description provided for @downloadClearSelection.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get downloadClearSelection;

  /// No description provided for @downloadQualityLabel.
  ///
  /// In en, this message translates to:
  /// **'Quality & stream'**
  String get downloadQualityLabel;

  /// No description provided for @downloadQualityOriginal.
  ///
  /// In en, this message translates to:
  /// **'Original direct'**
  String get downloadQualityOriginal;

  /// No description provided for @downloadQualityOriginalDesc.
  ///
  /// In en, this message translates to:
  /// **'Keep all original audio & subtitle tracks'**
  String get downloadQualityOriginalDesc;

  /// No description provided for @downloadQualityTranscodeDesc.
  ///
  /// In en, this message translates to:
  /// **'Progressive MP4 transcode · {bitrate}'**
  String downloadQualityTranscodeDesc(String bitrate);

  /// No description provided for @downloadServerOriginalOnly.
  ///
  /// In en, this message translates to:
  /// **'This server supports original direct caching only'**
  String get downloadServerOriginalOnly;

  /// No description provided for @downloadEstimatedSummary.
  ///
  /// In en, this message translates to:
  /// **'{count} selected · ~{size}'**
  String downloadEstimatedSummary(int count, String size);

  /// No description provided for @downloadStorageAvailable.
  ///
  /// In en, this message translates to:
  /// **'{size} free'**
  String downloadStorageAvailable(String size);

  /// No description provided for @downloadStorageInsufficient.
  ///
  /// In en, this message translates to:
  /// **'Not enough free storage'**
  String get downloadStorageInsufficient;

  /// No description provided for @downloadStartCount.
  ///
  /// In en, this message translates to:
  /// **'Download ({count})'**
  String downloadStartCount(int count);

  /// No description provided for @downloadQueuedToast.
  ///
  /// In en, this message translates to:
  /// **'Added to downloads · {quality}'**
  String downloadQueuedToast(String quality);

  /// No description provided for @downloadTabCompleted.
  ///
  /// In en, this message translates to:
  /// **'Downloaded'**
  String get downloadTabCompleted;

  /// No description provided for @downloadTabQueue.
  ///
  /// In en, this message translates to:
  /// **'Queue'**
  String get downloadTabQueue;

  /// No description provided for @downloadUsedSpace.
  ///
  /// In en, this message translates to:
  /// **'Used {size}'**
  String downloadUsedSpace(String size);

  /// No description provided for @downloadPauseAll.
  ///
  /// In en, this message translates to:
  /// **'Pause all'**
  String get downloadPauseAll;

  /// No description provided for @downloadResumeAll.
  ///
  /// In en, this message translates to:
  /// **'Resume all'**
  String get downloadResumeAll;

  /// No description provided for @downloadStatusQueued.
  ///
  /// In en, this message translates to:
  /// **'Queued'**
  String get downloadStatusQueued;

  /// No description provided for @downloadStatusPreparing.
  ///
  /// In en, this message translates to:
  /// **'Preparing server transcode…'**
  String get downloadStatusPreparing;

  /// No description provided for @downloadStatusPaused.
  ///
  /// In en, this message translates to:
  /// **'Paused'**
  String get downloadStatusPaused;

  /// No description provided for @downloadStatusWaitingWifi.
  ///
  /// In en, this message translates to:
  /// **'Waiting for Wi-Fi'**
  String get downloadStatusWaitingWifi;

  /// No description provided for @downloadStatusFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get downloadStatusFailed;

  /// No description provided for @downloadUseCellularTitle.
  ///
  /// In en, this message translates to:
  /// **'On cellular network'**
  String get downloadUseCellularTitle;

  /// No description provided for @downloadUseCellularBody.
  ///
  /// In en, this message translates to:
  /// **'This download will use about {size} of mobile data. Continue?'**
  String downloadUseCellularBody(String size);

  /// No description provided for @downloadWaitForWifi.
  ///
  /// In en, this message translates to:
  /// **'Wait for Wi-Fi'**
  String get downloadWaitForWifi;

  /// No description provided for @downloadUseCellularOnce.
  ///
  /// In en, this message translates to:
  /// **'Download over cellular once'**
  String get downloadUseCellularOnce;

  /// No description provided for @downloadManage.
  ///
  /// In en, this message translates to:
  /// **'Manage'**
  String get downloadManage;

  /// No description provided for @downloadDone.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get downloadDone;

  /// No description provided for @downloadDeleteSelected.
  ///
  /// In en, this message translates to:
  /// **'Delete selected ({size})'**
  String downloadDeleteSelected(String size);

  /// No description provided for @downloadDeleteConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete downloads?'**
  String get downloadDeleteConfirmTitle;

  /// No description provided for @downloadDeleteConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'Delete {count} downloaded items and free {size}?'**
  String downloadDeleteConfirmBody(int count, String size);

  /// No description provided for @downloadDeleteItemConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'Delete \"{name}\" and free {size}?'**
  String downloadDeleteItemConfirmBody(String name, String size);

  /// No description provided for @downloadDeleteWatched.
  ///
  /// In en, this message translates to:
  /// **'Clean watched episodes'**
  String get downloadDeleteWatched;

  /// No description provided for @downloadClearAll.
  ///
  /// In en, this message translates to:
  /// **'Clear all downloads'**
  String get downloadClearAll;

  /// No description provided for @downloadClearAllConfirm.
  ///
  /// In en, this message translates to:
  /// **'Remove all offline downloads? This cannot be undone.'**
  String get downloadClearAllConfirm;

  /// No description provided for @downloadOfflineBadge.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get downloadOfflineBadge;

  /// No description provided for @downloadOfflineBanner.
  ///
  /// In en, this message translates to:
  /// **'Offline · Only downloaded items can be played'**
  String get downloadOfflineBanner;

  /// No description provided for @downloadGoToDownloads.
  ///
  /// In en, this message translates to:
  /// **'Downloads'**
  String get downloadGoToDownloads;

  /// No description provided for @downloadSyncPendingBanner.
  ///
  /// In en, this message translates to:
  /// **'{count} offline progress updates pending sync'**
  String downloadSyncPendingBanner(int count);

  /// No description provided for @downloadSyncRetry.
  ///
  /// In en, this message translates to:
  /// **'Sync now'**
  String get downloadSyncRetry;

  /// No description provided for @downloadNextNotCached.
  ///
  /// In en, this message translates to:
  /// **'Next episode is not downloaded.'**
  String get downloadNextNotCached;

  /// No description provided for @downloadSettingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Offline Downloads'**
  String get downloadSettingsTitle;

  /// No description provided for @downloadDefaultQuality.
  ///
  /// In en, this message translates to:
  /// **'Default quality'**
  String get downloadDefaultQuality;

  /// No description provided for @downloadWifiOnly.
  ///
  /// In en, this message translates to:
  /// **'Wi-Fi only'**
  String get downloadWifiOnly;

  /// No description provided for @downloadWifiOnlyHelp.
  ///
  /// In en, this message translates to:
  /// **'Automatically pause downloads on cellular networks'**
  String get downloadWifiOnlyHelp;

  /// No description provided for @downloadMaxConcurrent.
  ///
  /// In en, this message translates to:
  /// **'Concurrent downloads'**
  String get downloadMaxConcurrent;

  /// No description provided for @downloadAutoClean.
  ///
  /// In en, this message translates to:
  /// **'Auto-clean after watching'**
  String get downloadAutoClean;

  /// No description provided for @downloadAutoCleanOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get downloadAutoCleanOff;

  /// No description provided for @downloadAutoCleanAfterWatched.
  ///
  /// In en, this message translates to:
  /// **'Delete when watched'**
  String get downloadAutoCleanAfterWatched;

  /// No description provided for @downloadAutoCleanKeepLatest3.
  ///
  /// In en, this message translates to:
  /// **'Keep latest 3 episodes per series'**
  String get downloadAutoCleanKeepLatest3;

  /// No description provided for @downloadCachedCount.
  ///
  /// In en, this message translates to:
  /// **'{count} downloaded'**
  String downloadCachedCount(int count);

  /// No description provided for @webdavAccountHelp.
  ///
  /// In en, this message translates to:
  /// **'Leave username and password blank for anonymous access. The password is saved for WebDAV authentication (Basic / Digest); leave blank when editing to keep the saved password.'**
  String get webdavAccountHelp;

  /// No description provided for @webdavRootFolder.
  ///
  /// In en, this message translates to:
  /// **'Root'**
  String get webdavRootFolder;

  /// No description provided for @webdavParentFolder.
  ///
  /// In en, this message translates to:
  /// **'Up'**
  String get webdavParentFolder;

  /// No description provided for @webdavEmptyFolder.
  ///
  /// In en, this message translates to:
  /// **'No videos or subfolders in this directory'**
  String get webdavEmptyFolder;

  /// No description provided for @openlistAccountHelp.
  ///
  /// In en, this message translates to:
  /// **'Leave username and password blank for guest access. Only the session token is saved; re-enter your password if the session expires.'**
  String get openlistAccountHelp;

  /// No description provided for @openlistToken.
  ///
  /// In en, this message translates to:
  /// **'Static Token'**
  String get openlistToken;

  /// No description provided for @openlistTokenHelp.
  ///
  /// In en, this message translates to:
  /// **'Copy the permanent token from OpenList / AList Settings → Other → Token to avoid token expiration.'**
  String get openlistTokenHelp;

  /// No description provided for @metadataSettingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Online Metadata (WebDAV / OpenList)'**
  String get metadataSettingsTitle;

  /// No description provided for @metadataScrapingEnable.
  ///
  /// In en, this message translates to:
  /// **'Enable metadata scraping'**
  String get metadataScrapingEnable;

  /// No description provided for @metadataScrapingEnableHelp.
  ///
  /// In en, this message translates to:
  /// **'Off by default. Sends cleaned WebDAV folder/file names to Bangumi or TMDB to fetch posters and synopses. Local NFO and artwork always take priority.'**
  String get metadataScrapingEnableHelp;

  /// No description provided for @metadataSourceMode.
  ///
  /// In en, this message translates to:
  /// **'Source'**
  String get metadataSourceMode;

  /// No description provided for @metadataSourceAuto.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get metadataSourceAuto;

  /// No description provided for @metadataSourceBangumi.
  ///
  /// In en, this message translates to:
  /// **'Bangumi'**
  String get metadataSourceBangumi;

  /// No description provided for @metadataSourceTmdb.
  ///
  /// In en, this message translates to:
  /// **'TMDB'**
  String get metadataSourceTmdb;

  /// No description provided for @metadataConfigureSources.
  ///
  /// In en, this message translates to:
  /// **'Tokens & proxy'**
  String get metadataConfigureSources;

  /// No description provided for @metadataTmdbToken.
  ///
  /// In en, this message translates to:
  /// **'TMDB API Key / Token (optional)'**
  String get metadataTmdbToken;

  /// No description provided for @metadataTmdbTokenPlaceholder.
  ///
  /// In en, this message translates to:
  /// **'Leave blank to use Bangumi only'**
  String get metadataTmdbTokenPlaceholder;

  /// No description provided for @metadataTmdbApiBaseUrl.
  ///
  /// In en, this message translates to:
  /// **'TMDB API proxy URL (optional)'**
  String get metadataTmdbApiBaseUrl;

  /// No description provided for @metadataTmdbImageBaseUrl.
  ///
  /// In en, this message translates to:
  /// **'TMDB image proxy URL (optional)'**
  String get metadataTmdbImageBaseUrl;

  /// No description provided for @metadataBangumiToken.
  ///
  /// In en, this message translates to:
  /// **'Bangumi Access Token (optional)'**
  String get metadataBangumiToken;

  /// No description provided for @metadataCacheSummary.
  ///
  /// In en, this message translates to:
  /// **'{entities} titles · {bindings} paths cached'**
  String metadataCacheSummary(int entities, int bindings);

  /// No description provided for @metadataClearCache.
  ///
  /// In en, this message translates to:
  /// **'Clear cache'**
  String get metadataClearCache;

  /// No description provided for @metadataClearCacheConfirm.
  ///
  /// In en, this message translates to:
  /// **'Clear all locally cached online metadata?'**
  String get metadataClearCacheConfirm;

  /// No description provided for @metadataMatchAction.
  ///
  /// In en, this message translates to:
  /// **'Fix match'**
  String get metadataMatchAction;

  /// No description provided for @metadataClearMatchAction.
  ///
  /// In en, this message translates to:
  /// **'Clear match'**
  String get metadataClearMatchAction;

  /// No description provided for @metadataMatchDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Match metadata'**
  String get metadataMatchDialogTitle;

  /// No description provided for @metadataMatchSearchPlaceholder.
  ///
  /// In en, this message translates to:
  /// **'Search title'**
  String get metadataMatchSearchPlaceholder;

  /// No description provided for @metadataMatchEmpty.
  ///
  /// In en, this message translates to:
  /// **'No matching titles found. Try another keyword or source.'**
  String get metadataMatchEmpty;

  /// No description provided for @metadataMatchProviderAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get metadataMatchProviderAll;

  /// No description provided for @metadataMatchApplied.
  ///
  /// In en, this message translates to:
  /// **'Metadata match updated'**
  String get metadataMatchApplied;

  /// No description provided for @metadataMatchCleared.
  ///
  /// In en, this message translates to:
  /// **'Match cleared; restored local info'**
  String get metadataMatchCleared;

  /// No description provided for @directoryLibraries.
  ///
  /// In en, this message translates to:
  /// **'Media library directories'**
  String get directoryLibraries;

  /// No description provided for @directoryLibrariesHelp.
  ///
  /// In en, this message translates to:
  /// **'No directories selected — defaults to the root directory (/).'**
  String get directoryLibrariesHelp;

  /// No description provided for @directoryLibrariesSelect.
  ///
  /// In en, this message translates to:
  /// **'Select directories'**
  String get directoryLibrariesSelect;

  /// No description provided for @directoryLibrariesManage.
  ///
  /// In en, this message translates to:
  /// **'Manage directories'**
  String get directoryLibrariesManage;

  /// No description provided for @directoryLibrariesPickerTitle.
  ///
  /// In en, this message translates to:
  /// **'Select media directories'**
  String get directoryLibrariesPickerTitle;

  /// No description provided for @directoryLibrariesEmpty.
  ///
  /// In en, this message translates to:
  /// **'No subdirectories in this folder'**
  String get directoryLibrariesEmpty;

  /// No description provided for @directoryLibrariesSelectedCount.
  ///
  /// In en, this message translates to:
  /// **'{count} selected'**
  String directoryLibrariesSelectedCount(int count);

  /// No description provided for @directoryLibrariesRenameTitle.
  ///
  /// In en, this message translates to:
  /// **'Rename category'**
  String get directoryLibrariesRenameTitle;

  /// No description provided for @directoryLibrariesRenameHint.
  ///
  /// In en, this message translates to:
  /// **'Leave blank to use folder name'**
  String get directoryLibrariesRenameHint;

  /// No description provided for @directoryLibrariesRename.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get directoryLibrariesRename;

  /// No description provided for @directoryLibrariesRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get directoryLibrariesRemove;

  /// No description provided for @directoryLibrariesReorder.
  ///
  /// In en, this message translates to:
  /// **'Drag to reorder'**
  String get directoryLibrariesReorder;

  /// No description provided for @directoryLibrariesConfirm.
  ///
  /// In en, this message translates to:
  /// **'Confirm'**
  String get directoryLibrariesConfirm;

  /// No description provided for @castAction.
  ///
  /// In en, this message translates to:
  /// **'Cast'**
  String get castAction;

  /// No description provided for @castToDevice.
  ///
  /// In en, this message translates to:
  /// **'Cast to device'**
  String get castToDevice;

  /// No description provided for @castSelectDevice.
  ///
  /// In en, this message translates to:
  /// **'Select casting device'**
  String get castSelectDevice;

  /// No description provided for @castSelectDeviceSubtitle.
  ///
  /// In en, this message translates to:
  /// **'DLNA renderers on the same local network'**
  String get castSelectDeviceSubtitle;

  /// No description provided for @castScanning.
  ///
  /// In en, this message translates to:
  /// **'Scanning local network…'**
  String get castScanning;

  /// No description provided for @castNoDevices.
  ///
  /// In en, this message translates to:
  /// **'No DLNA devices found'**
  String get castNoDevices;

  /// No description provided for @castNoDevicesHint.
  ///
  /// In en, this message translates to:
  /// **'Make sure this device and your TV or player are on the same Wi-Fi network with DLNA enabled.'**
  String get castNoDevicesHint;

  /// No description provided for @castPreparing.
  ///
  /// In en, this message translates to:
  /// **'Preparing media'**
  String get castPreparing;

  /// No description provided for @castBuffering.
  ///
  /// In en, this message translates to:
  /// **'Buffering'**
  String get castBuffering;

  /// No description provided for @castSeeking.
  ///
  /// In en, this message translates to:
  /// **'Seeking'**
  String get castSeeking;

  /// No description provided for @castSwitching.
  ///
  /// In en, this message translates to:
  /// **'Switching'**
  String get castSwitching;

  /// No description provided for @castReconnecting.
  ///
  /// In en, this message translates to:
  /// **'Reconnecting'**
  String get castReconnecting;

  /// No description provided for @castRecovering.
  ///
  /// In en, this message translates to:
  /// **'Trying compatibility mode'**
  String get castRecovering;

  /// No description provided for @castRetry.
  ///
  /// In en, this message translates to:
  /// **'Cast again'**
  String get castRetry;

  /// No description provided for @castCompatible.
  ///
  /// In en, this message translates to:
  /// **'Compatibility mode'**
  String get castCompatible;

  /// No description provided for @castNetwork.
  ///
  /// In en, this message translates to:
  /// **'Device disconnected'**
  String get castNetwork;

  /// No description provided for @castOtherMedia.
  ///
  /// In en, this message translates to:
  /// **'Other media playing'**
  String get castOtherMedia;

  /// No description provided for @castUnverified.
  ///
  /// In en, this message translates to:
  /// **'Unverified media'**
  String get castUnverified;

  /// No description provided for @castStartup.
  ///
  /// In en, this message translates to:
  /// **'Playback timed out'**
  String get castStartup;

  /// No description provided for @castIncompatible.
  ///
  /// In en, this message translates to:
  /// **'Cannot play media'**
  String get castIncompatible;

  /// No description provided for @castSeekFailed.
  ///
  /// In en, this message translates to:
  /// **'Seek failed'**
  String get castSeekFailed;

  /// No description provided for @castConnected.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get castConnected;

  /// No description provided for @castPlaying.
  ///
  /// In en, this message translates to:
  /// **'Casting'**
  String get castPlaying;

  /// No description provided for @castPaused.
  ///
  /// In en, this message translates to:
  /// **'Paused'**
  String get castPaused;

  /// No description provided for @castConnecting.
  ///
  /// In en, this message translates to:
  /// **'Connecting…'**
  String get castConnecting;

  /// No description provided for @castStopped.
  ///
  /// In en, this message translates to:
  /// **'Stopped'**
  String get castStopped;

  /// No description provided for @castDirectRoute.
  ///
  /// In en, this message translates to:
  /// **'Direct · {server}'**
  String castDirectRoute(String server);

  /// No description provided for @castRelayRoute.
  ///
  /// In en, this message translates to:
  /// **'LAN relay · {ip}'**
  String castRelayRoute(String ip);

  /// No description provided for @castDirectBadge.
  ///
  /// In en, this message translates to:
  /// **'Direct'**
  String get castDirectBadge;

  /// No description provided for @castRelayBadge.
  ///
  /// In en, this message translates to:
  /// **'Relay'**
  String get castRelayBadge;

  /// No description provided for @castProgressAutoSync.
  ///
  /// In en, this message translates to:
  /// **'Auto progress sync'**
  String get castProgressAutoSync;

  /// No description provided for @castSwitchToLocal.
  ///
  /// In en, this message translates to:
  /// **'Play on this device'**
  String get castSwitchToLocal;

  /// No description provided for @castStop.
  ///
  /// In en, this message translates to:
  /// **'Stop casting'**
  String get castStop;

  /// No description provided for @castCollapse.
  ///
  /// In en, this message translates to:
  /// **'Minimize remote'**
  String get castCollapse;

  /// No description provided for @castExpand.
  ///
  /// In en, this message translates to:
  /// **'Open remote'**
  String get castExpand;

  /// No description provided for @castDiagnostics.
  ///
  /// In en, this message translates to:
  /// **'Playback diagnostics'**
  String get castDiagnostics;

  /// No description provided for @castStatusLabel.
  ///
  /// In en, this message translates to:
  /// **'Status'**
  String get castStatusLabel;

  /// No description provided for @castMethod.
  ///
  /// In en, this message translates to:
  /// **'Playback mode'**
  String get castMethod;

  /// No description provided for @castServerTranscode.
  ///
  /// In en, this message translates to:
  /// **'Server transcode'**
  String get castServerTranscode;

  /// No description provided for @castGatewayTranscode.
  ///
  /// In en, this message translates to:
  /// **'Gateway transcode'**
  String get castGatewayTranscode;

  /// No description provided for @castOriginal.
  ///
  /// In en, this message translates to:
  /// **'Original stream'**
  String get castOriginal;

  /// No description provided for @castRemux.
  ///
  /// In en, this message translates to:
  /// **'Video copy · audio transcode'**
  String get castRemux;

  /// No description provided for @castVideoCodec.
  ///
  /// In en, this message translates to:
  /// **'Video codec'**
  String get castVideoCodec;

  /// No description provided for @castAudioCodec.
  ///
  /// In en, this message translates to:
  /// **'Audio codec'**
  String get castAudioCodec;

  /// No description provided for @castResolution.
  ///
  /// In en, this message translates to:
  /// **'Resolution'**
  String get castResolution;

  /// No description provided for @castInputRate.
  ///
  /// In en, this message translates to:
  /// **'Source bitrate'**
  String get castInputRate;

  /// No description provided for @castOutputRate.
  ///
  /// In en, this message translates to:
  /// **'Output bitrate'**
  String get castOutputRate;

  /// No description provided for @castEncoder.
  ///
  /// In en, this message translates to:
  /// **'Video encoder'**
  String get castEncoder;

  /// No description provided for @castSpeed.
  ///
  /// In en, this message translates to:
  /// **'Encoding speed'**
  String get castSpeed;

  /// No description provided for @castBurned.
  ///
  /// In en, this message translates to:
  /// **'Burned in'**
  String get castBurned;

  /// No description provided for @castExternal.
  ///
  /// In en, this message translates to:
  /// **'External'**
  String get castExternal;

  /// No description provided for @castFallbacks.
  ///
  /// In en, this message translates to:
  /// **'Fallbacks'**
  String get castFallbacks;

  /// No description provided for @castDeviceLabel.
  ///
  /// In en, this message translates to:
  /// **'Device'**
  String get castDeviceLabel;

  /// No description provided for @castRouteLabel.
  ///
  /// In en, this message translates to:
  /// **'Stream route'**
  String get castRouteLabel;

  /// No description provided for @castMediaHostLabel.
  ///
  /// In en, this message translates to:
  /// **'Media host'**
  String get castMediaHostLabel;

  /// No description provided for @castAudioTrackTitle.
  ///
  /// In en, this message translates to:
  /// **'Audio track'**
  String get castAudioTrackTitle;

  /// No description provided for @castAudioTrackSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Switching resumes casting from the current position'**
  String get castAudioTrackSubtitle;

  /// No description provided for @castAudioTrackHint.
  ///
  /// In en, this message translates to:
  /// **'Jellyfin / Emby can switch server audio tracks; direct file streams follow your TV\'s audio track selection.'**
  String get castAudioTrackHint;

  /// No description provided for @castAudioDefault.
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get castAudioDefault;

  /// No description provided for @castSubtitleTitle.
  ///
  /// In en, this message translates to:
  /// **'Subtitles'**
  String get castSubtitleTitle;

  /// No description provided for @castSubtitleSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Sends external subtitle metadata to the DLNA renderer'**
  String get castSubtitleSubtitle;

  /// No description provided for @castSubtitleHint.
  ///
  /// In en, this message translates to:
  /// **'External SRT subtitles have the best TV compatibility; ASS styling depends on the receiving player.'**
  String get castSubtitleHint;

  /// No description provided for @castSubtitleOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get castSubtitleOff;

  /// No description provided for @castSubtitleNone.
  ///
  /// In en, this message translates to:
  /// **'No external subtitles available'**
  String get castSubtitleNone;

  /// No description provided for @castAutoPlayNext.
  ///
  /// In en, this message translates to:
  /// **'Auto-play next episode'**
  String get castAutoPlayNext;

  /// No description provided for @castFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to cast to {device}'**
  String castFailed(String device);

  /// No description provided for @castPreviousEpisode.
  ///
  /// In en, this message translates to:
  /// **'Previous episode'**
  String get castPreviousEpisode;

  /// No description provided for @castNextEpisode.
  ///
  /// In en, this message translates to:
  /// **'Next episode'**
  String get castNextEpisode;

  /// No description provided for @castSeekBack15.
  ///
  /// In en, this message translates to:
  /// **'Rewind 15s'**
  String get castSeekBack15;

  /// No description provided for @castSeekForward15.
  ///
  /// In en, this message translates to:
  /// **'Forward 15s'**
  String get castSeekForward15;

  /// No description provided for @castMute.
  ///
  /// In en, this message translates to:
  /// **'Mute'**
  String get castMute;

  /// No description provided for @castUnmute.
  ///
  /// In en, this message translates to:
  /// **'Unmute'**
  String get castUnmute;

  /// No description provided for @castVolumeUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Remote volume control is not supported by this device'**
  String get castVolumeUnsupported;

  /// No description provided for @castSwitchedDevice.
  ///
  /// In en, this message translates to:
  /// **'Casting to {device}'**
  String castSwitchedDevice(String device);

  /// No description provided for @syncSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Gateway Sync'**
  String get syncSectionTitle;

  /// No description provided for @syncWebDevicesTitle.
  ///
  /// In en, this message translates to:
  /// **'Connected Sync Devices'**
  String get syncWebDevicesTitle;

  /// No description provided for @syncStatusConnected.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get syncStatusConnected;

  /// No description provided for @syncStatusDisconnected.
  ///
  /// In en, this message translates to:
  /// **'Not connected'**
  String get syncStatusDisconnected;

  /// No description provided for @syncStatusSyncing.
  ///
  /// In en, this message translates to:
  /// **'Syncing…'**
  String get syncStatusSyncing;

  /// No description provided for @syncConnectAction.
  ///
  /// In en, this message translates to:
  /// **'Connect Gateway'**
  String get syncConnectAction;

  /// No description provided for @syncNowAction.
  ///
  /// In en, this message translates to:
  /// **'Sync Now'**
  String get syncNowAction;

  /// No description provided for @syncDisconnectAction.
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get syncDisconnectAction;

  /// No description provided for @syncDevicesAction.
  ///
  /// In en, this message translates to:
  /// **'Devices'**
  String get syncDevicesAction;

  /// No description provided for @syncDevicesTitle.
  ///
  /// In en, this message translates to:
  /// **'Sync Devices'**
  String get syncDevicesTitle;

  /// No description provided for @syncDevicesEmpty.
  ///
  /// In en, this message translates to:
  /// **'No connected native devices'**
  String get syncDevicesEmpty;

  /// No description provided for @syncDeviceCurrent.
  ///
  /// In en, this message translates to:
  /// **'This device'**
  String get syncDeviceCurrent;

  /// No description provided for @syncDeviceRevoke.
  ///
  /// In en, this message translates to:
  /// **'Revoke'**
  String get syncDeviceRevoke;

  /// No description provided for @syncDeviceRevoked.
  ///
  /// In en, this message translates to:
  /// **'Revoked {device}'**
  String syncDeviceRevoked(String device);

  /// No description provided for @syncConnectDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Connect to Sakuga Gateway'**
  String get syncConnectDialogTitle;

  /// No description provided for @syncGatewayUrlLabel.
  ///
  /// In en, this message translates to:
  /// **'Gateway URL'**
  String get syncGatewayUrlLabel;

  /// No description provided for @syncGatewayUrlPlaceholder.
  ///
  /// In en, this message translates to:
  /// **'https://sakuga.example.com or http://192.168.1.2:8080'**
  String get syncGatewayUrlPlaceholder;

  /// No description provided for @syncSitePasswordLabel.
  ///
  /// In en, this message translates to:
  /// **'Site password'**
  String get syncSitePasswordLabel;

  /// No description provided for @syncDeviceNameLabel.
  ///
  /// In en, this message translates to:
  /// **'Device name'**
  String get syncDeviceNameLabel;

  /// No description provided for @syncConnectSubmit.
  ///
  /// In en, this message translates to:
  /// **'Connect & Sync'**
  String get syncConnectSubmit;

  /// No description provided for @syncConnecting.
  ///
  /// In en, this message translates to:
  /// **'Connecting…'**
  String get syncConnecting;

  /// No description provided for @syncDisconnectTitle.
  ///
  /// In en, this message translates to:
  /// **'Disconnect gateway sync?'**
  String get syncDisconnectTitle;

  /// No description provided for @syncDisconnectConfirm.
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get syncDisconnectConfirm;

  /// No description provided for @syncServersToggle.
  ///
  /// In en, this message translates to:
  /// **'Sync server profiles'**
  String get syncServersToggle;

  /// No description provided for @syncCredentialsToggle.
  ///
  /// In en, this message translates to:
  /// **'Sync login credentials'**
  String get syncCredentialsToggle;

  /// No description provided for @syncProgressToggle.
  ///
  /// In en, this message translates to:
  /// **'Sync local playback progress'**
  String get syncProgressToggle;

  /// No description provided for @syncMetadataBindingsToggle.
  ///
  /// In en, this message translates to:
  /// **'Sync manual metadata matches'**
  String get syncMetadataBindingsToggle;

  /// No description provided for @syncLastSyncedAt.
  ///
  /// In en, this message translates to:
  /// **'Last synced: {time}'**
  String syncLastSyncedAt(String time);

  /// No description provided for @syncNeverSynced.
  ///
  /// In en, this message translates to:
  /// **'Not synced yet'**
  String get syncNeverSynced;

  /// No description provided for @syncErrorInvalidUrl.
  ///
  /// In en, this message translates to:
  /// **'Invalid gateway URL'**
  String get syncErrorInvalidUrl;

  /// No description provided for @syncErrorInsecureHttp.
  ///
  /// In en, this message translates to:
  /// **'HTTPS is required for public hosts; HTTP is allowed on LAN only'**
  String get syncErrorInsecureHttp;

  /// No description provided for @syncErrorAuth.
  ///
  /// In en, this message translates to:
  /// **'Invalid site password or revoked sync token'**
  String get syncErrorAuth;

  /// No description provided for @syncErrorRateLimited.
  ///
  /// In en, this message translates to:
  /// **'Too many requests; try again later'**
  String get syncErrorRateLimited;

  /// No description provided for @syncErrorNetwork.
  ///
  /// In en, this message translates to:
  /// **'Cannot reach gateway; check URL or network'**
  String get syncErrorNetwork;

  /// No description provided for @syncErrorTimeout.
  ///
  /// In en, this message translates to:
  /// **'Gateway request timed out'**
  String get syncErrorTimeout;

  /// No description provided for @syncErrorGeneric.
  ///
  /// In en, this message translates to:
  /// **'Sync failed; try again later'**
  String get syncErrorGeneric;

  /// No description provided for @syncDiscoverTitle.
  ///
  /// In en, this message translates to:
  /// **'LAN Gateways'**
  String get syncDiscoverTitle;

  /// No description provided for @syncDiscoverScanning.
  ///
  /// In en, this message translates to:
  /// **'Scanning LAN for gateways…'**
  String get syncDiscoverScanning;

  /// No description provided for @syncDiscoverEmpty.
  ///
  /// In en, this message translates to:
  /// **'No LAN gateways found. Ensure you are on the same LAN, enable network_mode: host for Docker deployments, or enter the URL manually.'**
  String get syncDiscoverEmpty;

  /// No description provided for @syncDiscoverRescan.
  ///
  /// In en, this message translates to:
  /// **'Rescan'**
  String get syncDiscoverRescan;

  /// No description provided for @castTranscodeLabel.
  ///
  /// In en, this message translates to:
  /// **'Transcoding'**
  String get castTranscodeLabel;

  /// No description provided for @castFfmpegTitle.
  ///
  /// In en, this message translates to:
  /// **'Local Cast Transcoding (FFmpeg)'**
  String get castFfmpegTitle;

  /// No description provided for @castFfmpegDescription.
  ///
  /// In en, this message translates to:
  /// **'Uses local FFmpeg/FFprobe to detect embedded tracks and burn in embedded or ASS/SSA subtitles when casting WebDAV, OpenList, or offline files.'**
  String get castFfmpegDescription;

  /// No description provided for @castFfmpegEnable.
  ///
  /// In en, this message translates to:
  /// **'Enable local FFmpeg transcoding'**
  String get castFfmpegEnable;

  /// No description provided for @castFfmpegPathLabel.
  ///
  /// In en, this message translates to:
  /// **'FFmpeg executable path'**
  String get castFfmpegPathLabel;

  /// No description provided for @castFfmpegPathHint.
  ///
  /// In en, this message translates to:
  /// **'Leave empty to auto-detect from system PATH'**
  String get castFfmpegPathHint;

  /// No description provided for @castFfmpegBrowse.
  ///
  /// In en, this message translates to:
  /// **'Browse'**
  String get castFfmpegBrowse;

  /// No description provided for @castFfmpegRedetect.
  ///
  /// In en, this message translates to:
  /// **'Detect'**
  String get castFfmpegRedetect;

  /// No description provided for @castFfmpegStatusChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking FFmpeg…'**
  String get castFfmpegStatusChecking;

  /// No description provided for @castFfmpegStatusReady.
  ///
  /// In en, this message translates to:
  /// **'Ready · {version} · Encoder: {encoder}'**
  String castFfmpegStatusReady(String version, String encoder);

  /// No description provided for @castFfmpegStatusMissing.
  ///
  /// In en, this message translates to:
  /// **'FFmpeg not found. Install FFmpeg or specify its path below.'**
  String get castFfmpegStatusMissing;

  /// No description provided for @externalLinks.
  ///
  /// In en, this message translates to:
  /// **'Related Links'**
  String get externalLinks;

  /// No description provided for @libraryScrapeMetadata.
  ///
  /// In en, this message translates to:
  /// **'Scrape metadata'**
  String get libraryScrapeMetadata;

  /// No description provided for @libraryScrapeMetadataCancel.
  ///
  /// In en, this message translates to:
  /// **'Scraping metadata (tap to cancel)'**
  String get libraryScrapeMetadataCancel;

  /// No description provided for @libraryScrapeDone.
  ///
  /// In en, this message translates to:
  /// **'Scrape complete: {matched} / {total} matched'**
  String libraryScrapeDone(int matched, int total);

  /// No description provided for @libraryScrapeCancelled.
  ///
  /// In en, this message translates to:
  /// **'Metadata scraping cancelled'**
  String get libraryScrapeCancelled;

  /// No description provided for @libraryScrapeFailed.
  ///
  /// In en, this message translates to:
  /// **'Metadata scraping failed'**
  String get libraryScrapeFailed;

  /// No description provided for @libraryScrapeModeMissingTitle.
  ///
  /// In en, this message translates to:
  /// **'Scrape missing only'**
  String get libraryScrapeModeMissingTitle;

  /// No description provided for @libraryScrapeModeMissingDesc.
  ///
  /// In en, this message translates to:
  /// **'Skip items that already have metadata and only fill missing or unmatched ones.'**
  String get libraryScrapeModeMissingDesc;

  /// No description provided for @libraryScrapeModeFullTitle.
  ///
  /// In en, this message translates to:
  /// **'Full rescrape'**
  String get libraryScrapeModeFullTitle;

  /// No description provided for @libraryScrapeModeFullDesc.
  ///
  /// In en, this message translates to:
  /// **'Re-fetch metadata for all items while keeping manual matches.'**
  String get libraryScrapeModeFullDesc;

  /// No description provided for @libraryScrapeStartAction.
  ///
  /// In en, this message translates to:
  /// **'Start Scraping'**
  String get libraryScrapeStartAction;

  /// No description provided for @libraryScrapeScanning.
  ///
  /// In en, this message translates to:
  /// **'Scanning library directories…'**
  String get libraryScrapeScanning;

  /// No description provided for @libraryScrapeProgress.
  ///
  /// In en, this message translates to:
  /// **'Scraping {completed} / {total}'**
  String libraryScrapeProgress(int completed, int total);

  /// No description provided for @libraryScrapeStats.
  ///
  /// In en, this message translates to:
  /// **'Matched {matched} · Skipped {skipped}'**
  String libraryScrapeStats(int matched, int skipped);

  /// No description provided for @libraryScrapeCurrentItem.
  ///
  /// In en, this message translates to:
  /// **'Processing: {name}'**
  String libraryScrapeCurrentItem(String name);

  /// No description provided for @libraryScrapeRunInBackground.
  ///
  /// In en, this message translates to:
  /// **'Run in background'**
  String get libraryScrapeRunInBackground;

  /// No description provided for @libraryScrapeStopAction.
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get libraryScrapeStopAction;

  /// No description provided for @libraryScrapeAgainAction.
  ///
  /// In en, this message translates to:
  /// **'Scrape again'**
  String get libraryScrapeAgainAction;

  /// No description provided for @libraryScrapeSummaryEmpty.
  ///
  /// In en, this message translates to:
  /// **'No scrapable items found in this library.'**
  String get libraryScrapeSummaryEmpty;

  /// No description provided for @serverTypeLocal.
  ///
  /// In en, this message translates to:
  /// **'Local Mount'**
  String get serverTypeLocal;

  /// No description provided for @serverLocalPathLabel.
  ///
  /// In en, this message translates to:
  /// **'Local directory path'**
  String get serverLocalPathLabel;

  /// No description provided for @serverLocalPathHint.
  ///
  /// In en, this message translates to:
  /// **'e.g. D:\\Anime or /media'**
  String get serverLocalPathHint;

  /// No description provided for @serverLocalBrowseFolder.
  ///
  /// In en, this message translates to:
  /// **'Choose folder'**
  String get serverLocalBrowseFolder;

  /// No description provided for @serverLocalGatewayBadge.
  ///
  /// In en, this message translates to:
  /// **'Gateway'**
  String get serverLocalGatewayBadge;

  /// No description provided for @serverLocalGatewayHint.
  ///
  /// In en, this message translates to:
  /// **'Only read-only directories inside the gateway SAKUGA_MEDIA_ROOTS allowlist can be mounted.'**
  String get serverLocalGatewayHint;

  /// No description provided for @serverLocalGatewayDisabled.
  ///
  /// In en, this message translates to:
  /// **'Local mount is disabled on this gateway. Set SAKUGA_MEDIA_ROOTS (e.g. /media) in Docker and mount your media directory read-only.'**
  String get serverLocalGatewayDisabled;

  /// No description provided for @serverLocalGatewayRootsLabel.
  ///
  /// In en, this message translates to:
  /// **'Allowed mount roots'**
  String get serverLocalGatewayRootsLabel;

  /// No description provided for @serverLocalGatewayReadOnlyHint.
  ///
  /// In en, this message translates to:
  /// **'This library is hosted on your connected Sakuga Gateway. Manage its path and folders from the gateway Web UI.'**
  String get serverLocalGatewayReadOnlyHint;

  /// No description provided for @serverLocalNativeOnlyHint.
  ///
  /// In en, this message translates to:
  /// **'Device-local mounts only work on this computer and are not synced across devices. Add them on your Docker gateway to share across devices.'**
  String get serverLocalNativeOnlyHint;

  /// No description provided for @metadataProxyUrl.
  ///
  /// In en, this message translates to:
  /// **'HTTP proxy URL'**
  String get metadataProxyUrl;

  /// No description provided for @metadataProxyUrlHint.
  ///
  /// In en, this message translates to:
  /// **'Used only for scraping & artwork, e.g. http://127.0.0.1:7890'**
  String get metadataProxyUrlHint;

  /// No description provided for @metadataProxyUrlInvalid.
  ///
  /// In en, this message translates to:
  /// **'Invalid proxy URL; expected http://host:port'**
  String get metadataProxyUrlInvalid;

  /// No description provided for @metadataTestSuccess.
  ///
  /// In en, this message translates to:
  /// **'Connection succeeded'**
  String get metadataTestSuccess;

  /// No description provided for @metadataTestFailed.
  ///
  /// In en, this message translates to:
  /// **'Connection failed'**
  String get metadataTestFailed;

  /// No description provided for @skipIntro.
  ///
  /// In en, this message translates to:
  /// **'Skip Intro'**
  String get skipIntro;

  /// No description provided for @skipOutro.
  ///
  /// In en, this message translates to:
  /// **'Skip Outro'**
  String get skipOutro;

  /// No description provided for @skipRecap.
  ///
  /// In en, this message translates to:
  /// **'Skip Recap'**
  String get skipRecap;

  /// No description provided for @skipPreview.
  ///
  /// In en, this message translates to:
  /// **'Skip Preview'**
  String get skipPreview;

  /// No description provided for @skippedIntro.
  ///
  /// In en, this message translates to:
  /// **'Intro skipped'**
  String get skippedIntro;

  /// No description provided for @skippedOutro.
  ///
  /// In en, this message translates to:
  /// **'Outro skipped'**
  String get skippedOutro;

  /// No description provided for @skipUndo.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get skipUndo;

  /// No description provided for @skipIntroSetting.
  ///
  /// In en, this message translates to:
  /// **'Skip intro'**
  String get skipIntroSetting;

  /// No description provided for @skipOutroSetting.
  ///
  /// In en, this message translates to:
  /// **'Skip outro'**
  String get skipOutroSetting;

  /// No description provided for @skipBehaviorPrompt.
  ///
  /// In en, this message translates to:
  /// **'Show button'**
  String get skipBehaviorPrompt;

  /// No description provided for @skipBehaviorAuto.
  ///
  /// In en, this message translates to:
  /// **'Auto skip'**
  String get skipBehaviorAuto;

  /// No description provided for @skipBehaviorOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get skipBehaviorOff;

  /// No description provided for @autoPlayNextEpisode.
  ///
  /// In en, this message translates to:
  /// **'Auto-play next episode'**
  String get autoPlayNextEpisode;

  /// No description provided for @nextUpTitle.
  ///
  /// In en, this message translates to:
  /// **'Up Next'**
  String get nextUpTitle;

  /// No description provided for @nextUpPlayNow.
  ///
  /// In en, this message translates to:
  /// **'Play now'**
  String get nextUpPlayNow;

  /// No description provided for @nextUpCountdown.
  ///
  /// In en, this message translates to:
  /// **'Playing in {seconds}s'**
  String nextUpCountdown(int seconds);

  /// No description provided for @seriesSkipRuleTitle.
  ///
  /// In en, this message translates to:
  /// **'Intro & Outro Skip'**
  String get seriesSkipRuleTitle;

  /// No description provided for @seriesSkipIntroLabel.
  ///
  /// In en, this message translates to:
  /// **'Intro duration (seconds)'**
  String get seriesSkipIntroLabel;

  /// No description provided for @seriesSkipOutroLabel.
  ///
  /// In en, this message translates to:
  /// **'Outro lead time (seconds)'**
  String get seriesSkipOutroLabel;

  /// No description provided for @seriesSkipUseCurrent.
  ///
  /// In en, this message translates to:
  /// **'Use current time'**
  String get seriesSkipUseCurrent;

  /// No description provided for @seriesSkipClear.
  ///
  /// In en, this message translates to:
  /// **'Clear rule'**
  String get seriesSkipClear;

  /// No description provided for @seriesSkipSaved.
  ///
  /// In en, this message translates to:
  /// **'Skip timings saved'**
  String get seriesSkipSaved;

  /// No description provided for @checkForUpdates.
  ///
  /// In en, this message translates to:
  /// **'Check for updates'**
  String get checkForUpdates;

  /// No description provided for @updateChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking for updates…'**
  String get updateChecking;

  /// No description provided for @updateUpToDate.
  ///
  /// In en, this message translates to:
  /// **'You\'re up to date'**
  String get updateUpToDate;

  /// No description provided for @updateAvailable.
  ///
  /// In en, this message translates to:
  /// **'Update available: {version}'**
  String updateAvailable(String version);

  /// No description provided for @updateAvailableTitle.
  ///
  /// In en, this message translates to:
  /// **'Update Available'**
  String get updateAvailableTitle;

  /// No description provided for @updateCheckFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to check for updates. Tap to retry'**
  String get updateCheckFailed;

  /// No description provided for @updateCheckIdleSubtitle.
  ///
  /// In en, this message translates to:
  /// **'GitHub Releases'**
  String get updateCheckIdleSubtitle;

  /// No description provided for @updateGoToDownload.
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get updateGoToDownload;

  /// No description provided for @updateIgnoreVersion.
  ///
  /// In en, this message translates to:
  /// **'Skip this version'**
  String get updateIgnoreVersion;

  /// No description provided for @updateRemindLater.
  ///
  /// In en, this message translates to:
  /// **'Later'**
  String get updateRemindLater;

  /// No description provided for @updateNoReleaseNotes.
  ///
  /// In en, this message translates to:
  /// **'No release notes provided.'**
  String get updateNoReleaseNotes;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
