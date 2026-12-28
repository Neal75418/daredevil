/// Sentry 的收件位址，編譯時由 `--dart-define=SENTRY_DSN=…` 注入。Releases 的
/// 安裝檔由 CI 給；自己建置要自己填，沒填就不送
const sentryDsn = String.fromEnvironment('SENTRY_DSN');

/// 這個安裝檔在使用者同意後會不會把錯誤報告、開啟紀錄與效能紀錄送到 Sentry
const bool reportsToSentry = sentryDsn != '';
