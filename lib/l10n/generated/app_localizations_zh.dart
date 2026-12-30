// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get webSignIn => '登录';

  @override
  String get webSignInSubtitle => '输入站点口令以访问你的媒体库。';

  @override
  String get webSignOut => '退出登录';

  @override
  String get webSitePassword => '站点口令';

  @override
  String get webSignInRejected => '站点口令不正确。';

  @override
  String get webSignInRateLimited => '尝试次数过多，请稍后再试。';

  @override
  String get webConnectionNotAllowed => '网关阻止了此服务器地址。请检查网址和网关的网络访问策略。';

  @override
  String get webAuthorizeOriginTitle => '允许访问此服务器来源？';

  @override
  String get webAuthorizeOriginBody => '允许网关现在及以后连接到此来源。请仅在确认并信任此来源时继续。';

  @override
  String get webAuthorizeOriginAllow => '允许此来源';

  @override
  String get webServerConflict => '服务器配置已更改，请重新打开编辑窗口再试。';

  @override
  String get webSelectMediaUser => '媒体用户';

  @override
  String get webTestForUsers => '请先测试连接，再选择 Jellyfin 用户。';

  @override
  String get webUnsupportedPlayback => '此浏览器无法播放该视频格式。';

  @override
  String get appTitle => 'Sakuga';

  @override
  String get home => '首页';

  @override
  String get library => '媒体库';

  @override
  String get backToLibrary => '返回媒体库';

  @override
  String get search => '搜索';

  @override
  String get downloads => '下载';

  @override
  String get noServer => '未连接服务器';

  @override
  String get emptyLibrary => '暂无内容';

  @override
  String get emptySearch => '搜索媒体库';

  @override
  String get emptyDownloads => '暂无下载';

  @override
  String get servers => '服务器';

  @override
  String get addServer => '添加服务器';

  @override
  String get editServer => '编辑服务器';

  @override
  String get currentServer => '当前使用';

  @override
  String get switchServer => '切换';

  @override
  String get switchServerTitle => '切换服务器？';

  @override
  String switchServerBody(String name) {
    return '确认切换到「$name」？';
  }

  @override
  String get librarySwitchServer => '切换服务器';

  @override
  String get serverName => '名称';

  @override
  String get serverUrl => '服务器地址';

  @override
  String get secureConnection => '安全连接';

  @override
  String get serverType => '服务器类型';

  @override
  String get serverTypeFnMovie => '飞牛影视';

  @override
  String get serverTypeUgreen => '绿联影视';

  @override
  String get ugreenFingerprint => '证书 SHA-256 指纹（可选）';

  @override
  String get ugreenFingerprintHelp =>
      '仅使用 HTTPS。自签名证书请从可信局域网核对指纹后填入；使用系统信任的证书可留空。';

  @override
  String get ugreenFingerprintTitle => '证书 SHA-256 指纹';

  @override
  String get ugreenFingerprintCopy => '复制指纹';

  @override
  String get ugreenFingerprintCopyError => '无法复制指纹。';

  @override
  String get ugreenFingerprintFetch => '获取指纹';

  @override
  String get ugreenFingerprintFetching => '正在读取证书…';

  @override
  String get ugreenFingerprintUnverified => '此指纹未经验证。请先与可信局域网中获取的证书指纹核对，再填入。';

  @override
  String get ugreenFingerprintUse => '填入指纹';

  @override
  String get ugreenFingerprintFetchError => '无法读取证书。请检查服务器地址、HTTPS 端口和网络连接。';

  @override
  String get ugreenFingerprintInvalid => '请输入 64 位十六进制 SHA-256 指纹，可用冒号分隔。';

  @override
  String get ugreenCertificateError => '无法验证绿联影视证书。请核对服务器地址与证书指纹。';

  @override
  String get ugreenAccountHelp => '使用影视中心媒体库专用账号。密码不会保存；如该账号未设密码可留空。';

  @override
  String get ugreenRelogin => '重新登录';

  @override
  String get serverAuthMethod => '认证方式';

  @override
  String get serverAccountPassword => '账号/密码';

  @override
  String get serverUsername => '用户名';

  @override
  String get serverPassword => '密码';

  @override
  String get serverUsernameRequired => '请输入用户名。';

  @override
  String get serverPasswordHelp => '密码仅用于登录，不会保存。留空可保留现有登录会话。';

  @override
  String get serverLoginRequired => '登录失败或会话已过期。请输入密码并保存以重新登录。';

  @override
  String get apiKey => 'API 密钥';

  @override
  String get noApiKey => '请先为该服务器配置 API 密钥。';

  @override
  String get refresh => '刷新';

  @override
  String get loadMore => '加载更多';

  @override
  String get continueWatching => '继续观看';

  @override
  String get recentlyAdded => '最近添加';

  @override
  String get searchHint => '搜索影片或剧集';

  @override
  String get libraryFilters => '筛选';

  @override
  String get libraryProgress => '进度';

  @override
  String get libraryUnwatched => '未观看';

  @override
  String get libraryWatched => '已观看';

  @override
  String get markAsPlayed => '标为已看';

  @override
  String markAsPlayedConfirm(String name) {
    return '确定将《$name》标为已看吗？';
  }

  @override
  String get markAsUnplayed => '标为未看';

  @override
  String markAsUnplayedConfirm(String name) {
    return '确定将《$name》标为未看吗？';
  }

  @override
  String get markUpToHerePlayed => '标记至本集已看';

  @override
  String markUpToHerePlayedConfirm(int count) {
    return '确定将前 $count 集标为已看吗？';
  }

  @override
  String libraryDuration(int count) {
    return '$count 分钟';
  }

  @override
  String get libraryYear => '年份';

  @override
  String get librarySort => '排序';

  @override
  String get librarySortName => '名称';

  @override
  String get librarySortNewest => '最近添加';

  @override
  String get librarySortYear => '上映年份';

  @override
  String get librarySortRating => '评分';

  @override
  String get librarySortAscending => '升序';

  @override
  String get librarySortDescending => '降序';

  @override
  String librarySeasonCount(int count) {
    return '$count 季';
  }

  @override
  String libraryEpisodeCount(int count) {
    return '$count 集';
  }

  @override
  String get libraryYearsLoadError => '年份加载失败，点击重试';

  @override
  String get libraryMoreYears => '更多年份';

  @override
  String get libraryFewerYears => '收起年份';

  @override
  String get genre => '类型';

  @override
  String get allGenres => '全部类型';

  @override
  String get genresLoadError => '类型加载失败，点击重试';

  @override
  String get synopsis => '简介';

  @override
  String get cast => '演职员';

  @override
  String get showCastAvatars => '显示演职员头像';

  @override
  String get seasons => '季';

  @override
  String get season => '季';

  @override
  String get specials => '特别篇';

  @override
  String seasonNumber(int number) {
    return '第 $number 季';
  }

  @override
  String episodeTitle(int number, String title) {
    return '第 $number 集：$title';
  }

  @override
  String get episodes => '分集';

  @override
  String get studios => '制作';

  @override
  String playEpisodeNumber(int number) {
    return '第 $number 集';
  }

  @override
  String resumeEpisodeNumber(int number) {
    return '继续 第 $number 集';
  }

  @override
  String playSeasonEpisode(int season, int episode) {
    return '第 $season 季 第 $episode 集';
  }

  @override
  String resumeSeasonEpisode(int season, int episode) {
    return '继续 第 $season 季 第 $episode 集';
  }

  @override
  String get showMore => '更多';

  @override
  String get noItems => '暂无内容';

  @override
  String get testConnection => '测试';

  @override
  String get serverNameRequired => '请输入名称。';

  @override
  String get serverUrlInvalid => '请输入有效的 IP 或域名。';

  @override
  String get serverUnreachable => '无法连接服务器。';

  @override
  String get noServers => '暂无服务器';

  @override
  String get serverConfigMenu => '服务器配置操作';

  @override
  String get serverImport => '导入配置';

  @override
  String get serverExport => '导出配置';

  @override
  String get serverImportAction => '导入';

  @override
  String get serverExportAction => '导出';

  @override
  String get serverExportCredentials => '包含登录凭据';

  @override
  String get serverExportCredentialsWarning =>
      'JSON 文件将包含未加密的 API 密钥或登录令牌，请妥善保管。';

  @override
  String get serverExportSaved => '服务器配置已保存。';

  @override
  String get serverExportError => '无法导出服务器配置。';

  @override
  String get serverImportInvalid => '服务器配置文件无效、过大或版本不受支持。';

  @override
  String get serverImportError => '无法导入服务器配置。';

  @override
  String serverImportNew(int count) {
    return '将新增：$count 项';
  }

  @override
  String serverImportSkipped(int count) {
    return '将跳过重复项：$count 项';
  }

  @override
  String serverImportDone(int added, int skipped) {
    return '已新增 $added 项，跳过 $skipped 项。';
  }

  @override
  String get deleteServer => '删除服务器？';

  @override
  String get deleteServerBody => '将移除已保存的服务器。';

  @override
  String get connectedServer => '已连接';

  @override
  String get authError => '认证已过期或被拒绝，请在设置中编辑服务器，重新登录或更新 API 密钥。';

  @override
  String get permissionError => '当前账号没有访问此内容的权限。';

  @override
  String get overview => '概览';

  @override
  String get components => '组件';

  @override
  String get examples => '示例';

  @override
  String get settings => '设置';

  @override
  String get general => '常规';

  @override
  String get explore => '探索组件';

  @override
  String get openTasks => '打开任务空间';

  @override
  String get allTasks => '全部任务';

  @override
  String get completed => '已完成';

  @override
  String get pending => '进行中';

  @override
  String get taskWorkspace => '任务空间';

  @override
  String get newTask => '新建任务';

  @override
  String get editTask => '编辑任务';

  @override
  String get title => '标题';

  @override
  String get description => '描述';

  @override
  String get dueDate => '截止日期';

  @override
  String get save => '保存';

  @override
  String get saving => '保存中…';

  @override
  String get cancel => '取消';

  @override
  String get delete => '删除';

  @override
  String get edit => '编辑';

  @override
  String get requiredTitle => '请输入标题。';

  @override
  String get searchTasks => '搜索任务…';

  @override
  String get emptyTasks => '暂无任务';

  @override
  String get noResults => '没有匹配的结果';

  @override
  String get clearFilters => '清除筛选';

  @override
  String get deleteTitle => '删除这条任务？';

  @override
  String get deleteBody => '这条任务将从当前设备中移除。';

  @override
  String get noDate => '未设置截止日期';

  @override
  String get errorTitle => '遇到了一点问题';

  @override
  String get retry => '重试';

  @override
  String get storageError => '无法保存或读取本地数据。当前输入已保留，请重试。';

  @override
  String get networkError => '连接失败，请检查网络并重试。';

  @override
  String get timeoutError => '请求超时，请重试。';

  @override
  String get serverError => '服务端返回错误，请重试。';

  @override
  String get invalidDataError => '返回数据或配置无效。';

  @override
  String get cancelledError => '请求已取消。';

  @override
  String get searchComponents => '搜索组件…';

  @override
  String get all => '全部';

  @override
  String get basic => '基础展示';

  @override
  String get input => '表单输入';

  @override
  String get content => '内容组织';

  @override
  String get navigation => '导航布局';

  @override
  String get feedback => '反馈浮层';

  @override
  String get preview => '交互预览';

  @override
  String get source => '示例源码';

  @override
  String get copyCode => '复制代码';

  @override
  String get copied => '已复制到剪贴板';

  @override
  String get documentation => '官方文档';

  @override
  String get back => '返回';

  @override
  String get defaultState => '默认';

  @override
  String get disabled => '禁用';

  @override
  String get loading => '加载中…';

  @override
  String get playbackError => '无法播放此视频。';

  @override
  String get superResolution => '视频超分';

  @override
  String get gpuSystemUsage => '系统 GPU 占用';

  @override
  String get superResolutionOff => '关闭超分';

  @override
  String get superResolutionEfficiency => 'Anime4K · 效率';

  @override
  String get superResolutionQuality => 'Anime4K · 质量';

  @override
  String get superResolutionArtCnnEfficiency => 'ArtCNN · 效率';

  @override
  String get superResolutionArtCnnQuality => 'ArtCNN · 质量';

  @override
  String get superResolutionFsrcnnxEfficiency => 'FSRCNNX · 效率';

  @override
  String get superResolutionFsrcnnxQuality => 'FSRCNNX · 质量';

  @override
  String get superResolutionAnime4kEfficiencySubtitle => '动画锐利 · 低负载';

  @override
  String get superResolutionAnime4kQualitySubtitle => '动画锐利 · 高负载';

  @override
  String get superResolutionArtCnnEfficiencySubtitle => '动画自然 · C4F16';

  @override
  String get superResolutionArtCnnQualitySubtitle => '动画自然 · C4F32';

  @override
  String get superResolutionFsrcnnxEfficiencySubtitle => '真人通用 · 8-0-4-1';

  @override
  String get superResolutionFsrcnnxQualitySubtitle => '真人通用 · 16-0-4-1';

  @override
  String get superResolutionEfficiencyActive => 'Anime4K · 效率';

  @override
  String get superResolutionQualityActive => 'Anime4K · 质量';

  @override
  String get superResolutionArtCnnEfficiencyActive => 'ArtCNN · 效率';

  @override
  String get superResolutionArtCnnQualityActive => 'ArtCNN · 质量';

  @override
  String get superResolutionFsrcnnxEfficiencyActive => 'FSRCNNX · 效率';

  @override
  String get superResolutionFsrcnnxQualityActive => 'FSRCNNX · 质量';

  @override
  String get superResolutionWebGpuEfficiencySubtitle => 'WebGPU · Anime4K 轻量';

  @override
  String get superResolutionWebGpuQualitySubtitle => 'WebGPU · Anime4K 高质量';

  @override
  String get superResolutionEnabled => '超分已开启';

  @override
  String get superResolutionSwitched => '超分已切换';

  @override
  String get superResolutionDisabled => '超分已关闭';

  @override
  String get superResolutionOriginalQuality => '已恢复原始画质';

  @override
  String get superResolutionError => '无法切换视频超分模式。';

  @override
  String get audioTracks => '音轨';

  @override
  String get audioTrack => '音轨';

  @override
  String get audioAutomatic => '自动选择';

  @override
  String get audioOff => '关闭音轨';

  @override
  String get noAudioTracks => '无可用音轨';

  @override
  String get audioTrackError => '无法切换音轨。';

  @override
  String get playbackQuality => '播放质量';

  @override
  String get playbackQualityMaximum => '最高画质';

  @override
  String get trackLanguageChinese => '中文';

  @override
  String get trackLanguageChineseSimplified => '简体中文';

  @override
  String get trackLanguageChineseTraditional => '繁體中文';

  @override
  String get trackLanguageJapanese => '日语';

  @override
  String get trackLanguageEnglish => '英语';

  @override
  String get trackLanguageKorean => '韩语';

  @override
  String get trackLanguageCantonese => '粤语';

  @override
  String get trackLanguageFrench => '法语';

  @override
  String get trackLanguageGerman => '德语';

  @override
  String get trackLanguageSpanish => '西班牙语';

  @override
  String get trackLanguagePortuguese => '葡萄牙语';

  @override
  String get trackLanguageRussian => '俄语';

  @override
  String get trackLanguageItalian => '意大利语';

  @override
  String get trackLanguageArabic => '阿拉伯语';

  @override
  String get trackLanguageThai => '泰语';

  @override
  String get trackLanguageVietnamese => '越南语';

  @override
  String get trackMono => '单声道';

  @override
  String get trackStereo => '立体声';

  @override
  String trackChannelCount(int count) {
    return '$count 声道';
  }

  @override
  String get subtitles => '字幕';

  @override
  String get subtitlesOff => '关闭字幕';

  @override
  String get subtitlesAutomatic => '自动选择';

  @override
  String get subtitleTrack => '字幕';

  @override
  String get externalSubtitle => '外挂字幕';

  @override
  String get subtitleError => '无法切换字幕。';

  @override
  String get selectEpisode => '选集';

  @override
  String get nextEpisode => '下一集';

  @override
  String get playPlayback => '播放';

  @override
  String get pausePlayback => '暂停';

  @override
  String get mute => '静音';

  @override
  String get unmute => '取消静音';

  @override
  String get enterFullscreen => '进入全屏';

  @override
  String get exitFullscreen => '退出全屏';

  @override
  String get playbackPosition => '播放进度';

  @override
  String get playerBrightness => '亮度';

  @override
  String get playerVolume => '音量';

  @override
  String get playerAdjustmentError => '无法调整播放设置。';

  @override
  String get subtitleStyle => '字幕样式';

  @override
  String get subtitleBackgroundOpacity => '遮罩不透明度';

  @override
  String get subtitleVerticalPosition => '垂直位置';

  @override
  String get subtitleShadow => '文字阴影';

  @override
  String get selected => '已选择';

  @override
  String get action => '试试看';

  @override
  String get success => '成功';

  @override
  String get sampleText => '每一帧，值得细看。';

  @override
  String get name => '名称';

  @override
  String get email => '邮箱';

  @override
  String get emailInvalid => '请输入有效邮箱。';

  @override
  String get submit => '提交';

  @override
  String get submitted => '表单已提交';

  @override
  String get optionA => '设计';

  @override
  String get optionB => '开发';

  @override
  String get optionC => '发布';

  @override
  String get openOverlay => '打开浮层';

  @override
  String get close => '关闭';

  @override
  String get appearance => '外观';

  @override
  String get fontSize => '字体大小';

  @override
  String get fontSizeSmall => '小';

  @override
  String get fontSizeStandard => '标准';

  @override
  String get fontSizeLarge => '大';

  @override
  String get fontSizePreview => '预览';

  @override
  String get theme => '主题';

  @override
  String get system => '跟随系统';

  @override
  String get light => '浅色';

  @override
  String get dark => '深色';

  @override
  String get language => '语言';

  @override
  String get compactSidebar => '紧凑侧栏';

  @override
  String get about => '关于 Sakuga';

  @override
  String get version => '版本';

  @override
  String get openSourceLicenses => '第三方开源声明';

  @override
  String get fonts => '字体声明';

  @override
  String get fontNotice =>
      '本应用使用 MiSans 字体，© 小米科技有限责任公司，遵循《MiSans 字体知识产权许可协议》。';

  @override
  String get runtimeEnvironment => '运行环境';

  @override
  String get operatingSystem => '操作系统';

  @override
  String get systemVersion => '系统版本';

  @override
  String get dartVersion => 'Dart 版本';

  @override
  String get buildMode => '构建模式';

  @override
  String get buildModeDebug => '调试（Debug）';

  @override
  String get buildModeProfile => '性能分析（Profile）';

  @override
  String get buildModeRelease => '发布（Release）';

  @override
  String get processorCount => '逻辑处理器数量';

  @override
  String get windowSize => '窗口尺寸（逻辑像素）';

  @override
  String get devicePixelRatio => '设备像素比';

  @override
  String get systemLocale => '系统区域设置';

  @override
  String get appLocale => '应用语言';

  @override
  String get linkError => '无法打开链接。';

  @override
  String get networkDemo => '网络演示';

  @override
  String get mockMode => '离线模拟';

  @override
  String get liveMode => '真实接口';

  @override
  String get empty => '空数据';

  @override
  String get timeout => '超时';

  @override
  String get serverFailure => '服务端错误';

  @override
  String get reload => '重新加载';

  @override
  String get emptyNetwork => '请求成功，暂无数据。';

  @override
  String get tasks => '任务';

  @override
  String get network => '网络';

  @override
  String get minimize => '最小化';

  @override
  String get maximize => '最大化';

  @override
  String get restore => '还原';

  @override
  String get notFound => '页面不存在';

  @override
  String get goHome => '返回概览';

  @override
  String get themeColor => '主题色';

  @override
  String get radiusScale => '圆角系数';

  @override
  String get colorNeutral => '中性';

  @override
  String get colorBlue => '蓝色';

  @override
  String get colorGreen => '绿色';

  @override
  String get colorViolet => '紫色';

  @override
  String get colorOrange => '橙色';

  @override
  String get colorRose => '玫红';

  @override
  String get logs => '日志';

  @override
  String get searchLogs => '搜索日志…';

  @override
  String get pauseLogs => '暂停';

  @override
  String get resumeLogs => '恢复';

  @override
  String get autoScrollLogs => '自动滚动';

  @override
  String get copyVisibleLogs => '复制结果';

  @override
  String get copyLogEntry => '复制此条日志';

  @override
  String get clearLogView => '清空视图';

  @override
  String get noLiveLogs => '暂无可显示的日志';

  @override
  String get logCopyError => '无法复制日志，请重试。';

  @override
  String logEntryCount(int count) {
    return '$count 条';
  }

  @override
  String get exportLogs => '导出日志';

  @override
  String get exportingLogs => '正在导出日志…';

  @override
  String get noLogsToExport => '暂无可导出的日志。';

  @override
  String get logsExported => '日志压缩包已保存。';

  @override
  String get logsShared => '日志压缩包已分享。';

  @override
  String get logShareOpened => '已打开日志分享，请在系统分享面板中完成导出。';

  @override
  String get logExportError => '无法导出日志，请检查可用存储空间后重试。';

  @override
  String get playbackShortcuts => '播放快捷键';

  @override
  String get playbackBuffer => '缓冲容量';

  @override
  String get playbackBufferStandard => '标准';

  @override
  String get playbackBufferLarge => '较大';

  @override
  String get playbackBufferExtraLarge => '大';

  @override
  String get seekBackwardSeconds => '后退秒数（←）';

  @override
  String get seekForwardSeconds => '前进秒数（→）';

  @override
  String seekStepperValue(int count) {
    return '$count 秒';
  }

  @override
  String get screenshotShortcut => '复制带字幕截图';

  @override
  String get copyScreenshot => '复制带字幕截图（S）';

  @override
  String get screenshotPreview => '截图预览';

  @override
  String get screenshotPreviewHint => '右键点击或长按图片，如果浏览器提供复制图片选项，即可手动复制。';

  @override
  String get downloadScreenshot => '下载 PNG';

  @override
  String get screenshotCopied => '截图已复制到剪贴板。';

  @override
  String get screenshotFailed => '截图复制失败，请重试。';

  @override
  String get saveScreenshot => '保存带字幕截图到相册（S）';

  @override
  String get saveScreenshotShortcut => '保存带字幕截图到相册';

  @override
  String get screenshotSaved => '截图已保存到相册。';

  @override
  String get screenshotSaveFailed => '截图保存失败，请检查存储权限和可用空间后重试。';

  @override
  String get posterHoverEffect => '海报移入效果';

  @override
  String get posterHoverEffectNone => '无';

  @override
  String get posterHoverEffectZoom => '封面缩放';

  @override
  String get posterHoverEffectLift => '浮起投影';

  @override
  String get posterHoverEffectTilt => '3D 倾斜';

  @override
  String get posterHoverEffectTiltGloss => '3D 光泽';

  @override
  String get posterHoverEffectGlow => '主题描边';

  @override
  String get posterHoverPreviewHint => '将鼠标移入海报卡片体验当前效果';

  @override
  String get githubRepository => 'GitHub 仓库';

  @override
  String get aboutTagline => '跨平台自托管媒体播放器';

  @override
  String get reportIssue => '问题反馈';

  @override
  String get openSourceLicensesSubtitle => '查看依赖库与开源许可协议';

  @override
  String get playerStyle => '播放器样式';

  @override
  String get playerStyleClassic => '经典通栏';

  @override
  String get playerStyleFloatingGlass => '悬浮毛玻璃';

  @override
  String get playerStyleCinema => '影院极简';

  @override
  String get playerStyleStudio => '审片工作台';

  @override
  String get playerStyleSplitIsland => '灵动分岛';

  @override
  String get moreControls => '更多选项';

  @override
  String get seekBackward => '快退';

  @override
  String get seekForward => '快进';

  @override
  String get playerStats => '播放信息';

  @override
  String get playerStatsPlayMethod => '播放方式';

  @override
  String get playerStatsDirectPlay => '原画直放';

  @override
  String get playerStatsDirectStream => '直接流';

  @override
  String get playerStatsTranscode => '服务端转码';

  @override
  String get playerStatsVideo => '视频';

  @override
  String get playerStatsAudio => '音频';

  @override
  String get playerStatsDecoder => '解码';

  @override
  String get playerStatsSoftwareDecode => '软解';

  @override
  String get playerStatsDroppedFrames => '掉帧';

  @override
  String get playerStatsNetwork => '缓冲';

  @override
  String get playerStatsShaders => '着色器链';

  @override
  String get playerStatsShadersNone => '关闭';

  @override
  String get chapters => '章节';

  @override
  String chapterNumber(int number) {
    return '第 $number 章';
  }

  @override
  String get playbackSpeed => '播放倍速';

  @override
  String get playbackSpeedNormal => '正常';

  @override
  String get longPressSpeed => '长按倍速';

  @override
  String get videoDisplayMode => '画面比例与缩放';

  @override
  String get videoDisplayFit => '适应画面';

  @override
  String get videoDisplayFitSubtitle => '保持原始比例';

  @override
  String get videoDisplayCover => '裁切填充';

  @override
  String get videoDisplayCoverSubtitle => '等比缩放铺满屏幕';

  @override
  String get videoDisplayStretch => '拉伸铺满';

  @override
  String get videoDisplayStretchSubtitle => '强制拉伸至全屏';

  @override
  String get videoDisplayRatio16x9 => '16:9';

  @override
  String get videoDisplayRatio4x3 => '4:3';

  @override
  String get videoDisplayRatio21x9 => '21:9';

  @override
  String get downloadAction => '下载';

  @override
  String get downloadCached => '已缓存';

  @override
  String get downloadBatch => '批量下载';

  @override
  String get downloadSeason => '缓存本季';

  @override
  String get downloadEpisodesTitle => '缓存分集';

  @override
  String get downloadSelectAll => '全选本季';

  @override
  String get downloadSelectUnwatched => '全选未看';

  @override
  String get downloadClearSelection => '清空选择';

  @override
  String get downloadQualityLabel => '画质与流类型';

  @override
  String get downloadQualityOriginal => '原画直链';

  @override
  String get downloadQualityOriginalDesc => '保留全部原盘音轨与字幕';

  @override
  String downloadQualityTranscodeDesc(String bitrate) {
    return '渐进式 MP4 转码流 · $bitrate';
  }

  @override
  String get downloadServerOriginalOnly => '当前服务器仅支持原画直链缓存';

  @override
  String downloadEstimatedSummary(int count, String size) {
    return '已选 $count 项 · 预估 $size';
  }

  @override
  String downloadStorageAvailable(String size) {
    return '设备可用 $size';
  }

  @override
  String get downloadStorageInsufficient => '设备剩余空间不足';

  @override
  String downloadStartCount(int count) {
    return '开始下载 ($count)';
  }

  @override
  String downloadQueuedToast(String quality) {
    return '已加入下载队列 · $quality';
  }

  @override
  String get downloadTabCompleted => '已下载';

  @override
  String get downloadTabQueue => '下载中';

  @override
  String downloadUsedSpace(String size) {
    return '已用 $size';
  }

  @override
  String get downloadPauseAll => '全部暂停';

  @override
  String get downloadResumeAll => '全部继续';

  @override
  String get downloadStatusQueued => '等待中';

  @override
  String get downloadStatusPreparing => '服务器转码准备中…';

  @override
  String get downloadStatusPaused => '已暂停';

  @override
  String get downloadStatusWaitingWifi => '等待 Wi-Fi';

  @override
  String get downloadStatusFailed => '下载失败';

  @override
  String get downloadUseCellularTitle => '当前使用移动网络';

  @override
  String downloadUseCellularBody(String size) {
    return '预计消耗约 $size 流量，是否继续下载？';
  }

  @override
  String get downloadWaitForWifi => '等待 Wi-Fi 自动开始';

  @override
  String get downloadUseCellularOnce => '仅本次使用流量下载';

  @override
  String get downloadManage => '管理';

  @override
  String get downloadDone => '完成';

  @override
  String downloadDeleteSelected(String size) {
    return '删除所选 ($size)';
  }

  @override
  String get downloadDeleteConfirmTitle => '删除已下载内容？';

  @override
  String downloadDeleteConfirmBody(int count, String size) {
    return '确定删除选中的 $count 项离线缓存并释放 $size 空间吗？';
  }

  @override
  String downloadDeleteItemConfirmBody(String name, String size) {
    return '确定删除「$name」并释放 $size 空间吗？';
  }

  @override
  String get downloadDeleteWatched => '清理已看分集';

  @override
  String get downloadClearAll => '清空全部下载';

  @override
  String get downloadClearAllConfirm => '确定清空全部离线下载文件吗？此操作无法撤销。';

  @override
  String get downloadOfflineBadge => '离线';

  @override
  String get downloadOfflineBanner => '当前离线 · 仅可播放已缓存内容';

  @override
  String get downloadGoToDownloads => '前往下载';

  @override
  String downloadSyncPendingBanner(int count) {
    return '$count 条离线观看进度待同步';
  }

  @override
  String get downloadSyncRetry => '立即同步';

  @override
  String get downloadNextNotCached => '下一集未缓存，请联网后观看或返回下载列表。';

  @override
  String get downloadSettingsTitle => '离线下载';

  @override
  String get downloadDefaultQuality => '默认下载画质';

  @override
  String get downloadWifiOnly => '仅在 Wi-Fi 下下载';

  @override
  String get downloadWifiOnlyHelp => '切换至移动网络时自动暂停任务，避免消耗流量';

  @override
  String get downloadMaxConcurrent => '同时下载任务数';

  @override
  String get downloadAutoClean => '观看后自动清理';

  @override
  String get downloadAutoCleanOff => '关闭';

  @override
  String get downloadAutoCleanAfterWatched => '标为已看后删除';

  @override
  String get downloadAutoCleanKeepLatest3 => '每部剧仅保留最近 3 集';

  @override
  String downloadCachedCount(int count) {
    return '已缓存 $count 集';
  }

  @override
  String get webdavAccountHelp =>
      '匿名访问可将用户名和密码留空。密码仅用于 WebDAV 认证（支持 Basic / Digest），编辑时留空可保留已保存密码。';

  @override
  String get webdavRootFolder => '根目录';

  @override
  String get webdavParentFolder => '上一级';

  @override
  String get webdavEmptyFolder => '此目录暂无视频或子目录';

  @override
  String get openlistAccountHelp =>
      '游客访问可将用户名和密码留空。登录后仅保存访问令牌，不保存明文密码；会话过期可重新输入密码登录。';

  @override
  String get openlistToken => '静态令牌（Token）';

  @override
  String get openlistTokenHelp =>
      '可在 OpenList / AList 后台「设置 → 其他 → 令牌」获取永久令牌，无需频繁重新登录。';

  @override
  String get metadataSettingsTitle => '在线元数据刮削（WebDAV / OpenList）';

  @override
  String get metadataScrapingEnable => '启用元数据刮削';

  @override
  String get metadataScrapingEnableHelp =>
      '默认关闭。开启后将清洗后的 WebDAV 文件夹/文件名发送至 Bangumi 或 TMDB 补充海报与简介（本地 NFO 与封面优先）。';

  @override
  String get metadataSourceMode => '刮削源';

  @override
  String get metadataSourceAuto => '自动';

  @override
  String get metadataSourceBangumi => 'Bangumi';

  @override
  String get metadataSourceTmdb => 'TMDB';

  @override
  String get metadataConfigureSources => '令牌与反代';

  @override
  String get metadataTmdbToken => 'TMDB API Key / Token（选填）';

  @override
  String get metadataTmdbTokenPlaceholder => '留空仅使用 Bangumi';

  @override
  String get metadataTmdbApiBaseUrl => 'TMDB API 反代地址（选填）';

  @override
  String get metadataTmdbImageBaseUrl => 'TMDB 图片反代地址（选填）';

  @override
  String get metadataBangumiToken => 'Bangumi Access Token（选填）';

  @override
  String metadataCacheSummary(int entities, int bindings) {
    return '已缓存 $entities 部作品 · $bindings 条路径';
  }

  @override
  String get metadataClearCache => '清空缓存';

  @override
  String get metadataClearCacheConfirm => '确定清空本地元数据缓存吗？';

  @override
  String get metadataMatchAction => '修正匹配';

  @override
  String get metadataClearMatchAction => '清除匹配';

  @override
  String get metadataMatchDialogTitle => '匹配元数据';

  @override
  String get metadataMatchSearchPlaceholder => '输入影片或番剧名称';

  @override
  String get metadataMatchEmpty => '未找到匹配条目，可尝试更换关键词或切换数据源。';

  @override
  String get metadataMatchProviderAll => '全部';

  @override
  String get metadataMatchApplied => '已更新元数据匹配';

  @override
  String get metadataMatchCleared => '已清除匹配，恢复为本地信息';

  @override
  String get directoryLibraries => '媒体库目录';

  @override
  String get directoryLibrariesHelp => '未选择目录，默认使用根目录（/）。';

  @override
  String get directoryLibrariesSelect => '选择目录';

  @override
  String get directoryLibrariesManage => '管理目录';

  @override
  String get directoryLibrariesPickerTitle => '选择媒体库目录';

  @override
  String get directoryLibrariesEmpty => '当前目录下没有子文件夹';

  @override
  String directoryLibrariesSelectedCount(int count) {
    return '已选 $count 个目录';
  }

  @override
  String get directoryLibrariesRenameTitle => '重命名分类';

  @override
  String get directoryLibrariesRenameHint => '留空则使用文件夹名称';

  @override
  String get directoryLibrariesRename => '重命名';

  @override
  String get directoryLibrariesRemove => '移除';

  @override
  String get directoryLibrariesReorder => '拖拽排序';

  @override
  String get directoryLibrariesConfirm => '确定';

  @override
  String get castAction => '投屏';

  @override
  String get castToDevice => '投屏到设备';

  @override
  String get castSelectDevice => '选择投屏设备';

  @override
  String get castSelectDeviceSubtitle => '同一局域网下的 DLNA 接收端';

  @override
  String get castScanning => '正在扫描局域网设备…';

  @override
  String get castNoDevices => '未发现 DLNA 投屏设备';

  @override
  String get castNoDevicesHint => '请确保当前设备与电视或播放器处于同一局域网，并已开启 DLNA 投屏接收。';

  @override
  String get castPreparing => '正在准备媒体';

  @override
  String get castBuffering => '正在加载';

  @override
  String get castSeeking => '正在定位';

  @override
  String get castSwitching => '正在切换';

  @override
  String get castReconnecting => '正在重新连接';

  @override
  String get castRecovering => '正在尝试兼容模式';

  @override
  String get castRetry => '重新投屏';

  @override
  String get castCompatible => '兼容模式';

  @override
  String get castNetwork => '设备连接已断开';

  @override
  String get castOtherMedia => '设备正在播放其他内容';

  @override
  String get castUnverified => '无法确认播放内容';

  @override
  String get castStartup => '播放启动超时';

  @override
  String get castIncompatible => '无法播放此媒体';

  @override
  String get castSeekFailed => '定位失败';

  @override
  String get castConnected => '已连接';

  @override
  String get castPlaying => '正在投屏播放';

  @override
  String get castPaused => '已暂停';

  @override
  String get castConnecting => '正在连接投屏…';

  @override
  String get castStopped => '已停止';

  @override
  String castDirectRoute(String server) {
    return '直连 · $server';
  }

  @override
  String castRelayRoute(String ip) {
    return '局域网中继 · $ip';
  }

  @override
  String get castDirectBadge => '直连';

  @override
  String get castRelayBadge => '中继';

  @override
  String get castProgressAutoSync => '进度自动同步';

  @override
  String get castSwitchToLocal => '切回本机播放';

  @override
  String get castStop => '结束投屏';

  @override
  String get castCollapse => '收起遥控器';

  @override
  String get castExpand => '展开遥控器';

  @override
  String get castDiagnostics => '播放信息与诊断';

  @override
  String get castStatusLabel => '播放状态';

  @override
  String get castMethod => '播放方式';

  @override
  String get castServerTranscode => '服务端转码';

  @override
  String get castGatewayTranscode => '网关转码';

  @override
  String get castOriginal => '原始媒体';

  @override
  String get castRemux => '视频直通 · 音频转码';

  @override
  String get castVideoCodec => '视频编码';

  @override
  String get castAudioCodec => '音频编码';

  @override
  String get castResolution => '分辨率';

  @override
  String get castInputRate => '片源码率';

  @override
  String get castOutputRate => '输出码率';

  @override
  String get castEncoder => '视频编码器';

  @override
  String get castSpeed => '转码速度';

  @override
  String get castBurned => '烧录';

  @override
  String get castExternal => '外挂';

  @override
  String get castFallbacks => '自动回退次数';

  @override
  String get castDeviceLabel => '目标设备';

  @override
  String get castRouteLabel => '传输链路';

  @override
  String get castMediaHostLabel => '流地址主机';

  @override
  String get castAudioTrackTitle => '音轨选择';

  @override
  String get castAudioTrackSubtitle => '切换后将从当前进度重新推送播放';

  @override
  String get castAudioTrackHint =>
      'Jellyfin / Emby 支持按所选音轨重推；原画直传时可在电视端切换内封音轨。';

  @override
  String get castAudioDefault => '默认音轨';

  @override
  String get castSubtitleTitle => '字幕选择';

  @override
  String get castSubtitleSubtitle => '随 DLNA 元数据推送外挂字幕地址';

  @override
  String get castSubtitleHint => '优先推荐 SRT 外挂字幕（电视兼容性最高）；ASS 特效取决于接收端能力。';

  @override
  String get castSubtitleOff => '关闭字幕';

  @override
  String get castSubtitleNone => '当前片源无可用外挂字幕';

  @override
  String get castAutoPlayNext => '播完自动连播下一集';

  @override
  String castFailed(String device) {
    return '投屏到 $device 失败';
  }

  @override
  String get castPreviousEpisode => '上一集';

  @override
  String get castNextEpisode => '下一集';

  @override
  String get castSeekBack15 => '快退 15 秒';

  @override
  String get castSeekForward15 => '快进 15 秒';

  @override
  String get castMute => '静音';

  @override
  String get castUnmute => '取消静音';

  @override
  String get castVolumeUnsupported => '该设备不支持远程调节音量';

  @override
  String castSwitchedDevice(String device) {
    return '已切换投屏至 $device';
  }

  @override
  String get syncSectionTitle => '网关同步';

  @override
  String get syncWebDevicesTitle => '已连接同步设备';

  @override
  String get syncStatusConnected => '已连接';

  @override
  String get syncStatusDisconnected => '未连接';

  @override
  String get syncStatusSyncing => '同步中…';

  @override
  String get syncConnectAction => '连接网关';

  @override
  String get syncNowAction => '立即同步';

  @override
  String get syncDisconnectAction => '断开';

  @override
  String get syncDevicesAction => '设备';

  @override
  String get syncDevicesTitle => '同步设备';

  @override
  String get syncDevicesEmpty => '暂无已连接的原生设备';

  @override
  String get syncDeviceCurrent => '本机';

  @override
  String get syncDeviceRevoke => '移除';

  @override
  String syncDeviceRevoked(String device) {
    return '已移除设备 $device';
  }

  @override
  String get syncConnectDialogTitle => '连接到 Sakuga 网关';

  @override
  String get syncGatewayUrlLabel => '网关地址';

  @override
  String get syncGatewayUrlPlaceholder =>
      'https://sakuga.example.com 或 http://192.168.1.2:8080';

  @override
  String get syncSitePasswordLabel => '站点密码';

  @override
  String get syncDeviceNameLabel => '设备名称';

  @override
  String get syncConnectSubmit => '连接并同步';

  @override
  String get syncConnecting => '正在连接…';

  @override
  String get syncDisconnectTitle => '断开网关同步？';

  @override
  String get syncDisconnectConfirm => '断开';

  @override
  String get syncServersToggle => '同步服务器配置';

  @override
  String get syncCredentialsToggle => '同步登录凭据';

  @override
  String get syncProgressToggle => '同步本地播放进度';

  @override
  String get syncMetadataBindingsToggle => '同步手动元数据匹配';

  @override
  String syncLastSyncedAt(String time) {
    return '上次同步：$time';
  }

  @override
  String get syncNeverSynced => '尚未同步';

  @override
  String get syncErrorInvalidUrl => '网关地址格式无效';

  @override
  String get syncErrorInsecureHttp => '公网地址必须使用 HTTPS，局域网可使用 HTTP';

  @override
  String get syncErrorAuth => '站点密码错误或同步令牌已失效';

  @override
  String get syncErrorRateLimited => '请求过于频繁，请稍后重试';

  @override
  String get syncErrorNetwork => '无法连接到网关，请检查网络或地址';

  @override
  String get syncErrorTimeout => '连接网关超时';

  @override
  String get syncErrorGeneric => '同步失败，请稍后重试';

  @override
  String get syncDiscoverTitle => '局域网网关';

  @override
  String get syncDiscoverScanning => '正在扫描局域网网关…';

  @override
  String get syncDiscoverEmpty =>
      '未发现局域网网关。请确认在同一局域网，Docker 部署需启用 network_mode: host，或直接手动输入地址。';

  @override
  String get syncDiscoverRescan => '重新扫描';

  @override
  String get castTranscodeLabel => '本地转码';

  @override
  String get castFfmpegTitle => '本地投屏转码（FFmpeg）';

  @override
  String get castFfmpegDescription =>
      '使用本机 FFmpeg / FFprobe 探测 WebDAV、OpenList 或离线文件的内嵌音轨与字幕，并实时烧录内嵌字幕及外挂 ASS/SSA 字幕。';

  @override
  String get castFfmpegEnable => '启用本地 FFmpeg 投屏转码';

  @override
  String get castFfmpegPathLabel => 'FFmpeg 可执行文件路径';

  @override
  String get castFfmpegPathHint => '留空则自动从系统 PATH 检测';

  @override
  String get castFfmpegBrowse => '浏览';

  @override
  String get castFfmpegRedetect => '重新检测';

  @override
  String get castFfmpegStatusChecking => '正在检测 FFmpeg…';

  @override
  String castFfmpegStatusReady(String version, String encoder) {
    return '已就绪 · $version · 编码器：$encoder';
  }

  @override
  String get castFfmpegStatusMissing => '未检测到 FFmpeg，请安装 FFmpeg 或在下方指定可执行文件路径。';

  @override
  String get externalLinks => '相关链接';

  @override
  String get libraryScrapeMetadata => '刮削元数据';

  @override
  String get libraryScrapeMetadataCancel => '正在刮削元数据（点击取消）';

  @override
  String libraryScrapeDone(int matched, int total) {
    return '刮削完成：已匹配 $matched / $total';
  }

  @override
  String get libraryScrapeCancelled => '已取消刮削';

  @override
  String get libraryScrapeFailed => '刮削失败，请检查网络或设置';

  @override
  String get libraryScrapeModeMissingTitle => '仅刮削缺失项';

  @override
  String get libraryScrapeModeMissingDesc => '跳过已有元数据的影片，仅补充未刮削或匹配失败的条目。';

  @override
  String get libraryScrapeModeFullTitle => '全量重新刮削';

  @override
  String get libraryScrapeModeFullDesc => '重新拉取所有影片的元数据，已手动锁定的匹配会保留。';

  @override
  String get libraryScrapeStartAction => '开始刮削';

  @override
  String get libraryScrapeScanning => '正在扫描媒体库目录…';

  @override
  String libraryScrapeProgress(int completed, int total) {
    return '正在刮削 $completed / $total';
  }

  @override
  String libraryScrapeStats(int matched, int skipped) {
    return '已匹配 $matched · 已跳过 $skipped';
  }

  @override
  String libraryScrapeCurrentItem(String name) {
    return '正在处理：$name';
  }

  @override
  String get libraryScrapeRunInBackground => '后台运行';

  @override
  String get libraryScrapeStopAction => '停止刮削';

  @override
  String get libraryScrapeAgainAction => '再次刮削';

  @override
  String get libraryScrapeSummaryEmpty => '当前媒体库中没有可刮削的影片。';

  @override
  String get serverTypeLocal => '本地挂载';

  @override
  String get serverLocalPathLabel => '本地目录路径';

  @override
  String get serverLocalPathHint => '例如 D:\\Anime 或 /media';

  @override
  String get serverLocalBrowseFolder => '选择文件夹';

  @override
  String get serverLocalGatewayBadge => '网关';

  @override
  String get serverLocalGatewayHint => '仅可挂载网关 SAKUGA_MEDIA_ROOTS 白名单内的只读目录。';

  @override
  String get serverLocalGatewayDisabled =>
      '网关未启用本地挂载。请在 Docker 配置中设置 SAKUGA_MEDIA_ROOTS（如 /media）并只读挂载媒体目录。';

  @override
  String get serverLocalGatewayRootsLabel => '可用挂载根目录';

  @override
  String get serverLocalGatewayReadOnlyHint =>
      '此媒体库挂载在已连接的 Sakuga 网关上，路径和目录请在网关 Web 端管理。';

  @override
  String get serverLocalNativeOnlyHint =>
      '本机挂载目录仅在当前电脑有效，不会跨设备同步；如需多端共享，请在 Docker 网关中添加。';

  @override
  String get metadataProxyUrl => 'HTTP 代理地址';

  @override
  String get metadataProxyUrlHint => '仅用于刮削与海报加载，例如 http://127.0.0.1:7890';

  @override
  String get metadataProxyUrlInvalid => '代理地址格式无效，请输入 http://主机:端口';

  @override
  String get metadataTestSuccess => '连接成功';

  @override
  String get metadataTestFailed => '连接失败';

  @override
  String get skipIntro => '跳过片头';

  @override
  String get skipOutro => '跳过片尾';

  @override
  String get skipRecap => '跳过前情';

  @override
  String get skipPreview => '跳过预告';

  @override
  String get skippedIntro => '已跳过片头';

  @override
  String get skippedOutro => '已跳过片尾';

  @override
  String get skipUndo => '撤销';

  @override
  String get skipIntroSetting => '跳过片头';

  @override
  String get skipOutroSetting => '跳过片尾';

  @override
  String get skipBehaviorPrompt => '显示按钮';

  @override
  String get skipBehaviorAuto => '自动跳过';

  @override
  String get skipBehaviorOff => '关闭';

  @override
  String get autoPlayNextEpisode => '自动连播下一集';

  @override
  String get nextUpTitle => '即将播放下一集';

  @override
  String get nextUpPlayNow => '立即播放';

  @override
  String nextUpCountdown(int seconds) {
    return '$seconds 秒后播放';
  }

  @override
  String get seriesSkipRuleTitle => '片头片尾跳过';

  @override
  String get seriesSkipIntroLabel => '片头时长（秒）';

  @override
  String get seriesSkipOutroLabel => '片尾提前量（秒）';

  @override
  String get seriesSkipUseCurrent => '设为当前进度';

  @override
  String get seriesSkipClear => '清除规则';

  @override
  String get seriesSkipSaved => '已保存片头片尾设置';

  @override
  String get checkForUpdates => '检查更新';

  @override
  String get updateChecking => '正在检查更新…';

  @override
  String get updateUpToDate => '已是最新版本';

  @override
  String updateAvailable(String version) {
    return '发现新版本 $version';
  }

  @override
  String get updateAvailableTitle => '发现新版本';

  @override
  String get updateCheckFailed => '检查更新失败，点击重试';

  @override
  String get updateCheckIdleSubtitle => 'GitHub Releases';

  @override
  String get updateGoToDownload => '前往下载';

  @override
  String get updateIgnoreVersion => '忽略此版本';

  @override
  String get updateRemindLater => '稍后提醒';

  @override
  String get updateNoReleaseNotes => '暂无更新日志';
}
